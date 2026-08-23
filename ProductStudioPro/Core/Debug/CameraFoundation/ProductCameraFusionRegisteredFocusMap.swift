#if DEBUG
import CoreGraphics
import Foundation

/// Gate 3B.5 diagnostic verdict. Does not change Gate 3B.3 quality classification.
enum ProductCameraFusionRegisteredMapVerdict: String, Equatable, Sendable, Codable {
    case registeredMapClearlyBetter
    case registeredMapSomeImprovement
    case registeredMapEquivalent
    case registeredMapWorse
    case registeredMapInconclusive
}

struct ProductCameraFusionFocusMapABTransformMeta: Equatable, Sendable, Codable {
    var equation: String
    var samplingMode: String
    var outOfBounds: String
    var signConvention: String
    var registrationProxyMaxLongEdge: Int
    var focusMapProxyMaxLongEdge: Int
    var scaleRelationship: String
}

struct ProductCameraFusionFocusMapABPlane: Equatable, Sendable, Codable {
    var planeIndex: Int
    var captureID: UUID
    var role: String
    var classification: String
    var adaptiveContiguousProductGain: Int?
    var controlSubjectPercent: Double
    var registeredSubjectPercent: Double
    var deltaOwnershipPercent: Double
    var controlCellsWon: Int
    var registeredCellsWon: Int
    var cellsLost: Int
    var cellsNewlyGained: Int
    var strongestWinningMarginControl: Double
    var strongestWinningMarginRegistered: Double
    var validCoveragePercent: Double
}

struct ProductCameraFusionFocusMapABDiff: Equatable, Sendable, Codable {
    var unchangedBaselineCells: Int
    var unchangedAlternateCells: Int
    var newlyAlternateCells: Int
    var lostAlternateCells: Int
    var switchedAlternateCells: Int
}

struct ProductCameraFusionFocusMapABQuality: Equatable, Sendable, Codable {
    var sharpnessGainPercent: Double?
    var improvedSubjectPercent: Double
    var worsenedSubjectPercent: Double
    var unchangedSubjectPercent: Double
    var improvedTiles: Int
    var worsenedTiles: Int
    var strongestLocalGainPercent: Double?
    var strongestLocalRegressionPercent: Double?
    var backgroundChangedPercent: Double
    var registrationRisk: Bool
    var qualityClass: String
    var decisionReason: String
    var artifactsFlagged: [String]
}

struct ProductCameraFusionFocusMapABTimings: Equatable, Sendable, Codable {
    var controlMapMs: Int
    var registeredMapMs: Int
    var controlRenderMs: Int
    var registeredRenderMs: Int
    var controlQualityMs: Int
    var registeredQualityMs: Int
    var totalMs: Int
}

struct ProductCameraFusionRegisteredPlaneScoreStats: Equatable, Sendable {
    var durationMs: Int
    var proxyWidth: Int
    var proxyHeight: Int
    var grid: Int
    var sampledPixels: Int
    var validCells: Int
    var subjectCells: Int
    var allocatedBytes: Int
    var translationProxyX: Double
    var translationProxyY: Double
    var scoringTranslationX: Double
    var scoringTranslationY: Double
    var usedIntegerFastPath: Bool
}

struct ProductCameraFusionFocusMapABMemory: Equatable, Sendable, Codable {
    var beginResidentMB: Double?
    var peakResidentMB: Double?
    var afterResidentMB: Double?
}

struct ProductCameraFusionFocusMapABReport: Equatable, Sendable, Codable {
    var controlPolicyVersion: Int
    var experimentalPolicyVersion: Int
    var onlyDifference: String
    var transform: ProductCameraFusionFocusMapABTransformMeta
    var planes: [ProductCameraFusionFocusMapABPlane]
    var mapDifference: ProductCameraFusionFocusMapABDiff
    var controlQuality: ProductCameraFusionFocusMapABQuality?
    var registeredQuality: ProductCameraFusionFocusMapABQuality?
    var verdict: ProductCameraFusionRegisteredMapVerdict
    var registeredScoringMateriallyImprovedQuality: Bool
    var fartherPlaneRecovered: Bool
    var resultOfRecordUnchanged: Bool
    var cancelled: Bool
    var timings: ProductCameraFusionFocusMapABTimings
    var memory: ProductCameraFusionFocusMapABMemory
}

