#if DEBUG
import CoreGraphics
import Foundation

enum ProductCameraFusionSharpnessLossClass: String, Equatable, Sendable, Codable {
    case proxyMetricFalsePositive
    case registrationResampleLoss
    case registrationPrecisionLoss
    case hardReplacementRegression
    case featherDilution
    case boundaryBlendRegression
    case encodeLoss
    case mixed
    case noMeaningfulLoss
}

enum ProductCameraFusionProxyWorkingAgreement: String, Equatable, Sendable, Codable {
    case proxyAndWorkingAgree
    case proxyFalsePositive
    case proxyFalseNegative
    case nearTie
}

struct ProductCameraFusionSharpnessLossStages: Equatable, Sendable, Codable {
    var best: Double
    var source: Double
    var registered: Double
    var hardReplace: Double
    var feathered: Double
    var encoded: Double
}

struct ProductCameraFusionFeatherWeights: Equatable, Sendable, Codable {
    var mean: Double
    var min: Double
    var max: Double
    var percentAbove0_75: Double
    var percent0_50To0_75: Double
    var percent0_25To0_50: Double
    var percentBelow0_25: Double
}

struct ProductCameraFusionBoundarySplit: Equatable, Sendable, Codable {
    var interiorSharpness: Double
    var featherBoundarySharpness: Double
    var subjectBoundarySharpness: Double
    var mapCellBoundarySharpness: Double
    var interiorCount: Int
    var featherBoundaryCount: Int
}

struct ProductCameraFusionProxyWorkingCell: Equatable, Sendable, Codable {
    var cell: Int
    var planeIndex: Int
    var proxyBaseline: Double
    var proxyAlternate: Double
    var proxyMargin: Double
    var workingBaseline: Double
    var workingRegisteredAlternate: Double
    var workingMargin: Double
    var agreement: ProductCameraFusionProxyWorkingAgreement
}

struct ProductCameraFusionSharpnessLossRegion: Equatable, Sendable, Codable {
    var index: Int
    var planeIndex: Int
    var role: String
    var cellCount: Int
    var workingRect: [Double]
    var proxyMargin: Double
    var stages: ProductCameraFusionSharpnessLossStages
    var registrationLossPercent: Double
    var feather: ProductCameraFusionFeatherWeights
    var boundary: ProductCameraFusionBoundarySplit
    var translationWorkingX: Double
    var translationWorkingY: Double
    var residualAfter: Double?
    var confidence: Double?
    var dominantStage: ProductCameraFusionSharpnessLossClass
    var selectionReason: String
}

struct ProductCameraFusionProxyWorkingSummary: Equatable, Sendable, Codable {
    var alternateOwnedCells: Int
    var cellsEvaluated: Int
    var agreePercent: Double
    var falsePositivePercent: Double
    var falseNegativePercent: Double
    var nearTiePercent: Double
    var workingWinPercent: Double
}

struct ProductCameraFusionSharpnessLossQuality: Equatable, Sendable, Codable {
    var sharpnessGainPercent: Double?
    var improvedSubjectPercent: Double
    var worsenedSubjectPercent: Double
    var qualityClass: String
    var decisionReason: String
}

struct ProductCameraFusionSharpnessLossTimings: Equatable, Sendable, Codable {
    var computeMs: Int = 0
    var hardReplaceMs: Int = 0
    var qualityMs: Int = 0
    var artifactMs: Int = 0
    var totalMs: Int = 0
}

struct ProductCameraFusionSharpnessLossReport: Equatable, Sendable, Codable {
    var regions: [ProductCameraFusionSharpnessLossRegion]
    var cells: [ProductCameraFusionProxyWorkingCell]
    var proxyWorking: ProductCameraFusionProxyWorkingSummary
    var hardReplaceQuality: ProductCameraFusionSharpnessLossQuality?
    var featheredQuality: ProductCameraFusionSharpnessLossQuality?
    var encodeRoundtripDelta: Double?
    var dominantLossStage: ProductCameraFusionSharpnessLossClass
    var resultOfRecordUnchanged: Bool
    var cancelled: Bool
    var incomplete: Bool
    var effectivenessDeferred: Bool
    var timings: ProductCameraFusionSharpnessLossTimings
}

/// Gate 3B.8 DEBUG post-selection sharpness-loss tracer. Control policy unchanged.
enum ProductCameraFusionSharpnessLoss {
    static let folderName = "sharpness-loss"
    static let maxRegions = 6
    static let maxAgreementCells = 48
    static let nearTieMargin = 0.010
    static let meaningfulMargin = 0.020
    nonisolated(unsafe) static var testingPlaneImages: [Int: (pixels: [UInt8], width: Int, height: Int, bpr: Int)] = [:]

    static func resetTestingHooks() {
        testingPlaneImages = [:]
    }

    static func classifyProxyWorking(proxyMargin: Double, workingMargin: Double) -> ProductCameraFusionProxyWorkingAgreement {
        if abs(workingMargin) <= nearTieMargin {
            return .nearTie
        }
        if proxyMargin > 0, workingMargin <= 0 {
            return .proxyFalsePositive
        }
        if proxyMargin <= 0, workingMargin > 0 {
            return .proxyFalseNegative
        }
        return .proxyAndWorkingAgree
    }

