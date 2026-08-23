#if DEBUG
import CoreGraphics
import Foundation

/// Gate 3B.3 DEBUG quality evaluation. Compares Best Single vs a rendered fused candidate
/// on the validation proxy. Does not change Gate 3B.2 watchdog, registration, or map thresholds.
enum ProductCameraFusionQualityEvaluator {
    private struct Tile {
        var index: Int
        var tx: Int
        var ty: Int
        var x0: Int
        var y0: Int
        var x1: Int
        var y1: Int
        var subjectPixels: Int
        var bestSharpness: Double
        var fusedSharpness: Double
        var fractional: Double
        var improved: Bool
        var worsened: Bool
        var meanAbsDelta: Double
        var alternatePlane: Bool
    }

    struct Evaluation: Equatable {
        var report: ProductCameraFusionQualityReport
        var mapPNG: Data?
        var proxyWidth: Int
        var proxyHeight: Int
    }

    static func evaluate(
        fused: CGImage,
        bestSingle: CGImage,
        map: ProductCameraFocusMap,
        transforms: [UUID: ProductCameraFusionTransform],
        frames: [ProductCameraBracketFrameRecord],
        bestSingleCaptureID: UUID?,
        validation: ProductCameraFusionValidation?,
        policy: ProductCameraFusionPolicy = .current,
        workingWidth: Int,
        workingHeight: Int,
        shouldContinue: () -> Bool = { true }
    ) -> Evaluation {
        let started = ProcessInfo.processInfo.systemUptime
        func durationMs() -> Int {
            max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        }
        func failed(_ reason: String) -> Evaluation {
            Evaluation(
                report: .diagnosticFailure(reason: reason, durationMs: durationMs()),
                mapPNG: nil,
                proxyWidth: 0,
                proxyHeight: 0
            )
        }
        guard shouldContinue() else {
            return failed("cancelled")
        }
        guard let fusedRaster = ProductCameraFusionValidator.raster(from: fused),
              let bestRaster = ProductCameraFusionValidator.raster(from: bestSingle),
              fusedRaster.width == bestRaster.width,
              fusedRaster.height == bestRaster.height
        else {
            return failed("qualityRasterFailed")
        }
        guard shouldContinue() else {
            return failed("cancelled")
        }

        let width = fusedRaster.width
        let height = fusedRaster.height
        let subjectMask = map.subjectPixelMask(width: width, height: height)
            ?? rectangularProductMask(map: map, width: width, height: height)
        let subjectPixels = subjectMask.filter { $0 }.count
        guard subjectPixels > 8 else {
            return failed("emptyProductROI")
        }

        let bestSharp = validation?.bestSingleSharpness
            ?? ProductCameraFusionValidator.measureSharpness(raster: bestRaster, map: map)
        guard shouldContinue() else {
            return failed("cancelled")
        }
        let fusedSharp = validation?.fusedSharpness
            ?? ProductCameraFusionValidator.measureSharpness(raster: fusedRaster, map: map)
        let gainPercent: Double?
        if let bestRaw = bestSharp.sharpnessRaw, let fusedRaw = fusedSharp.sharpnessRaw,
           let delta = ProductCameraFusionValidator.rawSharpnessDelta(bestRaw: bestRaw, fusedRaw: fusedRaw) {
            gainPercent = delta.percent
        } else {
            gainPercent = validation?.sharpnessChangePercent
        }

        let tiles = measureTiles(
            fused: fusedRaster,
            best: bestRaster,
            map: map,
            subjectMask: subjectMask,
            policy: policy,
            shouldContinue: shouldContinue
        )
        guard shouldContinue() else {
            return failed("cancelled")
        }

        let tileStats = summarizeTiles(tiles, subjectPixels: subjectPixels)
        let area = subjectAreaPercents(tiles: tiles, subjectPixels: subjectPixels)
        let background = backgroundMetrics(
            fused: fusedRaster,
            best: bestRaster,
            subjectMask: subjectMask,
            policy: policy
        )
        let artifacts = artifactMetrics(
            fused: fusedRaster,
            best: bestRaster,
            map: map,
            subjectMask: subjectMask,
            tiles: tiles,
            validation: validation,
            policy: policy
        )
        let contributions = contributionMetrics(
            map: map,
            frames: frames,
            bestSingleCaptureID: bestSingleCaptureID,
            policy: policy
        )
        let registration = registrationMetrics(
            transforms: transforms,
            bestSingleCaptureID: bestSingleCaptureID
        )
        let registrationRisk = hasRegistrationRisk(
            registration: registration,
            bestSingleCaptureID: bestSingleCaptureID,
            policy: policy
        )
        let crops = selectCrops(
            tiles: tiles,
            map: map,
            width: width,
            height: height,
            workingWidth: workingWidth > 0 ? workingWidth : width,
            workingHeight: workingHeight > 0 ? workingHeight : height
        )

        let decision = decide(
            validation: validation,
            policy: policy,
            gainPercent: gainPercent,
            improvedSubjectPercent: area.improved,
            worsenedSubjectPercent: area.worsened,
            tiles: tiles,
            artifacts: artifacts,
            backgroundExceedsPolicy: background.exceedsPolicy,
            registrationRisk: registrationRisk,
            contributions: contributions,
            diagnosticAvailable: bestSharp.analysisAvailable && fusedSharp.analysisAvailable
        )

        let report = ProductCameraFusionQualityReport(
            qualityClass: decision.qualityClass,
            decisionReason: decision.reason,
            subjectMaskReliable: map.subjectReliable,
            subjectCoveragePercent: map.subjectCoveragePercent > 0
                ? map.subjectCoveragePercent
                : Double(subjectPixels) / Double(max(width * height, 1)) * 100,
            bestSingleSubjectSharpness: bestSharp.sharpnessRaw,
            fusedSubjectSharpness: fusedSharp.sharpnessRaw,
            sharpnessGainPercent: gainPercent,
            improvedSubjectPercent: area.improved,
            worsenedSubjectPercent: area.worsened,
            unchangedSubjectPercent: area.unchanged,
            tiles: tileStats,
            backgroundChangedPercent: background.changedPercent,
            significantBackgroundChangedPercent: background.significantPercent,
            backgroundChangeClustersNearBoundary: background.clustersNearBoundary,
            backgroundExceedsPolicy: background.exceedsPolicy,
            artifacts: artifacts,
            registrationRisk: registrationRisk,
            registration: registration,
            contributions: contributions,
            crops: crops,
            resultOfRecord: decision.qualityClass == .fusionAccepted ? "fused" : "bestSingle",
            fallbackReason: decision.qualityClass == .fusionAccepted ? nil : decision.reason,
            durationMs: durationMs(),
            diagnosticFailed: false,
            diagnosticFailureReason: nil
        )
        let mapPNG: Data?
        if shouldContinue(),
           let image = qualityMapImage(
            map: map,
            tiles: tiles.map {
                ($0.x0, $0.y0, $0.x1, $0.y1, $0.improved, $0.worsened, $0.alternatePlane)
            },
            imageWidth: width,
            imageHeight: height,
            width: 256,
            height: 192
           ) {
            mapPNG = ProductCameraFoundationImageIO.encodePNG(cgImage: image)
        } else {
            mapPNG = nil
        }
        return Evaluation(
            report: report,
            mapPNG: mapPNG,
            proxyWidth: width,
            proxyHeight: height
        )
    }

