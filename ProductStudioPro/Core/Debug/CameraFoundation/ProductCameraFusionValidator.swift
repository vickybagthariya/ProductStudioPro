#if DEBUG
import CoreGraphics
import Foundation

enum ProductCameraFusionValidator {
    /// One fusion-validation lifetime. Proxy-scale luma/mask/delta only.
    struct Context: Equatable {
        var fused: CaptureSharpnessKernel.Raster
        var best: CaptureSharpnessKernel.Raster
        var subjectMask: [Bool]
        var dilatedSubject: [Bool]
        var absDelta: [Double]
        var grid: Int
        var productMask: [Bool]
        var subjectMaskSourceWidth: Int
        var subjectMaskSourceHeight: Int
        var usesSubjectRaster: Bool
        var subjectPixelCount: Int

        var width: Int { fused.width }
        var height: Int { fused.height }
        var pixelCount: Int { fused.luminance.count }
    }

    nonisolated(unsafe) static var testingLumaExtractCount = 0
    nonisolated(unsafe) static var testingSubjectMaskMaterializations = 0
    nonisolated(unsafe) static var testingGhostRows = 0
    nonisolated(unsafe) static var testingCollapseTiles = 0
    nonisolated(unsafe) static var testingLastContext: Context?

    static func resetTestingCounters() {
        testingLumaExtractCount = 0
        testingSubjectMaskMaterializations = 0
        testingGhostRows = 0
        testingCollapseTiles = 0
        testingLastContext = nil
    }

    /// Raw-sharpness comparison. Clamped 0...1 scores must not be used for pass/fail.
    static func rawSharpnessDelta(bestRaw: Double, fusedRaw: Double) -> (ratio: Double, percent: Double, fractional: Double)? {
        guard bestRaw.isFinite, fusedRaw.isFinite, bestRaw > 0, fusedRaw >= 0 else { return nil }
        let ratio = fusedRaw / bestRaw
        let fractional = (fusedRaw - bestRaw) / bestRaw
        return (ratio, fractional * 100, fractional)
    }

    private static func cancelledValidation(reason: String) -> ProductCameraFusionValidation {
        let unavailable = ProductCameraFusionSharpness.unavailable(reason)
        return ProductCameraFusionValidation(
            decodes: false,
            dimensionsMatch: false,
            orientationUp: true,
            sharpnessAnalysisAvailable: false,
            bestSingleSharpness: unavailable,
            fusedSharpness: unavailable,
            productCoverageGain: nil,
            globalQualityDrop: nil,
            sharpnessRatio: nil,
            sharpnessChangePercent: nil,
            artifacts: failedArtifacts(reason: reason),
            artifactChecksPassed: false,
            passed: false,
            reason: reason
        )
    }