    static func classifyRegion(
        stages: ProductCameraFusionSharpnessLossStages,
        feather: ProductCameraFusionFeatherWeights,
        boundary: ProductCameraFusionBoundarySplit,
        residualAfter: Double? = nil,
        translationMagnitude: Double = 0
    ) -> ProductCameraFusionSharpnessLossClass {
        let encodeDrop = stages.feathered - stages.encoded
        if encodeDrop > meaningfulMargin, stages.encoded + 1e-9 < stages.best {
            return .encodeLoss
        }
        if stages.source > stages.best + meaningfulMargin, stages.registered <= stages.best {
            if translationMagnitude >= 16 || (residualAfter ?? 0) >= 1.5 {
                return .registrationPrecisionLoss
            }
            return .registrationResampleLoss
        }
        if stages.registered > stages.best + meaningfulMargin, stages.hardReplace <= stages.best {
            return .hardReplacementRegression
        }
        if stages.hardReplace > stages.best + meaningfulMargin, stages.feathered + meaningfulMargin < stages.hardReplace {
            if feather.percentBelow0_25 + feather.percent0_25To0_50 >= 50 {
                return .featherDilution
            }
            if boundary.featherBoundaryCount > 0,
               boundary.interiorCount > 0,
               boundary.featherBoundarySharpness + meaningfulMargin < boundary.interiorSharpness {
                return .boundaryBlendRegression
            }
            return .featherDilution
        }
        if stages.registered + meaningfulMargin < stages.source, stages.source > stages.best {
            return .registrationResampleLoss
        }
        if stages.feathered + meaningfulMargin < stages.best, stages.registered <= stages.best, stages.source <= stages.best {
            return .proxyMetricFalsePositive
        }
        if abs(stages.feathered - stages.best) <= nearTieMargin {
            return .noMeaningfulLoss
        }
        return .mixed
    }

    static func dominantStage(
        regions: [ProductCameraFusionSharpnessLossRegion],
        proxyWorking: ProductCameraFusionProxyWorkingSummary
    ) -> ProductCameraFusionSharpnessLossClass {
        if proxyWorking.cellsEvaluated > 0, proxyWorking.falsePositivePercent >= 50 {
            return .proxyMetricFalsePositive
        }
        var counts: [ProductCameraFusionSharpnessLossClass: Int] = [:]
        for region in regions {
            counts[region.dominantStage, default: 0] += 1
        }
        return counts.max(by: { $0.value < $1.value })?.key ?? (regions.isEmpty ? .noMeaningfulLoss : .mixed)
    }