    static func logTelemetry(sequenceID: UUID, report: ProductCameraFusionQualityReport) {
        let fmt: (Double?) -> String = { value in
            value.map { String(format: "%.3f", $0) } ?? "nil"
        }
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_SHARPNESS",
            "best=\(fmt(report.bestSingleSubjectSharpness)) fused=\(fmt(report.fusedSubjectSharpness)) gainPercent=\(fmt(report.sharpnessGainPercent))"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_SUBJECT",
            "improvedPercent=\(String(format: "%.3f", report.improvedSubjectPercent)) worsenedPercent=\(String(format: "%.3f", report.worsenedSubjectPercent)) unchangedPercent=\(String(format: "%.3f", report.unchangedSubjectPercent))"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_TILES",
            "improved=\(report.tiles.improvedCount) worsened=\(report.tiles.worsenedCount) unchanged=\(report.tiles.unchangedCount)"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_ARTIFACTS",
            "ghosting=\(String(format: "%.4f", report.artifacts.ghosting)) halo=\(String(format: "%.4f", report.artifacts.halo)) seam=\(String(format: "%.4f", report.artifacts.seam))"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_BACKGROUND",
            "changedPercent=\(String(format: "%.4f", report.backgroundChangedPercent)) significantPercent=\(String(format: "%.4f", report.significantBackgroundChangedPercent))"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_REGISTRATION",
            "risk=\(report.registrationRisk)"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_DECISION",
            "class=\(report.qualityClass.rawValue) reason=\(report.decisionReason)"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "QUALITY_END",
            "sequence=\(sequenceID.uuidString) durationMs=\(report.durationMs)"
        )
    }

    static func qualityMapPNG(
        map: ProductCameraFocusMap,
        tiles: [(x0: Int, y0: Int, x1: Int, y1: Int, improved: Bool, worsened: Bool, alternate: Bool)],
        imageWidth: Int,
        imageHeight: Int,
        width: Int = 256,
        height: Int = 192
    ) -> Data? {
        guard let image = qualityMapImage(
            map: map,
            tiles: tiles,
            imageWidth: imageWidth,
            imageHeight: imageHeight,
            width: width,
            height: height
        ) else { return nil }
        return ProductCameraFoundationImageIO.encodePNG(cgImage: image)
    }

    static func qualityMapImage(
        report: ProductCameraFusionQualityReport,
        map: ProductCameraFocusMap,
        fusedWidth: Int,
        fusedHeight: Int,
        width: Int = 256,
        height: Int = 192
    ) -> CGImage? {
        let tiles = report.crops.map { crop in
            (
                x0: crop.x,
                y0: crop.y,
                x1: crop.x + crop.width,
                y1: crop.y + crop.height,
                improved: crop.reason.contains("improvement"),
                worsened: crop.reason.contains("regression"),
                alternate: crop.reason.contains("plane") || crop.reason.contains("boundary")
            )
        }
        return qualityMapImage(
            map: map,
            tiles: tiles,
            imageWidth: fusedWidth,
            imageHeight: fusedHeight,
            width: width,
            height: height
        )
    }

    static func cropJPEG(from image: CGImage, rect: CGRect) -> Data? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        return cropJPEG(pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
    }

    static func cropJPEG(
        pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        rect: CGRect
    ) -> Data? {
        let crop = clampedRect(rect, width: width, height: height)
        let cw = Int(crop.width.rounded())
        let ch = Int(crop.height.rounded())
        let x0 = Int(crop.minX.rounded())
        let y0 = Int(crop.minY.rounded())
        guard cw >= 1, ch >= 1 else { return nil }
        var out = [UInt8](repeating: 0, count: ch * cw * 4)
        for y in 0..<ch {
            let srcY = min(height - 1, y0 + y)
            for x in 0..<cw {
                let srcX = min(width - 1, x0 + x)
                let si = srcY * bytesPerRow + srcX * 4
                let di = (y * cw + x) * 4
                guard si + 3 < pixels.count else { continue }
                out[di] = pixels[si]
                out[di + 1] = pixels[si + 1]
                out[di + 2] = pixels[si + 2]
                out[di + 3] = pixels[si + 3]
            }
        }
        guard let image = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: out,
            width: cw,
            height: ch,
            bytesPerRow: cw * 4
        ) else { return nil }
        return ProductCameraFoundationImageIO.encodeJPEG(cgImage: image, quality: 0.92)
    }

    static func workingRect(fromProxy rect: CGRect, proxyWidth: Int, proxyHeight: Int, workingWidth: Int, workingHeight: Int) -> CGRect {
        let sx = proxyWidth > 0 ? Double(workingWidth) / Double(proxyWidth) : 1
        let sy = proxyHeight > 0 ? Double(workingHeight) / Double(proxyHeight) : 1
        return CGRect(
            x: rect.minX * sx,
            y: rect.minY * sy,
            width: max(1, rect.width * sx),
            height: max(1, rect.height * sy)
        )
    }

    // MARK: - Decision

    private struct Decision {
        var qualityClass: ProductCameraFusionQualityClass
        var reason: String
    }

    private static func decide(
        validation: ProductCameraFusionValidation?,
        policy: ProductCameraFusionPolicy,
        gainPercent: Double?,
        improvedSubjectPercent: Double,
        worsenedSubjectPercent: Double,
        tiles: [Tile],
        artifacts: ProductCameraFusionQualityArtifacts,
        backgroundExceedsPolicy: Bool,
        registrationRisk: Bool,
        contributions: [ProductCameraFusionQualityContribution],
        diagnosticAvailable: Bool
    ) -> Decision {
        let minGainPercent = policy.minProductCoverageGain * 100
        let meaningfulAlternate = contributions.contains { $0.planeIndex != 0 && $0.meaningful }
        if !diagnosticAvailable {
            return Decision(qualityClass: .fusionFailed, reason: "sharpnessUnavailable")
        }
        if registrationRisk {
            return Decision(qualityClass: .fusionRejectedRegistrationRisk, reason: "registrationRisk")
        }
        if !artifacts.flagged.isEmpty {
            return Decision(
                qualityClass: .fusionRejectedArtifacts,
                reason: artifacts.flagged.first ?? "artifacts"
            )
        }
        if backgroundExceedsPolicy {
            return Decision(qualityClass: .fusionRejectedBackgroundChange, reason: "backgroundReplacement")
        }
        let localCollapse = tiles.contains {
            $0.subjectPixels >= 32
                && $0.bestSharpness > 1e-5
                && $0.fractional <= -policy.maxGlobalQualityDrop
        }
        let regressionArea = worsenedSubjectPercent >= minGainPercent
            && worsenedSubjectPercent + 1e-9 >= improvedSubjectPercent
        if localCollapse || regressionArea {
            return Decision(
                qualityClass: .fusionRejectedSharpnessRegression,
                reason: localCollapse ? "localSharpnessCollapse" : "subjectSharpnessRegression"
            )
        }
        let fractionalGain = (gainPercent ?? 0) / 100
        let noGlobalGain = fractionalGain + 1e-12 < policy.minProductCoverageGain
        let noAreaGain = improvedSubjectPercent + 1e-12 < minGainPercent
        if noGlobalGain || noAreaGain || !meaningfulAlternate {
            let reason: String
            if !meaningfulAlternate {
                reason = "negligibleAlternateContribution"
            } else if noAreaGain {
                reason = "noMeaningfulGain"
            } else {
                reason = "noMeaningfulGain"
            }
            return Decision(qualityClass: .fusionNoMeaningfulGain, reason: reason)
        }
        if let validation, !validation.passed {
            if validation.reason == "noMeaningfulGain" {
                return Decision(qualityClass: .fusionNoMeaningfulGain, reason: validation.reason)
            }
            return Decision(qualityClass: .fusionRejectedArtifacts, reason: validation.reason)
        }
        return Decision(qualityClass: .fusionAccepted, reason: "ok")
    }

    // MARK: - Tiles

    private static func measureTiles(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        map: ProductCameraFocusMap,
        subjectMask: [Bool],
        policy: ProductCameraFusionPolicy,
        shouldContinue: () -> Bool
    ) -> [Tile] {
        let width = fused.width
        let height = fused.height
        let grid = tileGrid(width: width, height: height)
        var tiles: [Tile] = []
        tiles.reserveCapacity(grid * grid)
        for ty in 0..<grid {
            guard shouldContinue() else { return tiles }
            for tx in 0..<grid {
                let x0 = tx * width / grid
                let y0 = ty * height / grid
                let x1 = (tx + 1) * width / grid
                let y1 = (ty + 1) * height / grid
                var tileMask = [Bool](repeating: false, count: width * height)
                var count = 0
                var absDelta = 0.0
                var alternate = false
                for y in y0..<y1 {
                    for x in x0..<x1 {
                        let i = y * width + x
                        guard subjectMask.indices.contains(i), subjectMask[i] else { continue }
                        tileMask[i] = true
                        count += 1
                        if i < fused.luminance.count, i < best.luminance.count {
                            absDelta += abs(fused.luminance[i] - best.luminance[i])
                        }
                        let cell = focusCell(x: x, y: y, width: width, height: height, grid: map.grid)
                        if map.planeIndex.indices.contains(cell), map.planeIndex[cell] != 0 {
                            alternate = true
                        }
                    }
                }
                guard count >= 16 else { continue }
                let region = CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
                let bestStats = CaptureSharpnessKernel.laplacianStats(
                    raster: best,
                    region: region,
                    mask: tileMask,
                    requireNeighborsInMask: true
                )
                let fusedStats = CaptureSharpnessKernel.laplacianStats(
                    raster: fused,
                    region: region,
                    mask: tileMask,
                    requireNeighborsInMask: true
                )
                let bestVar = bestStats?.variance ?? 0
                let fusedVar = fusedStats?.variance ?? 0
                let measurable = max(bestVar, fusedVar) > 1e-5
                let fractional: Double
                if !measurable {
                    fractional = 0
                } else if bestVar > 1e-5 {
                    fractional = (fusedVar - bestVar) / bestVar
                } else if fusedVar > 1e-5 {
                    fractional = 1
                } else {
                    fractional = 0
                }
                tiles.append(
                    Tile(
                        index: ty * grid + tx,
                        tx: tx,
                        ty: ty,
                        x0: x0,
                        y0: y0,
                        x1: x1,
                        y1: y1,
                        subjectPixels: count,
                        bestSharpness: bestVar,
                        fusedSharpness: fusedVar,
                        fractional: fractional,
                        improved: measurable && fractional + 1e-12 >= policy.minProductCoverageGain,
                        worsened: measurable && fractional <= -policy.minProductCoverageGain,
                        meanAbsDelta: absDelta / Double(count),
                        alternatePlane: alternate
                    )
                )
            }
        }
        return tiles
    }

    private static func summarizeTiles(_ tiles: [Tile], subjectPixels: Int) -> ProductCameraFusionQualityTileStats {
        let improved = tiles.filter(\.improved)
        let worsened = tiles.filter(\.worsened)
        let unchanged = tiles.filter { !$0.improved && !$0.worsened }
        let gain = improved.max(by: { $0.fractional < $1.fractional })
        let drop = worsened.min(by: { $0.fractional < $1.fractional })
            ?? tiles.min(by: { $0.fractional < $1.fractional })
        return ProductCameraFusionQualityTileStats(
            improvedCount: improved.count,
            worsenedCount: worsened.count,
            unchangedCount: unchanged.count,
            strongestLocalGainPercent: gain.map { $0.fractional * 100 },
            strongestLocalRegressionPercent: drop.map { $0.fractional * 100 },
            strongestGainSubjectCoveragePercent: coverage(gain?.subjectPixels ?? 0, subjectPixels),
            strongestRegressionSubjectCoveragePercent: coverage(drop?.subjectPixels ?? 0, subjectPixels)
        )
    }

    private static func subjectAreaPercents(tiles: [Tile], subjectPixels: Int) -> (improved: Double, worsened: Double, unchanged: Double) {
        let improved = tiles.filter(\.improved).reduce(0) { $0 + $1.subjectPixels }
        let worsened = tiles.filter(\.worsened).reduce(0) { $0 + $1.subjectPixels }
        let classified = improved + worsened
        let unchanged = max(0, subjectPixels - classified)
        return (
            coverage(improved, subjectPixels),
            coverage(worsened, subjectPixels),
            coverage(unchanged, subjectPixels)
        )
    }

    // MARK: - Background / artifacts / registration

    private static func backgroundMetrics(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool],
        policy: ProductCameraFusionPolicy
    ) -> (changedPercent: Double, significantPercent: Double, clustersNearBoundary: Bool, exceedsPolicy: Bool) {
        let expanded = ProductCameraFusionSubjectMask.dilate(
            subjectMask,
            width: fused.width,
            height: fused.height,
            radius: 3
        )
        let count = min(fused.luminance.count, best.luminance.count)
        var changed = 0
        var significant = 0
        var nearBoundary = 0
        var total = 0
        for i in 0..<min(count, subjectMask.count) {
            guard !subjectMask[i] else { continue }
            total += 1
            let delta = abs(fused.luminance[i] - best.luminance[i])
            if delta > 0.04 {
                changed += 1
                if expanded.indices.contains(i), expanded[i] {
                    nearBoundary += 1
                }
            }
            if delta > 0.08 {
                significant += 1
            }
        }
        let changedPercent = total > 0 ? Double(changed) / Double(total) : 0
        let significantPercent = total > 0 ? Double(significant) / Double(total) : 0
        let clusters = changed > 0 && Double(nearBoundary) / Double(changed) >= 0.60
        return (
            changedPercent,
            significantPercent,
            clusters,
            changedPercent > policy.maxBackgroundReplacementPercent
        )
    }

    private static func artifactMetrics(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        map: ProductCameraFocusMap,
        subjectMask: [Bool],
        tiles: [Tile],
        validation: ProductCameraFusionValidation?,
        policy: ProductCameraFusionPolicy
    ) -> ProductCameraFusionQualityArtifacts {
        let ghost = validation?.artifacts.ghostEdgeScore ?? 0
        let seam = validation?.artifacts.gridSeamRatio ?? 0
        let halo = haloScore(fused: fused, best: best, subjectMask: subjectMask)
        let ringing = ringingScore(fused: fused, best: best, subjectMask: subjectMask)
        let edgeJump = boundaryJumpRatio(fused: fused, subjectMask: subjectMask)
        let texture = textureCorruption(tiles: tiles, policy: policy)
        var flagged: [String] = validation?.artifacts.failedChecks.filter {
            $0 != "noMeaningfulGain" && $0 != "localSharpnessCollapse" && $0 != "backgroundReplacement"
        } ?? []
        if ghost > policy.maxGhostEdgeScore, !flagged.contains("ghostedEdges") {
            flagged.append("ghostedEdges")
        }
        if seam > policy.maxGridSeamRatio, !flagged.contains("tileSeams") {
            flagged.append("tileSeams")
        }
        if halo > policy.maxMeanAbsExposureDelta, !flagged.contains("halo") {
            let interior = interiorMeanAbsDelta(fused: fused, best: best, subjectMask: subjectMask)
            let far = farBackgroundMeanAbsDelta(fused: fused, best: best, subjectMask: subjectMask)
            if halo > interior + policy.maxMeanAbsExposureDelta, halo > far + policy.maxMeanAbsExposureDelta {
                flagged.append("halo")
            }
        }
        if ringing > policy.maxGhostEdgeScore, ghost > policy.maxGhostEdgeScore * 0.5, !flagged.contains("ringing") {
            flagged.append("ringing")
        }
        if edgeJump > policy.maxGridSeamRatio, ghost > policy.maxGhostEdgeScore * 0.5, !flagged.contains("edgeDiscontinuities") {
            flagged.append("edgeDiscontinuities")
        }
        // Texture corruption is reported but classified as sharpness regression, not a hard artifact.
        return ProductCameraFusionQualityArtifacts(
            ghosting: ghost,
            halo: halo,
            seam: seam,
            ringing: ringing,
            doubleEdges: ghost,
            edgeDiscontinuities: edgeJump,
            textureCorruption: texture,
            flagged: flagged
        )
    }

    private static func contributionMetrics(
        map: ProductCameraFocusMap,
        frames: [ProductCameraBracketFrameRecord],
        bestSingleCaptureID: UUID?,
        policy: ProductCameraFusionPolicy
    ) -> [ProductCameraFusionQualityContribution] {
        let percents = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: map)
        let threshold = policy.minProductCoverageGain * 100
        var rows: [ProductCameraFusionQualityContribution] = []
        for (index, percent) in percents.enumerated() {
            let frame: ProductCameraBracketFrameRecord?
            if index == 0 {
                frame = frames.first(where: { $0.captureID == bestSingleCaptureID }) ?? frames.first
            } else {
                let others = frames.filter { $0.captureID != bestSingleCaptureID }
                frame = others.indices.contains(index - 1) ? others[index - 1] : nil
            }
            rows.append(
                ProductCameraFusionQualityContribution(
                    captureID: frame?.captureID ?? UUID(),
                    role: frame?.role.rawValue ?? (index == 0 ? "bestSingle" : "plane\(index)"),
                    planeIndex: index,
                    subjectPercent: percent,
                    meaningful: percent + 1e-12 >= threshold
                )
            )
        }
        return rows
    }

    private static func registrationMetrics(
        transforms: [UUID: ProductCameraFusionTransform],
        bestSingleCaptureID: UUID?
    ) -> [ProductCameraFusionQualityRegistration] {
        transforms.keys.sorted { $0.uuidString < $1.uuidString }.compactMap { id in
            guard let transform = transforms[id] else { return nil }
            return ProductCameraFusionQualityRegistration(
                captureID: id,
                translationProxyX: transform.translationProxyX,
                translationProxyY: transform.translationProxyY,
                residualBefore: transform.residualBefore,
                residualAfter: transform.residualAfter,
                confidence: transform.confidence,
                accepted: transform.accepted,
                rejectionReason: transform.rejectionReason
            )
        }
    }

    private static func hasRegistrationRisk(
        registration: [ProductCameraFusionQualityRegistration],
        bestSingleCaptureID: UUID?,
        policy: ProductCameraFusionPolicy
    ) -> Bool {
        registration.contains { row in
            if row.captureID == bestSingleCaptureID { return false }
            guard row.accepted else { return false }
            let displacement = (row.translationProxyX * row.translationProxyX
                + row.translationProxyY * row.translationProxyY).squareRoot()
            if !policy.acceptsRegistrationConfidence(row.confidence) { return true }
            if row.residualAfter > row.residualBefore + 1e-6, displacement > 0.5 { return true }
            return false
        }
    }

    // MARK: - Crops / visualization

    private static func selectCrops(
        tiles: [Tile],
        map: ProductCameraFocusMap,
        width: Int,
        height: Int,
        workingWidth: Int,
        workingHeight: Int
    ) -> [ProductCameraFusionQualityCrop] {
        var picks: [(Tile?, CGRect, String)] = []
        if let alternate = strongestAlternateRegion(map: map, width: width, height: height) {
            picks.append((nil, alternate, "alternatePlaneContribution"))
        }
        if let gain = tiles.filter(\.improved).max(by: { $0.fractional < $1.fractional }) {
            picks.append((gain, tileRect(gain), "strongestImprovement"))
        }
        if let drop = tiles.filter(\.worsened).min(by: { $0.fractional < $1.fractional }) {
            picks.append((drop, tileRect(drop), "strongestRegression"))
        }
        if let boundary = mixedPlaneBoundary(map: map, width: width, height: height) {
            picks.append((nil, boundary, "focusPlaneBoundary"))
        }
        if picks.isEmpty, let first = tiles.first {
            picks.append((first, tileRect(first), "subjectDetail"))
        }

        var used = [CGRect]()
        var crops: [ProductCameraFusionQualityCrop] = []
        for (_, rect, reason) in picks {
            guard crops.count < 4 else { break }
            let proxy = padded(rect, width: width, height: height)
            if used.contains(where: { overlap($0, proxy) > 0.55 }) { continue }
            used.append(proxy)
            let working = workingRect(
                fromProxy: proxy,
                proxyWidth: width,
                proxyHeight: height,
                workingWidth: workingWidth,
                workingHeight: workingHeight
            )
            let clamped = clampedRect(working, width: workingWidth, height: workingHeight)
            crops.append(
                ProductCameraFusionQualityCrop(
                    index: crops.count + 1,
                    reason: reason,
                    x: Int(clamped.minX.rounded()),
                    y: Int(clamped.minY.rounded()),
                    width: max(1, Int(clamped.width.rounded())),
                    height: max(1, Int(clamped.height.rounded())),
                    space: ProductCameraFusionWorkingSpace.name,
                    workingWidth: workingWidth,
                    workingHeight: workingHeight,
                    bestSource: ProductCameraFusionStore.zipPrefix(
                        path: "\(ProductCameraFusionStore.qualityFolderName)/\(ProductCameraFusionStore.bestWorkingFileName)"
                    ),
                    fusedSource: nil,
                    bestSourceWidth: workingWidth,
                    bestSourceHeight: workingHeight,
                    fusedSourceWidth: workingWidth,
                    fusedSourceHeight: workingHeight,
                    bestOrientationNormalization: "bakedCanonicalUp",
                    fusedOrientationNormalization: "bakedCanonicalUp",
                    transform: "proxyToWorkingUniformScale"
                )
            )
        }
        return crops
    }

    static func qualityMapImage(
        map: ProductCameraFocusMap,
        tiles: [(x0: Int, y0: Int, x1: Int, y1: Int, improved: Bool, worsened: Bool, alternate: Bool)],
        imageWidth: Int,
        imageHeight: Int,
        width: Int,
        height: Int
    ) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let grid = max(map.grid, 1)
        for y in 0..<height {
            let sy = min(imageHeight - 1, y * max(imageHeight, 1) / max(height, 1))
            let row = min(grid - 1, sy * grid / max(imageHeight, 1))
            for x in 0..<width {
                let sx = min(imageWidth - 1, x * max(imageWidth, 1) / max(width, 1))
                let col = min(grid - 1, sx * grid / max(imageWidth, 1))
                let cell = row * grid + col
                let inSubject = map.productMask.indices.contains(cell) && map.productMask[cell]
                let plane = map.planeIndex.indices.contains(cell) ? map.planeIndex[cell] : 0
                var r: UInt8 = 32
                var g: UInt8 = 32
                var b: UInt8 = 36
                if inSubject {
                    r = 70
                    g = 70
                    b = 80
                    if plane != 0 {
                        b = 170
                    }
                    if tiles.contains(where: { $0.improved && sx >= $0.x0 && sx < $0.x1 && sy >= $0.y0 && sy < $0.y1 }) {
                        r = 40
                        g = 200
                        b = 90
                    } else if tiles.contains(where: { $0.worsened && sx >= $0.x0 && sx < $0.x1 && sy >= $0.y0 && sy < $0.y1 }) {
                        r = 210
                        g = 50
                        b = 50
                    }
                }
                let i = y * bytesPerRow + x * 4
                pixels[i] = r
                pixels[i + 1] = g
                pixels[i + 2] = b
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

    static func tileDiagnostics(from report: ProductCameraFusionQualityReport) -> [(x0: Int, y0: Int, x1: Int, y1: Int, improved: Bool, worsened: Bool, alternate: Bool)] {
        report.crops.map {
            (
                x0: $0.x,
                y0: $0.y,
                x1: $0.x + $0.width,
                y1: $0.y + $0.height,
                improved: $0.reason == "strongestImprovement",
                worsened: $0.reason == "strongestRegression",
                alternate: $0.reason.contains("Plane") || $0.reason.contains("plane")
            )
        }
    }

    // MARK: - Local scores

    private static func haloScore(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool]
    ) -> Double {
        let expanded = ProductCameraFusionSubjectMask.dilate(
            subjectMask,
            width: fused.width,
            height: fused.height,
            radius: 3
        )
        var sum = 0.0
        var count = 0
        for i in 0..<min(fused.luminance.count, best.luminance.count, subjectMask.count) {
            guard expanded.indices.contains(i), expanded[i], !subjectMask[i] else { continue }
            sum += abs(fused.luminance[i] - best.luminance[i])
            count += 1
        }
        guard count > 0 else { return 0 }
        return sum / Double(count)
    }

    private static func interiorMeanAbsDelta(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool]
    ) -> Double {
        var sum = 0.0
        var count = 0
        for i in 0..<min(fused.luminance.count, best.luminance.count, subjectMask.count) where subjectMask[i] {
            sum += abs(fused.luminance[i] - best.luminance[i])
            count += 1
        }
        guard count > 0 else { return 0 }
        return sum / Double(count)
    }

    private static func farBackgroundMeanAbsDelta(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool]
    ) -> Double {
        let expanded = ProductCameraFusionSubjectMask.dilate(
            subjectMask,
            width: fused.width,
            height: fused.height,
            radius: 6
        )
        var sum = 0.0
        var count = 0
        for i in 0..<min(fused.luminance.count, best.luminance.count, subjectMask.count) {
            guard !subjectMask[i] else { continue }
            if expanded.indices.contains(i), expanded[i] { continue }
            sum += abs(fused.luminance[i] - best.luminance[i])
            count += 1
        }
        guard count > 0 else { return 0 }
        return sum / Double(count)
    }

    private static func ringingScore(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool]
    ) -> Double {
        var fusedOsc = 0
        var bestOsc = 0
        var edges = 0
        let width = fused.width
        for y in 2..<(fused.height - 2) {
            for x in 2..<(width - 2) {
                let i = y * width + x
                guard subjectMask.indices.contains(i), subjectMask[i] else { continue }
                let fusedGrad = abs(fused.luminance[i + 1] - fused.luminance[i - 1])
                let bestGrad = abs(best.luminance[i + 1] - best.luminance[i - 1])
                guard max(fusedGrad, bestGrad) > 0.12 else { continue }
                edges += 1
                let fusedLap = fused.luminance[i - 1] + fused.luminance[i + 1] - 2 * fused.luminance[i]
                let fusedLap2 = fused.luminance[i] + fused.luminance[i + 2] - 2 * fused.luminance[i + 1]
                let bestLap = best.luminance[i - 1] + best.luminance[i + 1] - 2 * best.luminance[i]
                let bestLap2 = best.luminance[i] + best.luminance[i + 2] - 2 * best.luminance[i + 1]
                if fusedLap * fusedLap2 < 0 { fusedOsc += 1 }
                if bestLap * bestLap2 < 0 { bestOsc += 1 }
            }
        }
        guard edges > 0 else { return 0 }
        return max(0, Double(fusedOsc - bestOsc) / Double(edges))
    }

    private static func boundaryJumpRatio(
        fused: CaptureSharpnessKernel.Raster,
        subjectMask: [Bool]
    ) -> Double {
        let width = fused.width
        var boundary = 0.0
        var boundaryN = 0
        var interior = 0.0
        var interiorN = 0
        for y in 1..<(fused.height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width + x
                guard subjectMask.indices.contains(i) else { continue }
                let jump = abs(fused.luminance[i] - fused.luminance[i - 1])
                let neighborSubject = subjectMask.indices.contains(i - 1) && subjectMask[i - 1]
                if subjectMask[i] != neighborSubject {
                    boundary += jump
                    boundaryN += 1
                } else if subjectMask[i] {
                    interior += jump
                    interiorN += 1
                }
            }
        }
        let boundaryMean = boundaryN > 0 ? boundary / Double(boundaryN) : 0
        let interiorMean = interiorN > 0 ? interior / Double(interiorN) : 0.0001
        return boundaryMean / max(interiorMean, 0.0001)
    }

    private static func textureCorruption(tiles: [Tile], policy: ProductCameraFusionPolicy) -> Double {
        let subjectTiles = tiles.filter { $0.subjectPixels >= 32 }
        guard !subjectTiles.isEmpty else { return 0 }
        let corrupted = subjectTiles.filter {
            $0.worsened && $0.meanAbsDelta > policy.maxMeanAbsExposureDelta
        }.count
        return Double(corrupted) / Double(subjectTiles.count)
    }

    // MARK: - Geometry helpers

    private static func tileGrid(width: Int, height: Int) -> Int {
        min(16, max(4, min(width, height) / 8))
    }

    private static func rectangularProductMask(map: ProductCameraFocusMap, width: Int, height: Int) -> [Bool] {
        var cells = [Bool](repeating: false, count: width * height)
        let grid = max(map.grid, 1)
        for y in 0..<height {
            let row = min(grid - 1, y * grid / max(height, 1))
            for x in 0..<width {
                let col = min(grid - 1, x * grid / max(width, 1))
                let cell = row * grid + col
                cells[y * width + x] = map.productMask.indices.contains(cell) && map.productMask[cell]
            }
        }
        return cells
    }

    private static func focusCell(x: Int, y: Int, width: Int, height: Int, grid: Int) -> Int {
        let g = max(grid, 1)
        let row = min(g - 1, y * g / max(height, 1))
        let col = min(g - 1, x * g / max(width, 1))
        return row * g + col
    }

    private static func tileRect(_ tile: Tile) -> CGRect {
        CGRect(x: tile.x0, y: tile.y0, width: max(1, tile.x1 - tile.x0), height: max(1, tile.y1 - tile.y0))
    }

    private static func strongestAlternateRegion(map: ProductCameraFocusMap, width: Int, height: Int) -> CGRect? {
        var counts: [Int: Int] = [:]
        for cell in 0..<min(map.planeIndex.count, map.productMask.count) where map.productMask[cell] {
            let plane = map.planeIndex[cell]
            guard plane != 0 else { continue }
            counts[plane, default: 0] += 1
        }
        guard let plane = counts.max(by: { $0.value < $1.value })?.key,
              let bounds = ProductCameraFocusMapBuilder.contributionBounds(
                plane: plane,
                map: map,
                width: width,
                height: height
              )
        else { return nil }
        return CGRect(x: bounds.x0, y: bounds.y0, width: max(1, bounds.x1 - bounds.x0), height: max(1, bounds.y1 - bounds.y0))
    }

    private static func mixedPlaneBoundary(map: ProductCameraFocusMap, width: Int, height: Int) -> CGRect? {
        let grid = max(map.grid, 1)
        for cell in 0..<min(map.planeIndex.count, map.productMask.count) where map.productMask[cell] {
            let plane = map.planeIndex[cell]
            let row = cell / grid
            let col = cell % grid
            let neighbors = [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)]
            for (nr, nc) in neighbors {
                guard nr >= 0, nr < grid, nc >= 0, nc < grid else { continue }
                let next = nr * grid + nc
                guard map.productMask.indices.contains(next), map.productMask[next] else { continue }
                if map.planeIndex.indices.contains(next), map.planeIndex[next] != plane {
                    let x0 = Int(Double(min(col, nc)) / Double(grid) * Double(width))
                    let y0 = Int(Double(min(row, nr)) / Double(grid) * Double(height))
                    let x1 = Int(Double(max(col, nc) + 1) / Double(grid) * Double(width))
                    let y1 = Int(Double(max(row, nr) + 1) / Double(grid) * Double(height))
                    return CGRect(x: x0, y: y0, width: max(8, x1 - x0), height: max(8, y1 - y0))
                }
            }
        }
        return nil
    }

    private static func padded(_ rect: CGRect, width: Int, height: Int) -> CGRect {
        let padX = max(4, rect.width * 0.08)
        let padY = max(4, rect.height * 0.08)
        return clampedRect(
            rect.insetBy(dx: -padX, dy: -padY),
            width: width,
            height: height
        )
    }

    private static func clampedRect(_ rect: CGRect, width: Int, height: Int) -> CGRect {
        let x = min(max(0, rect.minX), Double(max(width - 1, 0)))
        let y = min(max(0, rect.minY), Double(max(height - 1, 0)))
        let w = min(Double(width) - x, max(1, rect.width))
        let h = min(Double(height) - y, max(1, rect.height))
        return CGRect(x: x, y: y, width: w, height: h)
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> Double {
        let inter = a.intersection(b)
        guard !inter.isNull, inter.width > 0, inter.height > 0 else { return 0 }
        let denom = min(a.width * a.height, b.width * b.height)
        guard denom > 0 else { return 0 }
        return (inter.width * inter.height) / denom
    }

    private static func coverage(_ count: Int, _ total: Int) -> Double {
        guard total > 0 else { return 0 }
        return Double(count) / Double(total) * 100
    }
}
#endif