/// Registered-space focus-map scoring and the Gate 3B.5 A/B experiment.
///
/// Transform contract (must match the renderer):
/// - Registration proxy and focus-map proxy are the same long-edge (`registrationProxyMaxLongEdge`, 512).
/// - `workingPx = proxyPx * (workingSize / proxySize)`.
/// - `candidatePx = referencePx - translation` at the scale of the raster being sampled.
/// - Focus-map scoring resolves the accepted translation onto the **512 proxy**, never the working raster.
/// - Sampling is nearest / `Int(mapped.rounded())`, same as `ProductCameraFusionRenderer.blendPlane`.
/// - Out-of-bounds samples are skipped (never clamped). A cell with valid coverage
///   below `minimumValidFraction` cannot win (`invalidScore = -1`).
enum ProductCameraFusionRegisteredFocusMap {
    static let folderName = "ab"
    static let invalidScore = -1.0
    static let minimumValidFraction = 0.90
    static let equation = "candidatePx = referencePx - translation"
    static let samplingMode = "nearestRounded"
    static let signConvention = "positiveTranslationShiftsAlternateContentRightRelativeToBaseline"
    nonisolated(unsafe) static var testingLastAllocatedBytes = 0

    static func resetTestingHooks() {
        testingLastAllocatedBytes = 0
    }

    static func transformMeta(policy: ProductCameraFusionPolicy = .current) -> ProductCameraFusionFocusMapABTransformMeta {
        ProductCameraFusionFocusMapABTransformMeta(
            equation: equation,
            samplingMode: samplingMode,
            outOfBounds: "invalidateCellIfValidFraction<\(minimumValidFraction), noClamp",
            signConvention: signConvention,
            registrationProxyMaxLongEdge: policy.registrationProxyMaxLongEdge,
            focusMapProxyMaxLongEdge: policy.registrationProxyMaxLongEdge,
            scaleRelationship: "focusMapProxy == registrationProxy; workingPx = proxyPx * (working/proxy)"
        )
    }

    /// Proxy-scale equivalent of the renderer sample.
    /// Returns nil when the alternate has no corresponding source pixel.
    static func sampleAlternate(
        referenceX: Double,
        referenceY: Double,
        transform: ProductCameraFusionTransform,
        rasterWidth: Int,
        rasterHeight: Int
    ) -> (Int, Int)? {
        let aligned = transform.resolved(toWidth: rasterWidth, height: rasterHeight)
        let mapped = aligned.candidatePixel(referenceX: referenceX, referenceY: referenceY)
        let sx = Int(mapped.0.rounded())
        let sy = Int(mapped.1.rounded())
        guard sx >= 0, sy >= 0, sx < rasterWidth, sy < rasterHeight else { return nil }
        return (sx, sy)
    }