    static func validate(
        fused: CGImage,
        bestSingle: CGImage,
        map: ProductCameraFocusMap,
        expectedWidth: Int,
        expectedHeight: Int,
        policy: ProductCameraFusionPolicy = .current,
        forceSharpnessFailure: Bool = false,
        shouldContinue: () -> Bool = { true }
    ) -> ProductCameraFusionValidation {
        let dimensionsMatch = fused.width == expectedWidth && fused.height == expectedHeight
            && bestSingle.width == expectedWidth && bestSingle.height == expectedHeight
        guard shouldContinue() else {
            return cancelledValidation(reason: "cancelled")
        }
        guard let context = prepareContext(
            fused: fused,
            bestSingle: bestSingle,
            map: map,
            policy: policy,
            shouldContinue: shouldContinue
        ) else {
            if !shouldContinue() {
                return cancelledValidation(reason: "cancelled")
            }
            let unavailable = ProductCameraFusionSharpness.unavailable("fusedDecodeFailed")
            return ProductCameraFusionValidation(
                decodes: false,
                dimensionsMatch: dimensionsMatch,
                orientationUp: true,
                sharpnessAnalysisAvailable: false,
                bestSingleSharpness: unavailable,
                fusedSharpness: unavailable,
                productCoverageGain: nil,
                globalQualityDrop: nil,
                sharpnessRatio: nil,
                sharpnessChangePercent: nil,
                artifacts: failedArtifacts(reason: "fusedDecodeFailed"),
                artifactChecksPassed: false,
                passed: false,
                reason: "fusedDecodeFailed"
            )
        }
        testingLastContext = context

        ProductCameraFoundationTelemetry.logFusion("VALIDATION_SHARPNESS_BEGIN", "proxy=\(context.width)x\(context.height)")
        let bestSharp: ProductCameraFusionSharpness
        if forceSharpnessFailure {
            bestSharp = .unavailable("sharpnessUnavailable")
        } else if let measured = stage(
            "bestSubjectSharpness",
            extra: "proxy=\(context.width)x\(context.height)",
            shouldContinue: shouldContinue,
            { measureSharpness(raster: context.best, map: map, pixelMask: context.usesSubjectRaster ? context.subjectMask : nil) }
        ) {
            bestSharp = measured
        } else {
            return cancelledValidation(reason: "cancelled")
        }
        let fusedSharp: ProductCameraFusionSharpness
        if forceSharpnessFailure {
            fusedSharp = .unavailable("sharpnessUnavailable")
        } else if let measured = stage(
            "fusedSubjectSharpness",
            extra: "proxy=\(context.width)x\(context.height)",
            shouldContinue: shouldContinue,
            { measureSharpness(raster: context.fused, map: map, pixelMask: context.usesSubjectRaster ? context.subjectMask : nil) }
        ) {
            fusedSharp = measured
        } else {
            return cancelledValidation(reason: "cancelled")
        }

        let sharpnessAvailable = bestSharp.analysisAvailable && fusedSharp.analysisAvailable
        var failed: [String] = []
        var reason = "ok"
        var gainPercent: Double?
        var drop: Double?
        var ratio: Double?
        if sharpnessAvailable,
           let bestRaw = bestSharp.sharpnessRaw,
           let fusedRaw = fusedSharp.sharpnessRaw,
           let delta = rawSharpnessDelta(bestRaw: bestRaw, fusedRaw: fusedRaw) {
            ratio = delta.ratio
            gainPercent = delta.percent
            drop = max(0, -delta.fractional)
            if delta.fractional < -policy.maxGlobalQualityDrop {
                failed.append("localSharpnessCollapse")
                reason = "localSharpnessCollapse"
            }
        } else if !sharpnessAvailable {
            failed.append("sharpnessUnavailable")
            reason = bestSharp.unavailableReason ?? fusedSharp.unavailableReason ?? "sharpnessUnavailable"
        }
        let collapsed: Bool
        if let value = stage("tileCollapse", extra: "tiles=9", shouldContinue: shouldContinue, {
            localSubjectCollapse(context: context, policy: policy, shouldContinue: shouldContinue)
        }) {
            collapsed = value
        } else {
            return cancelledValidation(reason: "cancelled")
        }
        if collapsed {
            if !failed.contains("localSharpnessCollapse") {
                failed.append("localSharpnessCollapse")
            }
            reason = "localSharpnessCollapse"
        }
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_SHARPNESS_END",
            "outcome=\(shouldContinue() ? (sharpnessAvailable ? "success" : "failure") : "cancellation")"
        )