    static func analyze(
        sequenceID: UUID?,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        bestPixels: [UInt8],
        fusedPixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        policy: ProductCameraFusionPolicy = .current,
        fusedJPEG: Data? = nil,
        bestValidation: CGImage? = nil,
        controlQuality: ProductCameraFusionQualityReport? = nil,
        writeArtifacts: Bool = false,
        shouldContinue: () -> Bool = { true }
    ) -> ProductCameraFusionSharpnessLossReport {
        let started = ProcessInfo.processInfo.systemUptime
        var hardReplaceMs = 0
        var qualityMs = 0
        var artifactMs = 0
        let empty = emptyReport(cancelled: !shouldContinue())
        guard shouldContinue(), width > 0, height > 0, bestPixels.isEmpty == false else {
            return empty
        }
        ProductCameraFoundationTelemetry.logFusion(
            "SHARPNESS_LOSS_BEGIN",
            "grid=\(focusMap.grid) planes=\(frames.count) working=\(width)x\(height)"
        )
        let owned = alternateOwnedCells(map: focusMap)
        let cells = agreementCells(
            owned: owned,
            focusMap: focusMap,
            planeScores: planeScores,
            bestPixels: bestPixels,
            frames: frames,
            transforms: transforms,
            sequenceID: sequenceID,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            shouldContinue: shouldContinue
        )
        let proxyWorking = summarizeAgreement(ownedCount: owned.count, cells: cells)
        let regionSeeds = selectRegions(map: focusMap, planeScores: planeScores, frames: frames)
        var regions: [ProductCameraFusionSharpnessLossRegion] = []
        var hardCanvas: [UInt8]?
        let hardStarted = ProcessInfo.processInfo.systemUptime
        if shouldContinue() {
            hardCanvas = hardReplaceCandidate(
                bestPixels: bestPixels,
                frames: frames,
                transforms: transforms,
                map: focusMap,
                sequenceID: sequenceID,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                shouldContinue: shouldContinue
            )
        }
        hardReplaceMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - hardStarted) * 1000).rounded()))
        var encodedPixels = fusedPixels
        if let fusedJPEG, shouldContinue(),
           let reopened = ProductCameraFusionCanonicalWorking.reopenEncoded(
            from: fusedJPEG,
            maxLongEdge: policy.workingMaxLongEdge
           ),
           reopened.width == width,
           reopened.height == height {
            encodedPixels = reopened.pixels
        } else if shouldContinue(),
                  let jpeg = encodePixels(fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow),
                  let reopened = ProductCameraFusionCanonicalWorking.reopenEncoded(
                    from: jpeg,
                    maxLongEdge: policy.workingMaxLongEdge
                  ),
                  reopened.width == width,
                  reopened.height == height {
            encodedPixels = reopened.pixels
        }
        for (offset, seed) in regionSeeds.enumerated() {
            guard shouldContinue() else { break }
            let region = measureRegion(
                index: offset + 1,
                seed: seed,
                frames: frames,
                transforms: transforms,
                focusMap: focusMap,
                planeScores: planeScores,
                bestPixels: bestPixels,
                fusedPixels: fusedPixels,
                hardPixels: hardCanvas ?? bestPixels,
                encodedPixels: encodedPixels,
                sequenceID: sequenceID,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow
            )
            regions.append(region)
            if writeArtifacts, let sequenceID {
                let artifactStarted = ProcessInfo.processInfo.systemUptime
                writeCrops(
                    sequenceID: sequenceID,
                    region: region,
                    seed: seed,
                    frames: frames,
                    transforms: transforms,
                    bestPixels: bestPixels,
                    fusedPixels: fusedPixels,
                    hardPixels: hardCanvas ?? bestPixels,
                    sequenceIDForSource: sequenceID,
                    width: width,
                    height: height,
                    bytesPerRow: bytesPerRow
                )
                artifactMs += max(0, Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded()))
            }
        }
        var hardQuality: ProductCameraFusionSharpnessLossQuality?
        let featheredQuality = controlQuality.map(qualityView)
        if shouldContinue(), let hardCanvas, let bestValidation {
            let qualityStarted = ProcessInfo.processInfo.systemUptime
            if let hardImage = image(from: hardCanvas, width: width, height: height, bytesPerRow: bytesPerRow),
               let hardProxy = ProductCameraFusionRenderer.validationProxy(
                from: ProductCameraFusionRenderer.Canvas(
                    pixels: hardCanvas,
                    width: width,
                    height: height,
                    bytesPerRow: bytesPerRow
                ),
                maxLongEdge: policy.validationProxyMaxLongEdge,
                shouldContinue: shouldContinue
               ) {
                let evaluation = ProductCameraFusionQualityEvaluator.evaluate(
                    fused: hardProxy,
                    bestSingle: bestValidation,
                    map: focusMap,
                    transforms: transforms,
                    frames: frames,
                    bestSingleCaptureID: frames.first?.captureID,
                    validation: nil,
                    policy: policy,
                    workingWidth: width,
                    workingHeight: height,
                    shouldContinue: shouldContinue
                )
                hardQuality = qualityView(evaluation.report)
                _ = hardImage
            }
            qualityMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - qualityStarted) * 1000).rounded()))
        }
        let encodeDelta: Double?
        if let first = regions.first {
            encodeDelta = first.stages.encoded - first.stages.feathered
        } else {
            encodeDelta = nil
        }
        let dominant = dominantStage(regions: regions, proxyWorking: proxyWorking)
        let totalMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        let report = ProductCameraFusionSharpnessLossReport(
            regions: regions,
            cells: cells,
            proxyWorking: proxyWorking,
            hardReplaceQuality: hardQuality,
            featheredQuality: featheredQuality,
            encodeRoundtripDelta: encodeDelta,
            dominantLossStage: dominant,
            resultOfRecordUnchanged: true,
            cancelled: !shouldContinue(),
            incomplete: false,
            effectivenessDeferred: true,
            timings: ProductCameraFusionSharpnessLossTimings(
                computeMs: max(0, totalMs - hardReplaceMs - qualityMs - artifactMs),
                hardReplaceMs: hardReplaceMs,
                qualityMs: qualityMs,
                artifactMs: artifactMs,
                totalMs: totalMs
            )
        )
        ProductCameraFoundationTelemetry.logFusion(
            "SHARPNESS_LOSS_END",
            "stage=\(dominant.rawValue) regions=\(regions.count) cells=\(cells.count) workingWin=\(String(format: "%.1f", proxyWorking.workingWinPercent)) falsePositive=\(String(format: "%.1f", proxyWorking.falsePositivePercent)) cancelled=\(report.cancelled) resultUnchanged=true totalMs=\(totalMs)"
        )
        _ = sequenceID
        return report
    }

    // MARK: - Pure helpers

    static func emptyReport(cancelled: Bool) -> ProductCameraFusionSharpnessLossReport {
        ProductCameraFusionSharpnessLossReport(
            regions: [],
            cells: [],
            proxyWorking: ProductCameraFusionProxyWorkingSummary(
                alternateOwnedCells: 0,
                cellsEvaluated: 0,
                agreePercent: 0,
                falsePositivePercent: 0,
                falseNegativePercent: 0,
                nearTiePercent: 0,
                workingWinPercent: 0
            ),
            hardReplaceQuality: nil,
            featheredQuality: nil,
            encodeRoundtripDelta: nil,
            dominantLossStage: .noMeaningfulLoss,
            resultOfRecordUnchanged: true,
            cancelled: cancelled,
            incomplete: cancelled,
            effectivenessDeferred: true,
            timings: ProductCameraFusionSharpnessLossTimings()
        )
    }

    static func localSharpness(pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int, rect: CGRect, mask: [Bool]? = nil) -> Double {
        let luma = luminance(pixels: pixels, width: width, height: height, bytesPerRow: bytesPerRow)
        return CaptureSharpnessKernel.blurScore(
            luminance: luma,
            width: width,
            height: height,
            region: rect,
            mask: mask
        )
    }

    static func featherWeights(
        map: ProductCameraFocusMap,
        plane: Int,
        rect: CGRect,
        width: Int,
        height: Int
    ) -> ProductCameraFusionFeatherWeights {
        var values: [Double] = []
        let x0 = max(0, Int(rect.minX.rounded()))
        let y0 = max(0, Int(rect.minY.rounded()))
        let x1 = min(width, Int(rect.maxX.rounded()))
        let y1 = min(height, Int(rect.maxY.rounded()))
        for y in y0..<y1 {
            for x in x0..<x1 {
                values.append(
                    ProductCameraFocusMapBuilder.weight(
                        plane: plane, x: x, y: y, width: width, height: height, map: map
                    )
                )
            }
        }
        guard values.isEmpty == false else {
            return ProductCameraFusionFeatherWeights(
                mean: 0, min: 0, max: 0,
                percentAbove0_75: 0, percent0_50To0_75: 0, percent0_25To0_50: 0, percentBelow0_25: 0
            )
        }
        let count = Double(values.count)
        return ProductCameraFusionFeatherWeights(
            mean: values.reduce(0, +) / count,
            min: values.min() ?? 0,
            max: values.max() ?? 0,
            percentAbove0_75: Double(values.filter { $0 > 0.75 }.count) / count * 100,
            percent0_50To0_75: Double(values.filter { $0 > 0.50 && $0 <= 0.75 }.count) / count * 100,
            percent0_25To0_50: Double(values.filter { $0 > 0.25 && $0 <= 0.50 }.count) / count * 100,
            percentBelow0_25: Double(values.filter { $0 <= 0.25 }.count) / count * 100
        )
    }

    static func hardReplacePixels(
        bestPixels: [UInt8],
        sourcePixels: [UInt8],
        plane: Int,
        transform: ProductCameraFusionTransform,
        map: ProductCameraFocusMap,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        sourceWidth: Int,
        sourceHeight: Int,
        sourceBytesPerRow: Int
    ) -> [UInt8] {
        var out = bestPixels
        let working = transform.resolved(toWidth: width, height: height)
        let grid = max(map.grid, 1)
        for cell in 0..<map.planeIndex.count {
            guard map.planeIndex[cell] == plane else { continue }
            guard map.productMask.indices.contains(cell), map.productMask[cell] else { continue }
            let rect = cellRect(cell: cell, grid: grid, width: width, height: height)
            let x0 = max(0, Int(rect.minX.rounded()))
            let y0 = max(0, Int(rect.minY.rounded()))
            let x1 = min(width, Int(rect.maxX.rounded()))
            let y1 = min(height, Int(rect.maxY.rounded()))
            for y in y0..<y1 {
                for x in x0..<x1 {
                    let mapped = working.candidatePixel(referenceX: Double(x), referenceY: Double(y))
                    let sx = Int(mapped.0.rounded())
                    let sy = Int(mapped.1.rounded())
                    guard sx >= 0, sx < sourceWidth, sy >= 0, sy < sourceHeight else { continue }
                    let si = sy * sourceBytesPerRow + sx * 4
                    let di = y * bytesPerRow + x * 4
                    guard si + 3 < sourcePixels.count, di + 3 < out.count else { continue }
                    out[di] = sourcePixels[si]
                    out[di + 1] = sourcePixels[si + 1]
                    out[di + 2] = sourcePixels[si + 2]
                    out[di + 3] = 255
                }
            }
        }
        return out
    }

    // MARK: - Internals

    private struct RegionSeed {
        var plane: Int
        var role: String
        var cells: [Int]
        var proxyMargin: Double
        var reason: String
    }

    private static func alternateOwnedCells(map: ProductCameraFocusMap) -> [Int] {
        zip(map.planeIndex.indices, zip(map.planeIndex, map.productMask)).compactMap { index, pair in
            pair.0 != 0 && pair.1 ? index : nil
        }
    }

    private static func agreementCells(
        owned: [Int],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        bestPixels: [UInt8],
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        sequenceID: UUID?,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        shouldContinue: () -> Bool
    ) -> [ProductCameraFusionProxyWorkingCell] {
        let ranked = owned.sorted { lhs, rhs in
            proxyMargin(planeScores, cell: lhs, plane: focusMap.planeIndex[lhs])
                > proxyMargin(planeScores, cell: rhs, plane: focusMap.planeIndex[rhs])
        }
        var decoded: [Int: (pixels: [UInt8], width: Int, height: Int, bpr: Int, transform: ProductCameraFusionTransform)] = [:]
        var result: [ProductCameraFusionProxyWorkingCell] = []
        for cell in ranked.prefix(maxAgreementCells) {
            guard shouldContinue() else { break }
            let plane = focusMap.planeIndex[cell]
            let proxyBase = score(planeScores, plane: 0, cell: cell)
            let proxyAlt = score(planeScores, plane: plane, cell: cell)
            let proxy = proxyAlt - proxyBase
            let workingBase = cellSharpness(
                pixels: bestPixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                cell: cell,
                grid: focusMap.grid
            )
            var workingAlt = workingBase
            if let planePixels = decodedPlane(
                plane: plane,
                frames: frames,
                transforms: transforms,
                sequenceID: sequenceID,
                cache: &decoded,
                destWidth: width,
                destHeight: height
            ) {
                workingAlt = cellSharpnessRegistered(
                    source: planePixels,
                    cell: cell,
                    grid: focusMap.grid,
                    referenceWidth: width,
                    referenceHeight: height
                )
            }
            let working = workingAlt - workingBase
            result.append(
                ProductCameraFusionProxyWorkingCell(
                    cell: cell,
                    planeIndex: plane,
                    proxyBaseline: proxyBase,
                    proxyAlternate: proxyAlt,
                    proxyMargin: proxy,
                    workingBaseline: workingBase,
                    workingRegisteredAlternate: workingAlt,
                    workingMargin: working,
                    agreement: classifyProxyWorking(proxyMargin: proxy, workingMargin: working)
                )
            )
        }
        return result
    }

    private static func selectRegions(
        map: ProductCameraFocusMap,
        planeScores: [[Double]],
        frames: [ProductCameraBracketFrameRecord]
    ) -> [RegionSeed] {
        let grid = max(map.grid, 1)
        var seen = [Bool](repeating: false, count: map.planeIndex.count)
        var seeds: [RegionSeed] = []
        for start in 0..<map.planeIndex.count where !seen[start] {
            let plane = map.planeIndex[start]
            guard plane != 0, map.productMask.indices.contains(start), map.productMask[start] else {
                seen[start] = true
                continue
            }
            var stack = [start]
            seen[start] = true
            var cells = [start]
            while let current = stack.popLast() {
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let next = nr * grid + nc
                    guard next < map.planeIndex.count, !seen[next],
                          map.planeIndex[next] == plane,
                          map.productMask.indices.contains(next), map.productMask[next]
                    else { continue }
                    seen[next] = true
                    stack.append(next)
                    cells.append(next)
                }
            }
            let margin = cells.map { proxyMargin(planeScores, cell: $0, plane: plane) }.reduce(0, +) / Double(max(cells.count, 1))
            let role = frames.indices.contains(plane) ? frames[plane].role.rawValue : "plane\(plane)"
            seeds.append(RegionSeed(plane: plane, role: role, cells: cells, proxyMargin: margin, reason: "ownedComponent"))
        }
        return Array(
            seeds.sorted { lhs, rhs in
                if lhs.proxyMargin == rhs.proxyMargin { return lhs.cells.count > rhs.cells.count }
                return lhs.proxyMargin > rhs.proxyMargin
            }
            .prefix(maxRegions)
        )
        .enumerated()
        .map { index, seed in
            var copy = seed
            if index == 0 { copy.reason = "strongestProxyWin" }
            return copy
        }
    }

    private static func measureRegion(
        index: Int,
        seed: RegionSeed,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        bestPixels: [UInt8],
        fusedPixels: [UInt8],
        hardPixels: [UInt8],
        encodedPixels: [UInt8],
        sequenceID: UUID?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> ProductCameraFusionSharpnessLossRegion {
        let rect = workingRect(cells: seed.cells, grid: focusMap.grid, width: width, height: height)
        let transform = frames.indices.contains(seed.plane) ? transforms[frames[seed.plane].captureID] : nil
        let working = transform?.resolved(toWidth: width, height: height)
        var sourceSharp = 0.0
        var registeredSharp = 0.0
        if let decoded = planePixels(plane: seed.plane, frames: frames, sequenceID: sequenceID) {
            sourceSharp = cropSharpness(
                pixels: decoded.pixels,
                sourceWidth: decoded.width,
                sourceHeight: decoded.height,
                sourceBytesPerRow: decoded.bpr,
                transform: nil,
                rect: rect
            )
            registeredSharp = cropSharpness(
                pixels: decoded.pixels,
                sourceWidth: decoded.width,
                sourceHeight: decoded.height,
                sourceBytesPerRow: decoded.bpr,
                transform: working,
                rect: rect
            )
        }
        let best = localSharpness(pixels: bestPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let hard = localSharpness(pixels: hardPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let feathered = localSharpness(pixels: fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let encoded = localSharpness(pixels: encodedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let stages = ProductCameraFusionSharpnessLossStages(
            best: best,
            source: sourceSharp,
            registered: registeredSharp,
            hardReplace: hard,
            feathered: feathered,
            encoded: encoded
        )
        let feather = featherWeights(map: focusMap, plane: seed.plane, rect: rect, width: width, height: height)
        let boundary = boundarySplit(
            map: focusMap,
            plane: seed.plane,
            fusedPixels: fusedPixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            rect: rect
        )
        let registrationLoss = sourceSharp > 1e-9 ? (registeredSharp - sourceSharp) / sourceSharp * 100 : 0
        return ProductCameraFusionSharpnessLossRegion(
            index: index,
            planeIndex: seed.plane,
            role: seed.role,
            cellCount: seed.cells.count,
            workingRect: [rect.minX, rect.minY, rect.width, rect.height],
            proxyMargin: seed.proxyMargin,
            stages: stages,
            registrationLossPercent: registrationLoss,
            feather: feather,
            boundary: boundary,
            translationWorkingX: working?.translationWorkingX ?? 0,
            translationWorkingY: working?.translationWorkingY ?? 0,
            residualAfter: transform?.residualAfter,
            confidence: transform?.confidence,
            dominantStage: classifyRegion(
                stages: stages,
                feather: feather,
                boundary: boundary,
                residualAfter: transform?.residualAfter,
                translationMagnitude: hypot(working?.translationWorkingX ?? 0, working?.translationWorkingY ?? 0)
            ),
            selectionReason: seed.reason
        )
    }

    private static func hardReplaceCandidate(
        bestPixels: [UInt8],
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        map: ProductCameraFocusMap,
        sequenceID: UUID?,
        width: Int,
        height: Int,
        bytesPerRow: Int,
        shouldContinue: () -> Bool
    ) -> [UInt8] {
        var canvas = bestPixels
        for plane in 1..<frames.count {
            guard shouldContinue() else { break }
            guard ProductCameraFocusMapBuilder.hasContribution(plane: plane, map: map) else { continue }
            guard let decoded = planePixels(plane: plane, frames: frames, sequenceID: sequenceID),
                  let transform = transforms[frames[plane].captureID]
                    ?? Optional(ProductCameraFusionTransform.identity(proxyWidth: width, proxyHeight: height))
            else { continue }
            canvas = hardReplacePixels(
                bestPixels: canvas,
                sourcePixels: decoded.pixels,
                plane: plane,
                transform: transform,
                map: map,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                sourceWidth: decoded.width,
                sourceHeight: decoded.height,
                sourceBytesPerRow: decoded.bpr
            )
        }
        return canvas
    }

    private static func cropSharpness(
        pixels: [UInt8],
        sourceWidth: Int,
        sourceHeight: Int,
        sourceBytesPerRow: Int,
        transform: ProductCameraFusionTransform?,
        rect: CGRect
    ) -> Double {
        let x0 = max(0, Int(rect.minX.rounded()))
        let y0 = max(0, Int(rect.minY.rounded()))
        let cw = max(1, Int(rect.width.rounded()))
        let ch = max(1, Int(rect.height.rounded()))
        var luma = [Double](repeating: 0, count: cw * ch)
        for y in 0..<ch {
            for x in 0..<cw {
                let rx = Double(x0 + x)
                let ry = Double(y0 + y)
                let mapped = transform?.candidatePixel(referenceX: rx, referenceY: ry) ?? (rx, ry)
                let sx = Int(mapped.0.rounded())
                let sy = Int(mapped.1.rounded())
                guard sx >= 0, sx < sourceWidth, sy >= 0, sy < sourceHeight else { continue }
                let i = sy * sourceBytesPerRow + sx * 4
                guard i + 2 < pixels.count else { continue }
                luma[y * cw + x] = (
                    0.2126 * Double(pixels[i])
                    + 0.7152 * Double(pixels[i + 1])
                    + 0.0722 * Double(pixels[i + 2])
                ) / 255.0
            }
        }
        return CaptureSharpnessKernel.blurScore(luminance: luma, width: cw, height: ch)
    }

    private static func cellSharpness(
        pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        cell: Int,
        grid: Int
    ) -> Double {
        localSharpness(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            rect: cellRect(cell: cell, grid: grid, width: width, height: height)
        )
    }

    private static func cellSharpnessRegistered(
        source: (pixels: [UInt8], width: Int, height: Int, bpr: Int, transform: ProductCameraFusionTransform),
        cell: Int,
        grid: Int,
        referenceWidth: Int,
        referenceHeight: Int
    ) -> Double {
        let rect = cellRect(cell: cell, grid: grid, width: referenceWidth, height: referenceHeight)
        return cropSharpness(
            pixels: source.pixels,
            sourceWidth: source.width,
            sourceHeight: source.height,
            sourceBytesPerRow: source.bpr,
            transform: source.transform,
            rect: rect
        )
    }

    private static func decodedPlane(
        plane: Int,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        sequenceID: UUID?,
        cache: inout [Int: (pixels: [UInt8], width: Int, height: Int, bpr: Int, transform: ProductCameraFusionTransform)],
        destWidth: Int,
        destHeight: Int
    ) -> (pixels: [UInt8], width: Int, height: Int, bpr: Int, transform: ProductCameraFusionTransform)? {
        if let cached = cache[plane] { return cached }
        guard let decoded = planePixels(plane: plane, frames: frames, sequenceID: sequenceID) else { return nil }
        let transform = (transforms[frames[plane].captureID] ?? .identity(proxyWidth: destWidth, proxyHeight: destHeight))
            .resolved(toWidth: destWidth, height: destHeight)
        let value = (decoded.pixels, decoded.width, decoded.height, decoded.bpr, transform)
        cache[plane] = value
        return value
    }

    private static func planePixels(
        plane: Int,
        frames: [ProductCameraBracketFrameRecord],
        sequenceID: UUID?
    ) -> (pixels: [UInt8], width: Int, height: Int, bpr: Int)? {
        if let injected = testingPlaneImages[plane] {
            return injected
        }
        guard let sequenceID, frames.indices.contains(plane),
              let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frames[plane].role),
              let decoded = ProductCameraFusionCanonicalWorking.decode(
                from: data,
                maxLongEdge: ProductCameraFusionPolicy.current.workingMaxLongEdge
              )
        else { return nil }
        return (decoded.pixels, decoded.width, decoded.height, decoded.bytesPerRow)
    }

    private static func boundarySplit(
        map: ProductCameraFocusMap,
        plane: Int,
        fusedPixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        rect: CGRect
    ) -> ProductCameraFusionBoundarySplit {
        var interior = [Bool](repeating: false, count: width * height)
        var featherB = [Bool](repeating: false, count: width * height)
        var subjectB = [Bool](repeating: false, count: width * height)
        var cellB = [Bool](repeating: false, count: width * height)
        let x0 = max(0, Int(rect.minX.rounded()))
        let y0 = max(0, Int(rect.minY.rounded()))
        let x1 = min(width, Int(rect.maxX.rounded()))
        let y1 = min(height, Int(rect.maxY.rounded()))
        let grid = max(map.grid, 1)
        var interiorCount = 0
        var featherCount = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let w = ProductCameraFocusMapBuilder.weight(
                    plane: plane, x: x, y: y, width: width, height: height, map: map
                )
                let cell = (y * grid / max(height, 1)) * grid + (x * grid / max(width, 1))
                let inProduct = map.productMask.indices.contains(cell) && map.productMask[cell]
                let i = y * width + x
                if w > 0.02, w < 0.98 {
                    featherB[i] = true
                    featherCount += 1
                }
                if !inProduct { subjectB[i] = true }
                let home = map.planeIndex.indices.contains(cell) ? map.planeIndex[cell] : 0
                let neighborDiff = [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)].contains { nx, ny in
                    guard nx >= 0, ny >= 0, nx < width, ny < height else { return false }
                    let ncell = (ny * grid / max(height, 1)) * grid + (nx * grid / max(width, 1))
                    return map.planeIndex.indices.contains(ncell) && map.planeIndex[ncell] != home
                }
                if neighborDiff { cellB[i] = true }
                if w >= 0.98, inProduct, !neighborDiff {
                    interior[i] = true
                    interiorCount += 1
                }
            }
        }
        return ProductCameraFusionBoundarySplit(
            interiorSharpness: localSharpness(pixels: fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect, mask: interior),
            featherBoundarySharpness: localSharpness(pixels: fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect, mask: featherB),
            subjectBoundarySharpness: localSharpness(pixels: fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect, mask: subjectB),
            mapCellBoundarySharpness: localSharpness(pixels: fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect, mask: cellB),
            interiorCount: interiorCount,
            featherBoundaryCount: featherCount
        )
    }

    private static func writeCrops(
        sequenceID: UUID,
        region: ProductCameraFusionSharpnessLossRegion,
        seed: RegionSeed,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        bestPixels: [UInt8],
        fusedPixels: [UInt8],
        hardPixels: [UInt8],
        sequenceIDForSource: UUID,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) {
        let rect = CGRect(
            x: region.workingRect[0],
            y: region.workingRect[1],
            width: region.workingRect[2],
            height: region.workingRect[3]
        )
        func write(_ name: String, pixels: [UInt8]) {
            guard let data = ProductCameraFusionQualityEvaluator.cropJPEG(
                pixels: pixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                rect: rect
            ) else { return }
            try? ProductCameraFusionStore.writeSharpnessLossFile(
                sequenceID: sequenceID,
                name: String(format: "region-%02d-%@.jpg", region.index, name),
                data: data
            )
        }
        write("best", pixels: bestPixels)
        write("feathered", pixels: fusedPixels)
        write("hard-replace", pixels: hardPixels)
        if let decoded = planePixels(plane: seed.plane, frames: frames, sequenceID: sequenceIDForSource) {
            let sourceCrop = resampledCrop(
                pixels: decoded.pixels,
                sourceWidth: decoded.width,
                sourceHeight: decoded.height,
                sourceBytesPerRow: decoded.bpr,
                transform: nil,
                rect: rect
            )
            let registeredCrop = resampledCrop(
                pixels: decoded.pixels,
                sourceWidth: decoded.width,
                sourceHeight: decoded.height,
                sourceBytesPerRow: decoded.bpr,
                transform: transforms[frames[seed.plane].captureID]?.resolved(toWidth: width, height: height),
                rect: rect
            )
            func writeCrop(_ name: String, crop: (pixels: [UInt8], width: Int, height: Int, bpr: Int)) {
                guard let data = encodePixels(
                    crop.pixels,
                    width: crop.width,
                    height: crop.height,
                    bytesPerRow: crop.bpr
                ) else { return }
                try? ProductCameraFusionStore.writeSharpnessLossFile(
                    sequenceID: sequenceID,
                    name: String(format: "region-%02d-%@.jpg", region.index, name),
                    data: data
                )
            }
            writeCrop("source", crop: sourceCrop)
            writeCrop("registered", crop: registeredCrop)
        }
    }

    private static func resampledCrop(
        pixels: [UInt8],
        sourceWidth: Int,
        sourceHeight: Int,
        sourceBytesPerRow: Int,
        transform: ProductCameraFusionTransform?,
        rect: CGRect
    ) -> (pixels: [UInt8], width: Int, height: Int, bpr: Int) {
        let cw = max(1, Int(rect.width.rounded()))
        let ch = max(1, Int(rect.height.rounded()))
        let x0 = max(0, Int(rect.minX.rounded()))
        let y0 = max(0, Int(rect.minY.rounded()))
        var out = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch {
            for x in 0..<cw {
                let mapped = transform?.candidatePixel(referenceX: Double(x0 + x), referenceY: Double(y0 + y))
                    ?? (Double(x0 + x), Double(y0 + y))
                let sx = Int(mapped.0.rounded())
                let sy = Int(mapped.1.rounded())
                let di = (y * cw + x) * 4
                guard sx >= 0, sx < sourceWidth, sy >= 0, sy < sourceHeight else { continue }
                let si = sy * sourceBytesPerRow + sx * 4
                guard si + 2 < pixels.count else { continue }
                out[di] = pixels[si]
                out[di + 1] = pixels[si + 1]
                out[di + 2] = pixels[si + 2]
                out[di + 3] = 255
            }
        }
        return (out, cw, ch, cw * 4)
    }

    private static func summarizeAgreement(
        ownedCount: Int,
        cells: [ProductCameraFusionProxyWorkingCell]
    ) -> ProductCameraFusionProxyWorkingSummary {
        let n = max(cells.count, 1)
        let agree = cells.filter { $0.agreement == .proxyAndWorkingAgree }.count
        let fp = cells.filter { $0.agreement == .proxyFalsePositive }.count
        let fn = cells.filter { $0.agreement == .proxyFalseNegative }.count
        let tie = cells.filter { $0.agreement == .nearTie }.count
        let workingWin = cells.filter { $0.workingMargin > 0 }.count
        return ProductCameraFusionProxyWorkingSummary(
            alternateOwnedCells: ownedCount,
            cellsEvaluated: cells.count,
            agreePercent: Double(agree) / Double(n) * 100,
            falsePositivePercent: Double(fp) / Double(n) * 100,
            falseNegativePercent: Double(fn) / Double(n) * 100,
            nearTiePercent: Double(tie) / Double(n) * 100,
            workingWinPercent: Double(workingWin) / Double(n) * 100
        )
    }

    private static func luminance(pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> [Double] {
        var out = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                guard i + 2 < pixels.count else { continue }
                out[y * width + x] = (
                    0.2126 * Double(pixels[i])
                    + 0.7152 * Double(pixels[i + 1])
                    + 0.0722 * Double(pixels[i + 2])
                ) / 255.0
            }
        }
        return out
    }

    private static func workingRect(cells: [Int], grid: Int, width: Int, height: Int) -> CGRect {
        let g = max(grid, 1)
        let rows = cells.map { $0 / g }
        let cols = cells.map { $0 % g }
        let minR = rows.min() ?? 0
        let maxR = rows.max() ?? 0
        let minC = cols.min() ?? 0
        let maxC = cols.max() ?? 0
        let x = Double(minC) / Double(g) * Double(width)
        let y = Double(minR) / Double(g) * Double(height)
        let w = Double(maxC - minC + 1) / Double(g) * Double(width)
        let h = Double(maxR - minR + 1) / Double(g) * Double(height)
        return CGRect(x: x, y: y, width: max(8, w), height: max(8, h))
    }

    private static func cellRect(cell: Int, grid: Int, width: Int, height: Int) -> CGRect {
        workingRect(cells: [cell], grid: grid, width: width, height: height)
    }

    private static func score(_ planes: [[Double]], plane: Int, cell: Int) -> Double {
        guard planes.indices.contains(plane), planes[plane].indices.contains(cell) else { return 0 }
        return planes[plane][cell]
    }

    private static func proxyMargin(_ planes: [[Double]], cell: Int, plane: Int) -> Double {
        score(planes, plane: plane, cell: cell) - score(planes, plane: 0, cell: cell)
    }

    private static func encodePixels(_ pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> Data? {
        ProductCameraFusionRenderer.encodeJPEG(
            from: ProductCameraFusionRenderer.Canvas(
                pixels: pixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow
            ),
            quality: 0.92
        )
    }

    private static func image(from pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
        ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    private static func qualityView(_ report: ProductCameraFusionQualityReport) -> ProductCameraFusionSharpnessLossQuality {
        ProductCameraFusionSharpnessLossQuality(
            sharpnessGainPercent: report.sharpnessGainPercent,
            improvedSubjectPercent: report.improvedSubjectPercent,
            worsenedSubjectPercent: report.worsenedSubjectPercent,
            qualityClass: report.qualityClass.rawValue,
            decisionReason: report.decisionReason
        )
    }
}
#endif