    static func tileMap(
        raster: CaptureSharpnessKernel.Raster,
        transform: ProductCameraFusionTransform,
        grid: Int,
        minimumValidFraction: Double = minimumValidFraction,
        productMask: [Bool]? = nil,
        shouldContinue: () -> Bool = { true }
    ) -> (
        scores: [Double],
        validFraction: [Double],
        cancelled: Bool,
        stats: ProductCameraFusionRegisteredPlaneScoreStats
    ) {
        let started = ProcessInfo.processInfo.systemUptime
        let cols = max(1, grid)
        let rows = max(1, grid)
        let tileW = CGFloat(raster.width) / CGFloat(cols)
        let tileH = CGFloat(raster.height) / CGFloat(rows)
        let aligned = transform.resolved(toWidth: raster.width, height: raster.height)
        let tx = aligned.translationWorkingX
        let ty = aligned.translationWorkingY
        let integerShift: (Int, Int)? = {
            let rx = tx.rounded()
            let ry = ty.rounded()
            guard abs(tx - rx) < 1e-12, abs(ty - ry) < 1e-12 else { return nil }
            return (Int(rx), Int(ry))
        }()
        var scores = [Double](repeating: 0, count: cols * rows)
        var coverage = [Double](repeating: 0, count: cols * rows)
        var sampledPixels = 0
        var validCells = 0
        var subjectCells = 0
        var mask: [Bool] = []
        var marked: [Int] = []
        if integerShift == nil {
            mask = [Bool](repeating: false, count: raster.width * raster.height)
            marked.reserveCapacity(64)
            testingLastAllocatedBytes += mask.count * MemoryLayout<Bool>.stride
        }
        var cancelled = false
        rowLoop: for row in 0..<rows {
            guard shouldContinue() else {
                cancelled = true
                break
            }
            for col in 0..<cols {
                let cell = row * cols + col
                if let productMask, productMask.indices.contains(cell), productMask[cell] == false {
                    scores[cell] = 0
                    coverage[cell] = 1
                    continue
                }
                subjectCells += 1
                let rect = CGRect(
                    x: CGFloat(col) * tileW,
                    y: CGFloat(row) * tileH,
                    width: tileW,
                    height: tileH
                )
                let scored: (score: Double, validFraction: Double, sampled: Int)
                if let shift = integerShift {
                    scored = scoreCellIntegerShift(
                        raster: raster,
                        region: rect,
                        shiftX: shift.0,
                        shiftY: shift.1,
                        minimumValidFraction: minimumValidFraction
                    )
                } else {
                    scored = scoreCellGeneral(
                        raster: raster,
                        tx: tx,
                        ty: ty,
                        region: rect,
                        mask: &mask,
                        marked: &marked,
                        minimumValidFraction: minimumValidFraction
                    )
                }
                scores[cell] = scored.score
                coverage[cell] = scored.validFraction
                sampledPixels += scored.sampled
                if scored.score != invalidScore { validCells += 1 }
            }
        }
        mask.removeAll(keepingCapacity: false)
        marked.removeAll(keepingCapacity: false)
        let durationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        let stats = ProductCameraFusionRegisteredPlaneScoreStats(
            durationMs: durationMs,
            proxyWidth: raster.width,
            proxyHeight: raster.height,
            grid: grid,
            sampledPixels: sampledPixels,
            validCells: validCells,
            subjectCells: subjectCells,
            allocatedBytes: testingLastAllocatedBytes,
            translationProxyX: transform.translationProxyX,
            translationProxyY: transform.translationProxyY,
            scoringTranslationX: tx,
            scoringTranslationY: ty,
            usedIntegerFastPath: integerShift != nil
        )
        if cancelled {
            return ([], [], true, stats)
        }
        return (scores, coverage, false, stats)
    }

    /// Gate 3B.5 pre-optimization scorer. Tests only. Do not call on the physical hot path.
    static func tileMapReference(
        raster: CaptureSharpnessKernel.Raster,
        transform: ProductCameraFusionTransform,
        grid: Int,
        minimumValidFraction: Double = minimumValidFraction,
        shouldContinue: () -> Bool = { true }
    ) -> (scores: [Double], validFraction: [Double], cancelled: Bool) {
        let cols = max(1, grid)
        let rows = max(1, grid)
        let tileW = CGFloat(raster.width) / CGFloat(cols)
        let tileH = CGFloat(raster.height) / CGFloat(rows)
        var scores: [Double] = []
        var coverage: [Double] = []
        scores.reserveCapacity(cols * rows)
        coverage.reserveCapacity(cols * rows)
        var mask = [Bool](repeating: false, count: raster.width * raster.height)
        for row in 0..<rows {
            for col in 0..<cols {
                guard shouldContinue() else {
                    return (scores, coverage, true)
                }
                let rect = CGRect(
                    x: CGFloat(col) * tileW,
                    y: CGFloat(row) * tileH,
                    width: tileW,
                    height: tileH
                )
                let scored = scoreCellReference(
                    raster: raster,
                    transform: transform,
                    region: rect,
                    mask: &mask,
                    minimumValidFraction: minimumValidFraction
                )
                scores.append(scored.score)
                coverage.append(scored.validFraction)
            }
        }
        return (scores, coverage, false)
    }