        ProductCameraFoundationTelemetry.logFusion("VALIDATION_ARTIFACTS_BEGIN", "proxy=\(context.width)x\(context.height)")
        guard let artifacts = artifactChecks(
            context: context,
            policy: policy,
            shouldContinue: shouldContinue
        ) else {
            return cancelledValidation(reason: "cancelled")
        }
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_ARTIFACTS_END",
            "outcome=\(shouldContinue() ? (artifacts.failedChecks.isEmpty ? "success" : "failure") : "cancellation")"
        )
        guard shouldContinue() else {
            return cancelledValidation(reason: "cancelled")
        }
        failed.append(contentsOf: artifacts.failedChecks.filter { !failed.contains($0) })
        if reason == "ok", let first = artifacts.failedChecks.first {
            reason = first
        }

        let artifactOK = failed.isEmpty
        var passed = dimensionsMatch && artifactOK && sharpnessAvailable
        if passed {
            if let gainPercent {
                let fractional = gainPercent / 100
                if fractional + 1e-12 < policy.minProductCoverageGain {
                    passed = false
                    reason = "noMeaningfulGain"
                } else {
                    reason = "ok"
                }
            } else {
                passed = false
                reason = "sharpnessUnavailable"
            }
        }

        return ProductCameraFusionValidation(
            decodes: true,
            dimensionsMatch: dimensionsMatch,
            orientationUp: true,
            sharpnessAnalysisAvailable: sharpnessAvailable,
            bestSingleSharpness: bestSharp,
            fusedSharpness: fusedSharp,
            productCoverageGain: gainPercent,
            globalQualityDrop: drop,
            sharpnessRatio: ratio,
            sharpnessChangePercent: gainPercent,
            artifacts: ProductCameraFusionArtifactChecks(
                gridSeamRatio: artifacts.gridSeamRatio,
                backgroundReplacementPercent: artifacts.backgroundReplacementPercent,
                ghostEdgeScore: artifacts.ghostEdgeScore,
                blackGapPercent: artifacts.blackGapPercent,
                meanAbsLumaDelta: artifacts.meanAbsLumaDelta,
                passed: artifactOK,
                failedChecks: failed
            ),
            artifactChecksPassed: artifactOK,
            passed: passed,
            reason: reason,
            subjectCoveragePercent: bestSharp.productCoveragePercent,
            contributedSubjectPercent: ProductCameraFocusMapBuilder.contributedSubjectPercent(map: map),
            changedBackgroundPercent: artifacts.backgroundReplacementPercent,
            subjectMaskSource: map.subjectSource.isEmpty ? nil : map.subjectSource,
            subjectMaskReliable: map.hasSubjectRaster ? map.subjectReliable : nil
        )
    }

    static func measureSharpness(
        raster: CaptureSharpnessKernel.Raster,
        map: ProductCameraFocusMap
    ) -> ProductCameraFusionSharpness {
        measureSharpness(
            raster: raster,
            map: map,
            pixelMask: materializeSubjectMask(map: map, width: raster.width, height: raster.height)
        )
    }

    static func measureSharpness(
        raster: CaptureSharpnessKernel.Raster,
        map: ProductCameraFocusMap,
        pixelMask: [Bool]?
    ) -> ProductCameraFusionSharpness {
        let region = productPixelRect(map: map, width: raster.width, height: raster.height)
        guard let region else {
            return .unavailable("emptyProductROI")
        }
        let pixelCount: Int
        if let pixelMask {
            pixelCount = pixelMask.filter { $0 }.count
        } else {
            pixelCount = productPixelCount(map: map, width: raster.width, height: raster.height)
        }
        guard pixelCount > 8 else {
            return .unavailable("emptyProductROI")
        }
        let coverage: Double
        if map.hasSubjectRaster {
            coverage = map.subjectCoveragePercent
        } else {
            coverage = Double(pixelCount) / Double(max(raster.width * raster.height, 1)) * 100
        }
        guard let stats = CaptureSharpnessKernel.laplacianStats(
            raster: raster,
            region: region,
            mask: pixelMask,
            requireNeighborsInMask: pixelMask != nil
        ) else {
            return ProductCameraFusionSharpness(
                productPixelCount: pixelCount,
                productCoveragePercent: coverage,
                sharpnessRaw: nil,
                sharpnessNormalized: nil,
                analysisAvailable: false,
                unavailableReason: "laplacianFailed"
            )
        }
        guard stats.sampleCount > 0, stats.variance.isFinite else {
            return ProductCameraFusionSharpness(
                productPixelCount: pixelCount,
                productCoveragePercent: coverage,
                sharpnessRaw: nil,
                sharpnessNormalized: nil,
                analysisAvailable: false,
                unavailableReason: "nonFiniteSharpness"
            )
        }
        let normalized = CaptureSharpnessKernel.sanitize(
            stats.variance / CaptureSharpnessKernel.laplacianVarianceScale
        )
        return ProductCameraFusionSharpness(
            productPixelCount: pixelCount,
            productCoveragePercent: coverage,
            sharpnessRaw: stats.variance,
            sharpnessNormalized: normalized,
            analysisAvailable: true,
            unavailableReason: nil
        )
    }

    static func raster(from image: CGImage) -> CaptureSharpnessKernel.Raster? {
        testingLumaExtractCount += 1
        guard let luma = ProductCameraFusionLuma.extract(image) else { return nil }
        return CaptureSharpnessKernel.Raster(
            originalPixelWidth: image.width,
            originalPixelHeight: image.height,
            width: luma.width,
            height: luma.height,
            luminance: luma.values
        )
    }

    static func materializeSubjectMask(map: ProductCameraFocusMap, width: Int, height: Int) -> [Bool]? {
        map.subjectPixelMask(width: width, height: height)
    }

    static func productPixelRect(map: ProductCameraFocusMap, width: Int, height: Int) -> CGRect? {
        let grid = max(map.grid, 1)
        var minX = width, minY = height, maxX = -1, maxY = -1
        for cell in 0..<min(map.productMask.count, grid * grid) where map.productMask[cell] {
            let row = cell / grid
            let col = cell % grid
            let x0 = Int(Double(col) / Double(grid) * Double(width))
            let y0 = Int(Double(row) / Double(grid) * Double(height))
            let x1 = Int(Double(col + 1) / Double(grid) * Double(width))
            let y1 = Int(Double(row + 1) / Double(grid) * Double(height))
            minX = min(minX, x0)
            minY = min(minY, y0)
            maxX = max(maxX, x1)
            maxY = max(maxY, y1)
        }
        guard maxX > minX, maxY > minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func makeRectangularTileArtifact(width: Int, height: Int, grid: Int) -> (best: CGImage, fused: CGImage)? {
        let bytesPerRow = width * 4
        var best = [UInt8](repeating: 128, count: height * bytesPerRow)
        var fused = best
        let g = max(grid, 1)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                best[i + 3] = 255
                fused[i + 3] = 255
                let row = min(g - 1, y * g / max(height, 1))
                let col = min(g - 1, x * g / max(width, 1))
                let tone: UInt8 = (row + col) % 2 == 0 ? 70 : 210
                fused[i] = tone
                fused[i + 1] = tone
                fused[i + 2] = tone
            }
        }
        guard let bestImage = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: best, width: width, height: height, bytesPerRow: bytesPerRow
        ), let fusedImage = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: fused, width: width, height: height, bytesPerRow: bytesPerRow
        ) else { return nil }
        return (bestImage, fusedImage)
    }

    static func makeGhostedEdgeArtifact(width: Int, height: Int, shiftX: Int) -> (best: CGImage, fused: CGImage)? {
        let bytesPerRow = width * 4
        var best = [UInt8](repeating: 40, count: height * bytesPerRow)
        var fused = best
        let x0 = width / 3
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                best[i + 3] = 255
                fused[i + 3] = 255
                if abs(x - x0) <= 1 {
                    best[i] = 255
                    best[i + 1] = 255
                    best[i + 2] = 255
                    fused[i] = 255
                    fused[i + 1] = 255
                    fused[i + 2] = 255
                }
                if abs(x - (x0 + shiftX)) <= 1 {
                    fused[i] = 255
                    fused[i + 1] = 255
                    fused[i + 2] = 255
                }
            }
        }
        guard let bestImage = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: best, width: width, height: height, bytesPerRow: bytesPerRow
        ), let fusedImage = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: fused, width: width, height: height, bytesPerRow: bytesPerRow
        ) else { return nil }
        return (bestImage, fusedImage)
    }

    static func makeGhostedComposite(best: CGImage, shiftX: Int, shiftY: Int) -> CGImage? {
        let width = best.width
        let height = best.height
        guard let src = copyPixels(best) else { return nil }
        var out = src
        for y in 0..<height {
            for x in 0..<width {
                let sx = x - shiftX
                let sy = y - shiftY
                guard sx >= 0, sy >= 0, sx < width, sy < height else { continue }
                let di = y * width * 4 + x * 4
                let si = sy * width * 4 + sx * 4
                for c in 0..<3 {
                    let mixed = (Int(src[di + c]) + Int(src[si + c])) / 2
                    out[di + c] = UInt8(mixed)
                }
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: out,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private static func productPixelCount(map: ProductCameraFocusMap, width: Int, height: Int) -> Int {
        let grid = max(map.grid, 1)
        var count = 0
        for y in 0..<height {
            let row = min(grid - 1, y * grid / max(height, 1))
            for x in 0..<width {
                let col = min(grid - 1, x * grid / max(width, 1))
                let cell = row * grid + col
                if map.productMask.indices.contains(cell), map.productMask[cell] {
                    count += 1
                }
            }
        }
        return count
    }

    private static func artifactChecks(
        context: Context,
        policy: ProductCameraFusionPolicy,
        shouldContinue: () -> Bool
    ) -> ProductCameraFusionArtifactChecks? {
        guard let black = stage("blackGaps", extra: "proxy=\(context.width)x\(context.height)", shouldContinue: shouldContinue, {
            blackGapPercent(
                raster: context.fused,
                reference: context.best,
                mask: context.productMask,
                grid: context.grid,
                pixelMask: context.usesSubjectRaster ? context.subjectMask : nil
            )
        }) else { return nil }
        guard shouldContinue() else { return nil }
        guard let exposure = stage("exposureDelta", extra: "pixels=\(context.pixelCount)", shouldContinue: shouldContinue, {
            meanAbsLumaDelta(context.absDelta)
        }) else { return nil }
        guard shouldContinue() else { return nil }
        guard let seams = stage("gridSeams", extra: "grid=\(context.grid)", shouldContinue: shouldContinue, {
            gridSeamRatio(fused: context.fused, grid: context.grid, shouldContinue: shouldContinue)
        }) else { return nil }
        guard shouldContinue() else { return nil }
        guard let background = stage("backgroundReplacement", extra: "proxy=\(context.width)x\(context.height)", shouldContinue: shouldContinue, {
            backgroundReplacementPercent(context: context, shouldContinue: shouldContinue)
        }) else { return nil }
        guard shouldContinue() else { return nil }
        guard let ghost = stage("ghostedEdges", extra: "proxy=\(context.width)x\(context.height)", shouldContinue: shouldContinue, {
            ghostEdgeScore(context: context, shouldContinue: shouldContinue)
        }) else { return nil }
        guard shouldContinue() else { return nil }
        var failed: [String] = []
        if black > policy.maxBlackGapProductPercent { failed.append("blackGaps") }
        if exposure > policy.maxMeanAbsExposureDelta { failed.append("exposureShift") }
        if seams > policy.maxGridSeamRatio { failed.append("tileSeams") }
        if background > policy.maxBackgroundReplacementPercent { failed.append("backgroundReplacement") }
        if ghost > policy.maxGhostEdgeScore { failed.append("ghostedEdges") }
        return ProductCameraFusionArtifactChecks(
            gridSeamRatio: seams,
            backgroundReplacementPercent: background,
            ghostEdgeScore: ghost,
            blackGapPercent: black,
            meanAbsLumaDelta: exposure,
            passed: failed.isEmpty,
            failedChecks: failed
        )
    }

    static func blackGapPercent(
        raster: CaptureSharpnessKernel.Raster,
        reference: CaptureSharpnessKernel.Raster? = nil,
        mask: [Bool],
        grid: Int,
        pixelMask: [Bool]? = nil
    ) -> Double {
        var dark = 0
        var total = 0
        if let pixelMask, pixelMask.count == raster.luminance.count {
            for i in 0..<pixelMask.count where pixelMask[i] {
                total += 1
                let fusedLuma = raster.luminance[i]
                let referenceLuma = reference?.luminance.indices.contains(i) == true
                    ? reference?.luminance[i] ?? 1
                    : 1
                if fusedLuma < 0.02, referenceLuma > 0.08 {
                    dark += 1
                }
            }
            guard total > 0 else { return 0 }
            return Double(dark) / Double(total)
        }
        let cellW = Double(raster.width) / Double(max(grid, 1))
        let cellH = Double(raster.height) / Double(max(grid, 1))
        for cell in 0..<min(mask.count, grid * grid) where mask[cell] {
            let row = cell / grid
            let col = cell % grid
            let x0 = Int(Double(col) * cellW)
            let y0 = Int(Double(row) * cellH)
            let x1 = Int(Double(col + 1) * cellW)
            let y1 = Int(Double(row + 1) * cellH)
            for y in y0..<min(raster.height, y1) {
                for x in x0..<min(raster.width, x1) {
                    total += 1
                    let fusedLuma = raster.luminance[y * raster.width + x]
                    let referenceLuma: Double
                    if let reference, y < reference.height, x < reference.width {
                        referenceLuma = reference.luminance[y * reference.width + x]
                    } else {
                        referenceLuma = 1
                    }
                    if fusedLuma < 0.02, referenceLuma > 0.08 {
                        dark += 1
                    }
                }
            }
        }
        guard total > 0 else { return 0 }
        return Double(dark) / Double(total)
    }

    private static func gridSeamRatio(
        fused: CaptureSharpnessKernel.Raster,
        grid: Int,
        shouldContinue: () -> Bool
    ) -> Double {
        let width = fused.width
        let height = fused.height
        let g = max(grid, 1)
        var seam = 0.0
        var seamN = 0
        var interior = 0.0
        var interiorN = 0
        for col in 1..<g {
            guard shouldContinue() else { return 0 }
            let x = Int(Double(col) / Double(g) * Double(width))
            guard x > 0, x < width else { continue }
            for y in 1..<(height - 1) {
                let jump = abs(fused.luminance[y * width + x] - fused.luminance[y * width + x - 1])
                seam += jump
                seamN += 1
                let ix = max(1, x - max(2, width / (g * 2)))
                interior += abs(fused.luminance[y * width + ix] - fused.luminance[y * width + ix - 1])
                interiorN += 1
            }
        }
        for row in 1..<g {
            guard shouldContinue() else { return 0 }
            let y = Int(Double(row) / Double(g) * Double(height))
            guard y > 0, y < height else { continue }
            for x in 1..<(width - 1) {
                let jump = abs(fused.luminance[y * width + x] - fused.luminance[(y - 1) * width + x])
                seam += jump
                seamN += 1
                let iy = max(1, y - max(2, height / (g * 2)))
                interior += abs(fused.luminance[iy * width + x] - fused.luminance[(iy - 1) * width + x])
                interiorN += 1
            }
        }
        let seamMean = seamN > 0 ? seam / Double(seamN) : 0
        let interiorMean = interiorN > 0 ? interior / Double(interiorN) : 0.0001
        return seamMean / max(interiorMean, 0.0001)
    }

    private static func backgroundReplacementPercent(
        context: Context,
        shouldContinue: () -> Bool
    ) -> Double {
        let threshold = context.usesSubjectRaster ? 0.04 : 0.08
        let count = min(context.absDelta.count, context.dilatedSubject.count)
        var changed = 0
        var total = 0
        for i in 0..<count {
            if i & 4095 == 0, !shouldContinue() { return 0 }
            guard !context.dilatedSubject[i] else { continue }
            total += 1
            if context.absDelta[i] > threshold {
                changed += 1
            }
        }
        guard total > 0 else { return 0 }
        return Double(changed) / Double(total)
    }

    private static func ghostEdgeScore(
        context: Context,
        shouldContinue: () -> Bool
    ) -> Double {
        let fused = context.fused
        let best = context.best
        let mask = context.subjectMask
        var ghosts = 0
        var edges = 0
        testingGhostRows = 0
        let started = ProcessInfo.processInfo.systemUptime
        for y in 2..<(fused.height - 2) {
            testingGhostRows += 1
            if !shouldContinue() { return 0 }
            let rowBase = y * fused.width
            for x in 2..<(fused.width - 8) {
                let idx = rowBase + x
                guard mask.indices.contains(idx), mask[idx] else { continue }
                let fg = abs(fused.luminance[idx + 1] - fused.luminance[idx - 1])
                let bg = abs(best.luminance[idx + 1] - best.luminance[idx - 1])
                guard max(fg, bg) > 0.12 else { continue }
                edges += 1
                var fusedSecond = false
                var bestSecond = false
                for d in 2...6 {
                    let g2 = abs(fused.luminance[idx + d + 1] - fused.luminance[idx + d - 1])
                    let b2 = abs(best.luminance[idx + d + 1] - best.luminance[idx + d - 1])
                    if g2 > 0.12 { fusedSecond = true }
                    if b2 > 0.12 { bestSecond = true }
                }
                if fusedSecond, !bestSecond {
                    ghosts += 1
                }
            }
        }
        let durationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_LOOP_SUMMARY",
            "name=ghostedEdges rows=\(testingGhostRows) pixels=\(context.pixelCount) edges=\(edges) durationMs=\(durationMs)"
        )
        guard edges > 0 else { return 0 }
        return Double(ghosts) / Double(edges)
    }

    private static func meanAbsLumaDelta(_ absDelta: [Double]) -> Double {
        guard !absDelta.isEmpty else { return 0 }
        var sum = 0.0
        for value in absDelta {
            sum += value
        }
        return sum / Double(absDelta.count)
    }

    private static func localSubjectCollapse(
        context: Context,
        policy: ProductCameraFusionPolicy,
        shouldContinue: () -> Bool
    ) -> Bool {
        guard shouldContinue() else { return false }
        let tiles = 3
        testingCollapseTiles = 0
        let started = ProcessInfo.processInfo.systemUptime
        var sampledPixels = 0
        var tileMask = [Bool](repeating: false, count: context.pixelCount)
        for ty in 0..<tiles {
            guard shouldContinue() else { return false }
            for tx in 0..<tiles {
                testingCollapseTiles += 1
                let x0 = tx * context.width / tiles
                let y0 = ty * context.height / tiles
                let x1 = (tx + 1) * context.width / tiles
                let y1 = (ty + 1) * context.height / tiles
                var count = 0
                for y in y0..<y1 {
                    let row = y * context.width
                    for x in x0..<x1 {
                        let i = row + x
                        if context.subjectMask.indices.contains(i), context.subjectMask[i] {
                            tileMask[i] = true
                            count += 1
                        }
                    }
                }
                sampledPixels += count
                guard count >= 32 else {
                    if count > 0 {
                        for y in y0..<y1 {
                            let row = y * context.width
                            for x in x0..<x1 {
                                tileMask[row + x] = false
                            }
                        }
                    }
                    continue
                }
                let region = CGRect(
                    x: x0,
                    y: y0,
                    width: max(1, x1 - x0),
                    height: max(1, y1 - y0)
                )
                guard let bestStats = CaptureSharpnessKernel.laplacianStats(
                    raster: context.best,
                    region: region,
                    mask: tileMask,
                    requireNeighborsInMask: true
                ), let fusedStats = CaptureSharpnessKernel.laplacianStats(
                    raster: context.fused,
                    region: region,
                    mask: tileMask,
                    requireNeighborsInMask: true
                ), bestStats.variance > 0 else {
                    for y in y0..<y1 {
                        let row = y * context.width
                        for x in x0..<x1 {
                            tileMask[row + x] = false
                        }
                    }
                    continue
                }
                let fractional = (fusedStats.variance - bestStats.variance) / bestStats.variance
                for y in y0..<y1 {
                    let row = y * context.width
                    for x in x0..<x1 {
                        tileMask[row + x] = false
                    }
                }
                if fractional < -policy.maxGlobalQualityDrop {
                    return true
                }
            }
        }
        let durationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_LOOP_SUMMARY",
            "name=tileCollapse tiles=\(testingCollapseTiles) pixels=\(sampledPixels) durationMs=\(durationMs)"
        )
        return false
    }

    private static func failedArtifacts(reason: String) -> ProductCameraFusionArtifactChecks {
        ProductCameraFusionArtifactChecks(
            gridSeamRatio: 0,
            backgroundReplacementPercent: 0,
            ghostEdgeScore: 0,
            blackGapPercent: 1,
            meanAbsLumaDelta: 1,
            passed: false,
            failedChecks: [reason]
        )
    }

    private static func prepareContext(
        fused: CGImage,
        bestSingle: CGImage,
        map: ProductCameraFocusMap,
        policy: ProductCameraFusionPolicy,
        shouldContinue: () -> Bool
    ) -> Context? {
        guard shouldContinue() else { return nil }
        let fusedRaster: CaptureSharpnessKernel.Raster
        if let value = stage(
            "fusedLumaProxy",
            extra: "input=\(fused.width)x\(fused.height)",
            shouldContinue: shouldContinue,
            { raster(from: fused) }
        ), let raster = value {
            fusedRaster = raster
        } else {
            return nil
        }
        guard shouldContinue() else { return nil }
        let bestRaster: CaptureSharpnessKernel.Raster
        if let value = stage(
            "bestLumaProxy",
            extra: "input=\(bestSingle.width)x\(bestSingle.height)",
            shouldContinue: shouldContinue,
            { raster(from: bestSingle) }
        ), let raster = value {
            bestRaster = raster
        } else {
            return nil
        }
        guard fusedRaster.width == bestRaster.width,
              fusedRaster.height == bestRaster.height,
              fusedRaster.luminance.count == fusedRaster.width * fusedRaster.height else {
            return nil
        }
        guard shouldContinue() else { return nil }
        let usesSubjectRaster = map.hasSubjectRaster
        let subjectMask: [Bool]
        if let value = stage(
            "subjectMaskProxy",
            extra: "source=\(map.subjectWidth)x\(map.subjectHeight) dest=\(fusedRaster.width)x\(fusedRaster.height)",
            shouldContinue: shouldContinue,
            { materializeSubjectMask(map: map, width: fusedRaster.width, height: fusedRaster.height)
                ?? productGridMask(map: map, width: fusedRaster.width, height: fusedRaster.height) }
        ) {
            subjectMask = value
        } else {
            return nil
        }
        guard shouldContinue() else { return nil }
        let dilated: [Bool]
        if usesSubjectRaster {
            if let value = stage(
                "subjectMaskDilate",
                extra: "radius=2",
                shouldContinue: shouldContinue,
                { ProductCameraFusionSubjectMask.dilate(
                    subjectMask,
                    width: fusedRaster.width,
                    height: fusedRaster.height,
                    radius: 2
                ) }
            ) {
                dilated = value
            } else {
                return nil
            }
        } else {
            dilated = subjectMask
        }
        guard shouldContinue() else { return nil }
        let absDelta: [Double]
        if let value = stage(
            "lumaAbsDelta",
            extra: "pixels=\(fusedRaster.luminance.count)",
            shouldContinue: shouldContinue,
            { differenceBuffer(fused: fusedRaster, best: bestRaster) }
        ) {
            absDelta = value
        } else {
            return nil
        }
        var subjectPixelCount = 0
        for bit in subjectMask where bit {
            subjectPixelCount += 1
        }
        let context = Context(
            fused: fusedRaster,
            best: bestRaster,
            subjectMask: subjectMask,
            dilatedSubject: dilated,
            absDelta: absDelta,
            grid: map.grid,
            productMask: map.productMask,
            subjectMaskSourceWidth: map.subjectWidth,
            subjectMaskSourceHeight: map.subjectHeight,
            usesSubjectRaster: usesSubjectRaster,
            subjectPixelCount: subjectPixelCount
        )
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_CONTEXT",
            "fusedProxy=\(context.width)x\(context.height) bestProxy=\(context.width)x\(context.height) subjectMaskSource=\(map.subjectWidth)x\(map.subjectHeight) subjectMaskProxy=\(context.width)x\(context.height) pixels=\(context.pixelCount) subjectPixels=\(context.subjectPixelCount) collapseTiles=9 policyVersion=\(policy.version) maxLongEdge=\(policy.validationProxyMaxLongEdge) originalFused=\(fusedRaster.originalPixelWidth)x\(fusedRaster.originalPixelHeight)"
        )
        return context
    }

    private static func productGridMask(map: ProductCameraFocusMap, width: Int, height: Int) -> [Bool] {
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

    private static func differenceBuffer(
        fused: CaptureSharpnessKernel.Raster,
        best: CaptureSharpnessKernel.Raster
    ) -> [Double] {
        let count = min(fused.luminance.count, best.luminance.count)
        var out = [Double](repeating: 0, count: count)
        for i in 0..<count {
            out[i] = abs(fused.luminance[i] - best.luminance[i])
        }
        return out
    }

    private static func stage<T>(
        _ name: String,
        extra: String = "",
        shouldContinue: () -> Bool,
        _ body: () -> T
    ) -> T? {
        guard shouldContinue() else { return nil }
        let suffix = extra.isEmpty ? "" : " \(extra)"
        ProductCameraFoundationTelemetry.logFusion("VALIDATION_STAGE_BEGIN", "name=\(name)\(suffix)")
        let started = ProcessInfo.processInfo.systemUptime
        let value = body()
        let durationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        let cancelled = !shouldContinue()
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_STAGE_END",
            "name=\(name) durationMs=\(durationMs) outcome=\(cancelled ? "cancellation" : "success")"
        )
        return cancelled ? nil : value
    }

    private static func copyPixels(_ image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: height * width * 4)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        return pixels
    }
}
#endif
