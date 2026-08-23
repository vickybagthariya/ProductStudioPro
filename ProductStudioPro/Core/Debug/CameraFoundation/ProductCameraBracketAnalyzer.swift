#if DEBUG
import CoreGraphics
import CoreImage
import Foundation
import UIKit
import Vision

enum ProductCameraBracketAnalyzer {
    /// Decodes one 1024px analysis proxy at a time inside an autorelease pool.
    /// Returned metrics keep compact 8×8 tile maps only — never decoded 1024 rasters or full-resolution images.
    static func analyzeEncodedJPEG(
        _ data: Data,
        tapPoint: CGPoint?,
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> ProductCameraBracketFrameMetrics? {
        autoreleasepool {
            let started = CFAbsoluteTimeGetCurrent()
            guard let proxy = ProductCameraFoundationImageIO.analysisProxyCGImage(
                from: data,
                maxLongEdge: policy.proxyMaxLongEdge
            ) else {
                return nil
            }
            guard let raster = CaptureSharpnessKernel.rasterize(
                cgImage: proxy,
                maxLongEdge: CGFloat(policy.proxyMaxLongEdge)
            ) else {
                return nil
            }
            var metrics = measure(raster: raster, tapPoint: tapPoint, policy: policy)
            metrics.proxyWidth = proxy.width
            metrics.proxyHeight = proxy.height
            metrics.analysisMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
            return metrics
        }
    }

    static func measure(
        raster: CaptureSharpnessKernel.Raster,
        tapPoint: CGPoint?,
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> ProductCameraBracketFrameMetrics {
        let tiles = tileMap(raster: raster, grid: policy.tileGrid)
        let sorted = tiles.sorted()
        let median = sorted.isEmpty ? 0 : sorted[sorted.count / 2]
        let minTile = sorted.first ?? 0
        let maxTile = sorted.last ?? 0
        let full = CaptureSharpnessKernel.blurScore(raster: raster)
        let center = CaptureSharpnessKernel.blurScore(
            raster: raster,
            region: CaptureSharpnessKernel.centerRegionRect(
                width: raster.width,
                height: raster.height,
                fraction: 0.40
            )
        )
        let productMask = productTileMask(grid: policy.tileGrid, tapPoint: tapPoint, policy: policy)
        let productScores = zip(tiles, productMask).compactMap { $1 ? $0 : nil }
        let productScore = productScores.isEmpty ? center : medianOf(productScores)
        let edgeCoverage = Double(tiles.filter { $0 >= policy.edgeTileThreshold }.count) / Double(max(tiles.count, 1))
        let (clip, dark) = luminanceExtremes(raster: raster, policy: policy)
        return ProductCameraBracketFrameMetrics(
            fullFrameSharpness: full,
            centerSharpness: center,
            tileMedian: median,
            tileMin: minTile,
            tileMax: maxTile,
            tileMap: tiles,
            tileGrid: policy.tileGrid,
            productRegionScore: productScore,
            edgeDetailCoverage: edgeCoverage,
            saturationClipPercent: clip,
            extremelyDarkPercent: dark,
            globalDefocusScore: 0,
            analyzedWidth: raster.width,
            analyzedHeight: raster.height,
            proxyWidth: raster.originalPixelWidth,
            proxyHeight: raster.originalPixelHeight,
            analysisMs: 0
        )
    }

    static func classify(
        metrics: ProductCameraBracketFrameMetrics,
        role: ProductCameraBracketRole,
        baseline: ProductCameraBracketFrameMetrics?,
        exposure: ProductCameraBracketExposureSample,
        lockedExposure: ProductCameraBracketExposureSample?,
        motion: ProductCameraBracketMotionEstimate?,
        tapPoint: CGPoint?,
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> ProductCameraBracketClassificationResult {
        if role == .baseline {
            var baselineMetrics = metrics
            baselineMetrics.globalDefocusScore = 0
            _ = baselineMetrics
            return ProductCameraBracketClassificationResult(
                classification: .baseline,
                reasons: ["role=baseline"],
                improvedProductTiles: 0,
                largestContiguousImprovement: 0,
                complementaryEdgeDetail: false
            )
        }
        guard let baseline else {
            return ProductCameraBracketClassificationResult(
                classification: .analysisUnavailable,
                reasons: ["missingBaselineMetrics"],
                improvedProductTiles: 0,
                largestContiguousImprovement: 0,
                complementaryEdgeDetail: false
            )
        }
        if let locked = lockedExposure, !exposureMatches(exposure, locked: locked, policy: policy) {
            return ProductCameraBracketClassificationResult(
                classification: .exposureMismatch,
                reasons: ["exposureDivergedFromLock"],
                improvedProductTiles: 0,
                largestContiguousImprovement: 0,
                complementaryEdgeDetail: false
            )
        }
        if let motion, motion.available, motion.exceedsLimit {
            return ProductCameraBracketClassificationResult(
                classification: .motionInvalid,
                reasons: [
                    "translation=(\(String(format: "%.1f", motion.translationX)),\(String(format: "%.1f", motion.translationY)))",
                    "exceedsDiagnosticLimit"
                ],
                improvedProductTiles: 0,
                largestContiguousImprovement: 0,
                complementaryEdgeDetail: false
            )
        }

        let productMask = productTileMask(grid: metrics.tileGrid, tapPoint: tapPoint, policy: policy)
        let improved = improvedTiles(candidate: metrics.tileMap, baseline: baseline.tileMap, mask: productMask, policy: policy)
        let contiguous = largestContiguousGroup(flags: improved, grid: metrics.tileGrid)
        let improvedCount = improved.filter { $0 }.count
        let complementaryEdge = contiguous >= policy.usefulContiguousTileCount
            && improvedNearCoverageEdge(flags: improved, mask: productMask, grid: metrics.tileGrid)
        let robust = max(metrics.tileMedian, metrics.productRegionScore)
        let baselineRobust = max(baseline.tileMedian, baseline.productRegionScore)
        let collapsed = robust < baselineRobust * policy.globalCollapseRatio
        let globallyUsable = robust >= baselineRobust * policy.minGlobalUsableRatio
            && metrics.saturationClipPercent < policy.clippingReject
            && metrics.extremelyDarkPercent < policy.darkReject
        let meanAbs = meanAbsoluteDelta(metrics.tileMap, baseline.tileMap)

        if collapsed && contiguous < policy.usefulContiguousTileCount {
            return ProductCameraBracketClassificationResult(
                classification: .globallyDefocused,
                reasons: [
                    "robustCollapsed ratio=\(String(format: "%.3f", baselineRobust > 0 ? robust / baselineRobust : 0))",
                    "noMeaningfulProductTileGroup contiguous=\(contiguous)"
                ],
                improvedProductTiles: improvedCount,
                largestContiguousImprovement: contiguous,
                complementaryEdgeDetail: false
            )
        }
        if complementaryEdge && globallyUsable {
            return ProductCameraBracketClassificationResult(
                classification: .usefulComplement,
                reasons: [
                    "contiguousProductGain=\(contiguous)",
                    "globallyUsable",
                    "exposureMatched",
                    motion?.available == true ? "motionWithinLimit" : "registrationUnavailable"
                ],
                improvedProductTiles: improvedCount,
                largestContiguousImprovement: contiguous,
                complementaryEdgeDetail: true
            )
        }
        if meanAbs <= policy.duplicateMaxMeanAbsDelta || contiguous < policy.usefulContiguousTileCount {
            return ProductCameraBracketClassificationResult(
                classification: .duplicatePlane,
                reasons: [
                    "meanAbsTileDelta=\(String(format: "%.3f", meanAbs))",
                    "contiguous=\(contiguous)"
                ],
                improvedProductTiles: improvedCount,
                largestContiguousImprovement: contiguous,
                complementaryEdgeDetail: false
            )
        }
        if !globallyUsable {
            return ProductCameraBracketClassificationResult(
                classification: .globallyDefocused,
                reasons: ["notGloballyUsable"],
                improvedProductTiles: improvedCount,
                largestContiguousImprovement: contiguous,
                complementaryEdgeDetail: false
            )
        }
        return ProductCameraBracketClassificationResult(
            classification: .duplicatePlane,
            reasons: ["noComplementaryProductGain"],
            improvedProductTiles: improvedCount,
            largestContiguousImprovement: contiguous,
            complementaryEdgeDetail: false
        )
    }

    static func selectBestSingle(
        frames: [ProductCameraBracketFrameRecord],
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> (id: UUID?, reason: String) {
        let baseline = frames.first(where: { $0.role == .baseline })
        let usable = frames.filter { frame in
            switch frame.classification {
            case .globallyDefocused, .motionInvalid, .exposureMismatch, .analysisUnavailable:
                return false
            case .baseline, .usefulComplement, .duplicatePlane:
                return true
            }
        }
        guard !usable.isEmpty else {
            if let baseline {
                return (baseline.captureID, "fallbackBaselineNoUsableComplements")
            }
            return (frames.first?.captureID, "fallbackFirstWrittenFrame")
        }
        guard let baseline, let baselineMetrics = baseline.metrics else {
            let best = usable.max(by: { score($0) < score($1) })
            return (best?.captureID, "noBaselineMetrics")
        }
        var chosen = baseline
        var reason = "validBaseline"
        for frame in usable where frame.role != .baseline {
            guard let metrics = frame.metrics, let baselineMetrics = baseline.metrics else { continue }
            let motionPenalty = (frame.motion?.exceedsLimit == true)
            if motionPenalty { continue }
            let gain = metrics.productRegionScore - baselineMetrics.productRegionScore
            let globallyBetter = metrics.tileMedian >= baselineMetrics.tileMedian * (1 + policy.bestSingleClearGain * 0.25)
            if gain >= policy.bestSingleClearGain && globallyBetter {
                chosen = frame
                reason = "clearlyBetterGloballyValid role=\(frame.role.rawValue)"
            }
        }
        _ = baselineMetrics
        ProductCameraFoundationTelemetry.logBracket(
            "BEST_SINGLE",
            "captureID=\(chosen.captureID.uuidString) mode=\(chosen.role.rawValue) reason=\(reason)"
        )
        return (chosen.captureID, reason)
    }

    static func estimateMotion(
        baselineProxy: CGImage,
        candidateProxy: CGImage,
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> ProductCameraBracketMotionEstimate {
        var translation = CGAffineTransform.identity
        var confidence = 0.0
        var rotation: Double?
        let transRequest = VNTranslationalImageRegistrationRequest(targetedCGImage: candidateProxy)
        let handler = VNImageRequestHandler(cgImage: baselineProxy, options: [:])
        do {
            try handler.perform([transRequest])
            if let observation = transRequest.results?.first as? VNImageTranslationAlignmentObservation {
                translation = observation.alignmentTransform
                confidence = 0.7
            }
        } catch {
            return .unavailable
        }
        let homoRequest = VNHomographicImageRegistrationRequest(targetedCGImage: candidateProxy)
        if (try? handler.perform([homoRequest])) != nil,
           let observation = homoRequest.results?.first as? VNImageHomographicAlignmentObservation {
            let m = observation.warpTransform
            rotation = Double(atan2(m.columns.0.y, m.columns.0.x)) * 180.0 / Double.pi
            confidence = max(confidence, 0.8)
        }
        let tx = Double(translation.tx)
        let ty = Double(translation.ty)
        let rot = rotation.map { abs($0) } ?? 0
        let exceeds = abs(tx) > policy.maxTranslationPx
            || abs(ty) > policy.maxTranslationPx
            || rot > policy.maxRotationDegrees
        return ProductCameraBracketMotionEstimate(
            translationX: tx,
            translationY: ty,
            rotationDegrees: rotation,
            confidence: confidence,
            exceedsLimit: exceeds && confidence >= policy.minRegistrationConfidence,
            available: true
        )
    }

    static func makeContactSheet(proxies: [(label: String, image: UIImage)]) -> Data? {
        guard !proxies.isEmpty else { return nil }
        let cell: CGFloat = 220
        let labelH: CGFloat = 18
        let width = cell * CGFloat(proxies.count)
        let height = cell + labelH
        let format = UIGraphicsImageRendererFormat.preferred()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        let image = renderer.image { ctx in
            UIColor.black.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            for (index, item) in proxies.enumerated() {
                let x = CGFloat(index) * cell
                item.image.draw(in: CGRect(x: x, y: 0, width: cell, height: cell))
                let text = NSAttributedString(
                    string: item.label,
                    attributes: [
                        .font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .semibold),
                        .foregroundColor: UIColor.white
                    ]
                )
                text.draw(in: CGRect(x: x + 6, y: cell + 2, width: cell - 12, height: labelH))
            }
        }
        return image.jpegData(compressionQuality: 0.82)
    }

    static func tileMapJSON(_ metrics: ProductCameraBracketFrameMetrics) -> Data? {
        let payload: [String: Any] = [
            "grid": metrics.tileGrid,
            "values": stride(from: 0, to: metrics.tileMap.count, by: metrics.tileGrid).map { start in
                Array(metrics.tileMap[start..<min(start + metrics.tileGrid, metrics.tileMap.count)])
            }
        ]
        return try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys])
    }

    static func exposureMatches(
        _ sample: ProductCameraBracketExposureSample,
        locked: ProductCameraBracketExposureSample,
        policy: ProductCameraBracketAnalysisPolicy
    ) -> Bool {
        if ProductCameraBracketMath.relativeDelta(Double(sample.iso), baseline: Double(locked.iso)) > policy.exposureISORelativeTolerance {
            return false
        }
        if ProductCameraBracketMath.relativeDelta(sample.exposureDurationSeconds, baseline: locked.exposureDurationSeconds) > policy.exposureDurationRelativeTolerance {
            return false
        }
        if abs(sample.exposureBias - locked.exposureBias) > policy.exposureBiasTolerance {
            return false
        }
        if abs(sample.whiteBalanceRed - locked.whiteBalanceRed) > policy.whiteBalanceGainTolerance { return false }
        if abs(sample.whiteBalanceGreen - locked.whiteBalanceGreen) > policy.whiteBalanceGainTolerance { return false }
        if abs(sample.whiteBalanceBlue - locked.whiteBalanceBlue) > policy.whiteBalanceGainTolerance { return false }
        return true
    }

    static func productTileMask(
        grid: Int,
        tapPoint: CGPoint?,
        policy: ProductCameraBracketAnalysisPolicy
    ) -> [Bool] {
        var mask = [Bool](repeating: false, count: grid * grid)
        if let tap = tapPoint, tap.x.isFinite, tap.y.isFinite {
            let cx = ProductCameraFocusMath.clamp01(tap.x)
            let cy = ProductCameraFocusMath.clamp01(tap.y)
            let radius = policy.tapRegionRadius
            for row in 0..<grid {
                for col in 0..<grid {
                    let x = (CGFloat(col) + 0.5) / CGFloat(grid)
                    let y = (CGFloat(row) + 0.5) / CGFloat(grid)
                    let dx = x - cx
                    let dy = y - cy
                    mask[row * grid + col] = (dx * dx + dy * dy) <= CGFloat(radius * radius)
                }
            }
        } else {
            let inset = Int((Double(grid) * policy.productRegionInset).rounded())
            let lo = min(max(inset, 0), grid / 2)
            let hi = grid - lo
            for row in lo..<hi {
                for col in lo..<hi {
                    mask[row * grid + col] = true
                }
            }
        }
        if !mask.contains(true) {
            return [Bool](repeating: true, count: grid * grid)
        }
        return mask
    }

    static func tileMap(raster: CaptureSharpnessKernel.Raster, grid: Int) -> [Double] {
        let cols = max(1, grid)
        let rows = max(1, grid)
        var scores: [Double] = []
        scores.reserveCapacity(cols * rows)
        let tileW = CGFloat(raster.width) / CGFloat(cols)
        let tileH = CGFloat(raster.height) / CGFloat(rows)
        for row in 0..<rows {
            for col in 0..<cols {
                let rect = CGRect(
                    x: CGFloat(col) * tileW,
                    y: CGFloat(row) * tileH,
                    width: tileW,
                    height: tileH
                )
                scores.append(CaptureSharpnessKernel.blurScore(raster: raster, region: rect))
            }
        }
        return scores
    }

    private static func improvedTiles(
        candidate: [Double],
        baseline: [Double],
        mask: [Bool],
        policy: ProductCameraBracketAnalysisPolicy
    ) -> [Bool] {
        let count = min(candidate.count, min(baseline.count, mask.count))
        var flags = [Bool](repeating: false, count: count)
        for i in 0..<count where mask[i] {
            flags[i] = (candidate[i] - baseline[i]) >= policy.usefulTileImprovement
        }
        return flags
    }

    private static func largestContiguousGroup(flags: [Bool], grid: Int) -> Int {
        var seen = [Bool](repeating: false, count: flags.count)
        var best = 0
        for i in 0..<flags.count where flags[i] && !seen[i] {
            var stack = [i]
            seen[i] = true
            var size = 0
            while let current = stack.popLast() {
                size += 1
                let row = current / grid
                let col = current % grid
                let neighbors = [
                    (row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)
                ]
                for (nr, nc) in neighbors {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let idx = nr * grid + nc
                    if idx < flags.count, flags[idx], !seen[idx] {
                        seen[idx] = true
                        stack.append(idx)
                    }
                }
            }
            best = max(best, size)
        }
        return best
    }

    private static func improvedNearCoverageEdge(flags: [Bool], mask: [Bool], grid: Int) -> Bool {
        var productRows: [Int] = []
        var productCols: [Int] = []
        for i in 0..<mask.count where mask[i] {
            productRows.append(i / grid)
            productCols.append(i % grid)
        }
        guard let minR = productRows.min(), let maxR = productRows.max(),
              let minC = productCols.min(), let maxC = productCols.max() else {
            return false
        }
        for i in 0..<flags.count where flags[i] {
            let row = i / grid
            let col = i % grid
            if row == minR || row == maxR || col == minC || col == maxC {
                return true
            }
        }
        return false
    }

    private static func luminanceExtremes(
        raster: CaptureSharpnessKernel.Raster,
        policy: ProductCameraBracketAnalysisPolicy
    ) -> (clip: Double, dark: Double) {
        var clip = 0
        var dark = 0
        for value in raster.luminance {
            if value >= policy.clipLuminance { clip += 1 }
            if value <= policy.darkLuminance { dark += 1 }
        }
        let total = max(raster.luminance.count, 1)
        return (Double(clip) / Double(total), Double(dark) / Double(total))
    }

    private static func meanAbsoluteDelta(_ a: [Double], _ b: [Double]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return 0 }
        var sum = 0.0
        for i in 0..<count {
            sum += abs(a[i] - b[i])
        }
        return sum / Double(count)
    }

    private static func medianOf(_ values: [Double]) -> Double {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        return sorted[sorted.count / 2]
    }

    private static func score(_ frame: ProductCameraBracketFrameRecord) -> Double {
        guard let metrics = frame.metrics else { return 0 }
        return metrics.productRegionScore * 0.6 + metrics.tileMedian * 0.4
    }
}
#endif