    static func compare(
        control: ProductCameraFocusMap,
        registered: ProductCameraFocusMap,
        controlScores: [[Double]],
        registeredScores: [[Double]],
        registeredCoverage: [[Double]],
        frames: [ProductCameraBracketFrameRecord],
        policy: ProductCameraFusionPolicy = .current,
        controlQuality: ProductCameraFusionQualityReport? = nil,
        registeredQuality: ProductCameraFusionQualityReport? = nil,
        timings: ProductCameraFusionFocusMapABTimings,
        memory: ProductCameraFusionFocusMapABMemory = ProductCameraFusionFocusMapABMemory(
            beginResidentMB: nil,
            peakResidentMB: nil,
            afterResidentMB: nil
        ),
        cancelled: Bool = false
    ) -> ProductCameraFusionFocusMapABReport {
        let controlOwned = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: control)
        let registeredOwned = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: registered)
        var planes: [ProductCameraFusionFocusMapABPlane] = []
        for index in frames.indices {
            let cells = cellStats(
                plane: index,
                control: control,
                registered: registered,
                controlScores: controlScores,
                registeredScores: registeredScores
            )
            let coverage = registeredCoverage.indices.contains(index)
                ? averageCoverage(registeredCoverage[index], mask: control.productMask)
                : 1
            let controlPercent = controlOwned.indices.contains(index) ? controlOwned[index] : 0
            let registeredPercent = registeredOwned.indices.contains(index) ? registeredOwned[index] : 0
            planes.append(
                ProductCameraFusionFocusMapABPlane(
                    planeIndex: index,
                    captureID: frames[index].captureID,
                    role: frames[index].role.rawValue,
                    classification: frames[index].classification.rawValue,
                    adaptiveContiguousProductGain: contiguousGain(from: frames[index].classificationReasons),
                    controlSubjectPercent: controlPercent,
                    registeredSubjectPercent: registeredPercent,
                    deltaOwnershipPercent: registeredPercent - controlPercent,
                    controlCellsWon: cells.controlWon,
                    registeredCellsWon: cells.registeredWon,
                    cellsLost: cells.lost,
                    cellsNewlyGained: cells.gained,
                    strongestWinningMarginControl: cells.controlMargin,
                    strongestWinningMarginRegistered: cells.registeredMargin,
                    validCoveragePercent: coverage * 100
                )
            )
            if index > 0 {
                ProductCameraFoundationTelemetry.logFusion(
                    "FOCUS_MAP_AB_PLANE",
                    "role=\(frames[index].role.rawValue) capture=\(frames[index].captureID.uuidString) adaptive=\(frames[index].classification.rawValue) contiguous=\(planes[index].adaptiveContiguousProductGain.map(String.init) ?? "nil") controlPercent=\(fmt(controlPercent)) registeredPercent=\(fmt(registeredPercent)) delta=\(fmt(registeredPercent - controlPercent)) controlCells=\(cells.controlWon) registeredCells=\(cells.registeredWon) newlyWon=\(cells.gained) lost=\(cells.lost)"
                )
            }
        }
        let diff = mapDiff(control: control, registered: registered)
        let verdict = decide(control: controlQuality, registered: registeredQuality, cancelled: cancelled)
        let fartherRecovered = planes.contains {
            ($0.role == ProductCameraBracketRole.fartherFocusPlane.rawValue
                || $0.role == ProductCameraBracketRole.optionalFartherFocusPlane.rawValue)
                && $0.controlSubjectPercent <= 0
                && $0.registeredSubjectPercent > 0
        }
        return ProductCameraFusionFocusMapABReport(
            controlPolicyVersion: policy.version,
            experimentalPolicyVersion: policy.version,
            onlyDifference: "alternateFocusScoresSampledAfterAcceptedTranslationAtProxyScale",
            transform: transformMeta(policy: policy),
            planes: planes,
            mapDifference: diff,
            controlQuality: controlQuality.map(snapshot(quality:)),
            registeredQuality: registeredQuality.map(snapshot(quality:)),
            verdict: verdict,
            registeredScoringMateriallyImprovedQuality: verdict == .registeredMapClearlyBetter
                || verdict == .registeredMapSomeImprovement,
            fartherPlaneRecovered: fartherRecovered,
            resultOfRecordUnchanged: true,
            cancelled: cancelled,
            timings: timings,
            memory: memory
        )
    }

    static func decide(
        control: ProductCameraFusionQualityReport?,
        registered: ProductCameraFusionQualityReport?,
        cancelled: Bool
    ) -> ProductCameraFusionRegisteredMapVerdict {
        if cancelled { return .registeredMapInconclusive }
        guard let control, let registered,
              control.diagnosticFailed == false,
              registered.diagnosticFailed == false
        else { return .registeredMapInconclusive }
        let classDelta = rank(registered.qualityClass) - rank(control.qualityClass)
        let gainDelta = (registered.sharpnessGainPercent ?? 0) - (control.sharpnessGainPercent ?? 0)
        let worseDelta = registered.worsenedSubjectPercent - control.worsenedSubjectPercent
        if classDelta > 0, gainDelta >= 1, worseDelta <= 0.5 {
            return .registeredMapClearlyBetter
        }
        if classDelta < 0, gainDelta <= -1 || worseDelta >= 1 {
            return .registeredMapWorse
        }
        if control.qualityClass == registered.qualityClass, abs(gainDelta) < 0.5, abs(worseDelta) < 0.5 {
            return .registeredMapEquivalent
        }
        if gainDelta >= 1, worseDelta <= 0 {
            return classDelta > 0 ? .registeredMapClearlyBetter : .registeredMapSomeImprovement
        }
        if gainDelta <= -1 || worseDelta >= 1 {
            return .registeredMapWorse
        }
        if gainDelta > 0, worseDelta <= 0.5 {
            return .registeredMapSomeImprovement
        }
        return .registeredMapEquivalent
    }

    static func logTransform(
        frame: ProductCameraBracketFrameRecord,
        transform: ProductCameraFusionTransform,
        rasterWidth: Int,
        rasterHeight: Int
    ) {
        let aligned = transform.resolved(toWidth: rasterWidth, height: rasterHeight)
        ProductCameraFoundationTelemetry.logFusion(
            "REGISTERED_SCORE_TRANSFORM",
            "capture=\(frame.captureID.uuidString) role=\(frame.role.rawValue) translationProxy=(\(fmt(transform.translationProxyX)),\(fmt(transform.translationProxyY))) translationWorking=(\(fmt(transform.translationWorkingX)),\(fmt(transform.translationWorkingY))) scoringTranslation=(\(fmt(aligned.translationWorkingX)),\(fmt(aligned.translationWorkingY))) scoringRaster=\(rasterWidth)x\(rasterHeight) registrationProxy=\(transform.proxyWidth)x\(transform.proxyHeight) working=\(transform.workingWidth)x\(transform.workingHeight) equation=\(equation) sign=\(signConvention) sampling=\(samplingMode)"
        )
    }

    static func writeArtifacts(
        sequenceID: UUID,
        control: ProductCameraFocusMap,
        registered: ProductCameraFocusMap,
        controlScores: [[Double]],
        registeredScores: [[Double]],
        controlJPEG: Data?,
        registeredJPEG: Data?
    ) {
        let size = ProductCameraFusionRenderer.workingSize(
            width: max(control.grid * 8, 32),
            height: max(control.grid * 8, 32),
            maxLongEdge: 256
        )
        if let image = ProductCameraFusionEffectiveness.scoreMapImage(
            map: control, planeScores: controlScores, width: size.0, height: size.1
        ), let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeABFile(sequenceID: sequenceID, name: "control-focus-map.png", data: png)
        }
        if let image = ProductCameraFusionEffectiveness.scoreMapImage(
            map: registered, planeScores: registeredScores, width: size.0, height: size.1
        ), let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeABFile(sequenceID: sequenceID, name: "registered-focus-map.png", data: png)
        }
        if let image = diffMapImage(control: control, registered: registered, width: size.0, height: size.1),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeABFile(sequenceID: sequenceID, name: "focus-map-diff.png", data: png)
        }
        if let controlJPEG {
            try? ProductCameraFusionStore.writeABFile(
                sequenceID: sequenceID, name: "control-candidate.jpg", data: controlJPEG
            )
        }
        if let registeredJPEG {
            try? ProductCameraFusionStore.writeABFile(
                sequenceID: sequenceID, name: "registered-map-candidate.jpg", data: registeredJPEG
            )
        }
    }

    static func writeDifferingRegionCrops(
        sequenceID: UUID,
        control: ProductCameraFocusMap,
        registered: ProductCameraFocusMap,
        bestPixels: [UInt8],
        controlPixels: [UInt8]?,
        registeredPixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        maxRegions: Int = 4
    ) {
        let cells = differingCells(control: control, registered: registered).prefix(maxRegions)
        let grid = max(control.grid, 1)
        let cellW = max(1, width / grid)
        let cellH = max(1, height / grid)
        for (offset, cell) in cells.enumerated() {
            let row = cell / grid
            let col = cell % grid
            let rect = CGRect(x: col * cellW, y: row * cellH, width: cellW, height: cellH)
            let prefix = String(format: "diff-%02d", offset + 1)
            func write(_ name: String, pixels: [UInt8]?) {
                guard let pixels,
                      let jpeg = ProductCameraFusionQualityEvaluator.cropJPEG(
                        pixels: pixels,
                        width: width,
                        height: height,
                        bytesPerRow: bytesPerRow,
                        rect: rect
                      )
                else { return }
                try? ProductCameraFusionStore.writeABFile(sequenceID: sequenceID, name: name, data: jpeg)
            }
            write("\(prefix)-best.jpg", pixels: bestPixels)
            write("\(prefix)-control.jpg", pixels: controlPixels)
            write("\(prefix)-registered.jpg", pixels: registeredPixels)
            let meta: [String: Any] = [
                "cell": cell,
                "controlOwner": control.planeIndex.indices.contains(cell) ? control.planeIndex[cell] : 0,
                "registeredOwner": registered.planeIndex.indices.contains(cell) ? registered.planeIndex[cell] : 0,
                "rect": ["x": col * cellW, "y": row * cellH, "width": cellW, "height": cellH],
                "space": ProductCameraFusionWorkingSpace.name
            ]
            if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
                try? ProductCameraFusionStore.writeABFile(sequenceID: sequenceID, name: "\(prefix).json", data: data)
            }
        }
    }

    static func snapshot(quality: ProductCameraFusionQualityReport) -> ProductCameraFusionFocusMapABQuality {
        ProductCameraFusionFocusMapABQuality(
            sharpnessGainPercent: quality.sharpnessGainPercent,
            improvedSubjectPercent: quality.improvedSubjectPercent,
            worsenedSubjectPercent: quality.worsenedSubjectPercent,
            unchangedSubjectPercent: quality.unchangedSubjectPercent,
            improvedTiles: quality.tiles.improvedCount,
            worsenedTiles: quality.tiles.worsenedCount,
            strongestLocalGainPercent: quality.tiles.strongestLocalGainPercent,
            strongestLocalRegressionPercent: quality.tiles.strongestLocalRegressionPercent,
            backgroundChangedPercent: quality.backgroundChangedPercent,
            registrationRisk: quality.registrationRisk,
            qualityClass: quality.qualityClass.rawValue,
            decisionReason: quality.decisionReason,
            artifactsFlagged: quality.artifacts.flagged
        )
    }

    // MARK: - Scoring

    private static func scoreCellIntegerShift(
        raster: CaptureSharpnessKernel.Raster,
        region: CGRect,
        shiftX: Int,
        shiftY: Int,
        minimumValidFraction: Double
    ) -> (score: Double, validFraction: Double, sampled: Int) {
        let width = raster.width
        let height = raster.height
        let x0 = max(0, Int(region.minX.rounded()))
        let y0 = max(0, Int(region.minY.rounded()))
        let x1 = min(width, Int(region.maxX.rounded()))
        let y1 = min(height, Int(region.maxY.rounded()))
        guard x0 < x1, y0 < y1 else { return (invalidScore, 0, 0) }
        let total = (x1 - x0) * (y1 - y0)
        let ax0 = max(0, x0 - shiftX)
        let ay0 = max(0, y0 - shiftY)
        let ax1 = min(width, x1 - shiftX)
        let ay1 = min(height, y1 - shiftY)
        let valid = max(0, ax1 - ax0) * max(0, ay1 - ay0)
        let fraction = Double(valid) / Double(max(total, 1))
        guard fraction + 1e-9 >= minimumValidFraction, ax1 > ax0, ay1 > ay0 else {
            return (invalidScore, fraction, valid)
        }
        let score = CaptureSharpnessKernel.blurScore(
            raster: raster,
            region: CGRect(x: ax0, y: ay0, width: ax1 - ax0, height: ay1 - ay0)
        )
        return (score, fraction, valid)
    }

    private static func scoreCellGeneral(
        raster: CaptureSharpnessKernel.Raster,
        tx: Double,
        ty: Double,
        region: CGRect,
        mask: inout [Bool],
        marked: inout [Int],
        minimumValidFraction: Double
    ) -> (score: Double, validFraction: Double, sampled: Int) {
        let width = raster.width
        let height = raster.height
        let x0 = max(0, Int(region.minX.rounded()))
        let y0 = max(0, Int(region.minY.rounded()))
        let x1 = min(width, Int(region.maxX.rounded()))
        let y1 = min(height, Int(region.maxY.rounded()))
        guard x0 < x1, y0 < y1 else { return (invalidScore, 0, 0) }
        for index in marked {
            if mask.indices.contains(index) { mask[index] = false }
        }
        marked.removeAll(keepingCapacity: true)
        var valid = 0
        var total = 0
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in y0..<y1 {
            for x in x0..<x1 {
                total += 1
                let sx = Int((Double(x) - tx).rounded())
                let sy = Int((Double(y) - ty).rounded())
                guard sx >= 0, sy >= 0, sx < width, sy < height else { continue }
                let idx = sy * width + sx
                if mask.indices.contains(idx) {
                    mask[idx] = true
                    marked.append(idx)
                }
                valid += 1
                minX = min(minX, sx)
                minY = min(minY, sy)
                maxX = max(maxX, sx)
                maxY = max(maxY, sy)
            }
        }
        let fraction = Double(valid) / Double(max(total, 1))
        guard fraction + 1e-9 >= minimumValidFraction, maxX >= minX else {
            return (invalidScore, fraction, valid)
        }
        let score = CaptureSharpnessKernel.blurScore(
            raster: raster,
            region: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1),
            mask: mask
        )
        return (score, fraction, valid)
    }

    /// Pre-optimization Gate 3B.5 cell scorer. Clears the full proxy mask every cell.
    private static func scoreCellReference(
        raster: CaptureSharpnessKernel.Raster,
        transform: ProductCameraFusionTransform,
        region: CGRect,
        mask: inout [Bool],
        minimumValidFraction: Double
    ) -> (score: Double, validFraction: Double) {
        let width = raster.width
        let height = raster.height
        let x0 = max(0, Int(region.minX.rounded()))
        let y0 = max(0, Int(region.minY.rounded()))
        let x1 = min(width, Int(region.maxX.rounded()))
        let y1 = min(height, Int(region.maxY.rounded()))
        guard x0 < x1, y0 < y1 else { return (invalidScore, 0) }
        for i in mask.indices { mask[i] = false }
        var valid = 0
        var total = 0
        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1
        for y in y0..<y1 {
            for x in x0..<x1 {
                total += 1
                guard let sample = sampleAlternate(
                    referenceX: Double(x),
                    referenceY: Double(y),
                    transform: transform,
                    rasterWidth: width,
                    rasterHeight: height
                ) else { continue }
                let idx = sample.1 * width + sample.0
                if mask.indices.contains(idx) {
                    mask[idx] = true
                }
                valid += 1
                minX = min(minX, sample.0)
                minY = min(minY, sample.1)
                maxX = max(maxX, sample.0)
                maxY = max(maxY, sample.1)
            }
        }
        let fraction = Double(valid) / Double(max(total, 1))
        guard fraction + 1e-9 >= minimumValidFraction, maxX >= minX else {
            return (invalidScore, fraction)
        }
        let score = CaptureSharpnessKernel.blurScore(
            raster: raster,
            region: CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1),
            mask: mask
        )
        return (score, fraction)
    }

    // MARK: - Compare helpers

    private static func cellStats(
        plane: Int,
        control: ProductCameraFocusMap,
        registered: ProductCameraFocusMap,
        controlScores: [[Double]],
        registeredScores: [[Double]]
    ) -> (controlWon: Int, registeredWon: Int, lost: Int, gained: Int, controlMargin: Double, registeredMargin: Double) {
        var controlWon = 0
        var registeredWon = 0
        var lost = 0
        var gained = 0
        var controlMargin = 0.0
        var registeredMargin = 0.0
        let count = min(control.planeIndex.count, registered.planeIndex.count)
        for cell in 0..<count where control.productMask.indices.contains(cell) && control.productMask[cell] {
            let cOwner = control.planeIndex[cell]
            let rOwner = registered.planeIndex[cell]
            if cOwner == plane { controlWon += 1 }
            if rOwner == plane { registeredWon += 1 }
            if cOwner == plane, rOwner != plane { lost += 1 }
            if cOwner != plane, rOwner == plane { gained += 1 }
            if plane > 0 {
                let baseC = score(controlScores, plane: 0, cell: cell)
                let altC = score(controlScores, plane: plane, cell: cell)
                let baseR = score(registeredScores, plane: 0, cell: cell)
                let altR = score(registeredScores, plane: plane, cell: cell)
                if cOwner == plane { controlMargin = max(controlMargin, altC - baseC) }
                if rOwner == plane { registeredMargin = max(registeredMargin, altR - baseR) }
            }
        }
        return (controlWon, registeredWon, lost, gained, controlMargin, registeredMargin)
    }

    static func mapDiff(control: ProductCameraFocusMap, registered: ProductCameraFocusMap) -> ProductCameraFusionFocusMapABDiff {
        var unchangedBaseline = 0
        var unchangedAlternate = 0
        var newly = 0
        var lost = 0
        var switched = 0
        let count = min(control.planeIndex.count, registered.planeIndex.count)
        for cell in 0..<count where control.productMask.indices.contains(cell) && control.productMask[cell] {
            let c = control.planeIndex[cell]
            let r = registered.planeIndex[cell]
            if c == 0, r == 0 { unchangedBaseline += 1 }
            else if c == r { unchangedAlternate += 1 }
            else if c == 0, r != 0 { newly += 1 }
            else if c != 0, r == 0 { lost += 1 }
            else { switched += 1 }
        }
        return ProductCameraFusionFocusMapABDiff(
            unchangedBaselineCells: unchangedBaseline,
            unchangedAlternateCells: unchangedAlternate,
            newlyAlternateCells: newly,
            lostAlternateCells: lost,
            switchedAlternateCells: switched
        )
    }

    static func differingCells(control: ProductCameraFocusMap, registered: ProductCameraFocusMap) -> [Int] {
        var cells: [Int] = []
        let count = min(control.planeIndex.count, registered.planeIndex.count)
        for cell in 0..<count where control.productMask.indices.contains(cell) && control.productMask[cell] {
            if control.planeIndex[cell] != registered.planeIndex[cell] {
                cells.append(cell)
            }
        }
        return cells
    }

    static func diffMapImage(
        control: ProductCameraFocusMap,
        registered: ProductCameraFocusMap,
        width: Int,
        height: Int
    ) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let grid = max(control.grid, 1)
        for y in 0..<height {
            for x in 0..<width {
                let cell = min(
                    control.planeIndex.count - 1,
                    (y * grid / max(height, 1)) * grid + (x * grid / max(width, 1))
                )
                let c = control.planeIndex.indices.contains(cell) ? control.planeIndex[cell] : 0
                let r = registered.planeIndex.indices.contains(cell) ? registered.planeIndex[cell] : 0
                let inProduct = control.productMask.indices.contains(cell) && control.productMask[cell]
                let color: (UInt8, UInt8, UInt8)
                if !inProduct {
                    color = (24, 24, 28)
                } else if c == 0, r == 0 {
                    color = (70, 70, 78)
                } else if c == r {
                    color = (60, 140, 90)
                } else if c == 0, r != 0 {
                    color = (70, 220, 110)
                } else if c != 0, r == 0 {
                    color = (220, 70, 70)
                } else {
                    color = (240, 200, 60)
                }
                let i = y * bytesPerRow + x * 4
                pixels[i] = color.0
                pixels[i + 1] = color.1
                pixels[i + 2] = color.2
                pixels[i + 3] = 255
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    private static func score(_ planes: [[Double]], plane: Int, cell: Int) -> Double {
        guard planes.indices.contains(plane), planes[plane].indices.contains(cell) else { return 0 }
        return planes[plane][cell]
    }

    private static func averageCoverage(_ values: [Double], mask: [Bool]) -> Double {
        var sum = 0.0
        var count = 0
        for i in 0..<min(values.count, mask.count) where mask[i] {
            sum += values[i]
            count += 1
        }
        return count > 0 ? sum / Double(count) : 0
    }

    private static func contiguousGain(from reasons: [String]) -> Int? {
        for reason in reasons {
            if reason.hasPrefix("contiguousProductGain="),
               let value = Int(reason.split(separator: "=").last ?? "") {
                return value
            }
        }
        return nil
    }

    private static func rank(_ quality: ProductCameraFusionQualityClass) -> Int {
        switch quality {
        case .fusionAccepted: return 3
        case .fusionNoMeaningfulGain: return 2
        case .fusionRejectedSharpnessRegression,
             .fusionRejectedArtifacts,
             .fusionRejectedBackgroundChange,
             .fusionRejectedRegistrationRisk: return 1
        case .fusionFailed: return 0
        }
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.3f", value)
    }
}
#endif
