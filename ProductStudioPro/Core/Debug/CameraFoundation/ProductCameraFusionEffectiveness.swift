#if DEBUG
import CoreGraphics
import Foundation

enum ProductCameraFusionLossStage: String, Equatable, Sendable, Codable {
    case none
    case analysisMismatch
    case registrationResampleLoss
    case registrationPrecisionRisk
    case focusMapSuppression
    case baselineBias
    case featherDilution
    case blendRegression
    case noRealComplementaryGain
    case mixed
}

struct ProductCameraFusionSharpnessStage: Equatable, Sendable, Codable {
    var stage: String
    var operatorName: String
    var normalization: String
    var tileSize: String
    var maskBehavior: String
    var scale: String
}

struct ProductCameraFusionRegionLineage: Equatable, Sendable, Codable {
    var regionID: String
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var space: String
    var subjectCoverage: Double
    var baselineSharpness: Double
    var alternateSharpness: Double
    var sourceGainPercent: Double
    var registeredSharpness: Double
    var registeredGainPercent: Double
    var resampleLossPercent: Double
    var sourceWinningPlane: Int
    var captureID: UUID?
    var role: String
    var translationWorkingX: Double
    var translationWorkingY: Double
    var residualBefore: Double?
    var residualAfter: Double?
    var registrationConfidence: Double?
    var focusScores: [Double]
    var focusMapWinner: Int
    var winningMargin: Double
    var hardOwnershipPercent: Double
    var featheredContributionPercent: Double
    var minAlternateWeight: Double
    var meanAlternateWeight: Double
    var maxAlternateWeight: Double
    var weightBins: [Int]
    var bestFinalSharpness: Double
    var registeredAlternateSharpness: Double
    var hardReplaceSharpness: Double
    var fusedFinalSharpness: Double
    var finalGainPercent: Double
    var nearbyBetterOffsetX: Double?
    var nearbyBetterOffsetY: Double?
    var nearbyResidualImprovement: Double?
    var reason: String
}

struct ProductCameraFusionEffectivenessPlane: Equatable, Sendable, Codable {
    var planeIndex: Int
    var role: String
    var captureID: UUID
    var classification: String
    var adaptiveReasons: [String]
    var adaptiveContiguousProductGain: Int?
    var translationWorkingX: Double
    var translationWorkingY: Double
    var sourceGainPercent: Double?
    var registeredGainPercent: Double?
    var resampleLossPercent: Double?
    var subjectTilesEvaluated: Int
    var tilesWon: Int
    var subjectPixelsWon: Int
    var strongestWinningMargin: Double
    var strongestLosingMargin: Double
    var hardOwnershipPercent: Double
    var featheredContributionPercent: Double
    var contributedSubjectPercent: Double
    var zeroContributionReason: String?
}

struct ProductCameraFusionBaselineBiasAudit: Equatable, Sendable, Codable {
    var epsilon: Double
    var minIslandCellsProduct: Int
    var productionAlternateCells: Int
    var alternateCellsWithoutEpsilon: Int
    var alternateCellsWithoutIslands: Int
    var alternateCellsWithoutBoth: Int
    var cellsSuppressedByEpsilon: Int
    var cellsSuppressedByIslands: Int
}

struct ProductCameraFusionEffectivenessReport: Equatable, Sendable, Codable {
    var planes: [ProductCameraFusionEffectivenessPlane]
    var regions: [ProductCameraFusionRegionLineage]
    var baselineBias: ProductCameraFusionBaselineBiasAudit
    var sharpnessInventory: [ProductCameraFusionSharpnessStage]
    var strongestSuccessfulRegion: String?
    var strongestFailedRegion: String?
    var diagnosedLossStage: ProductCameraFusionLossStage
    var resultOfRecordUnchanged: Bool
    var cancelled: Bool
    var computeMs: Int = 0
    var artifactMs: Int = 0
}

enum ProductCameraFusionEffectiveness {
    static let folderName = "effectiveness"
    static let maxRegions = 5
    static let proxyMaxLongEdge = 512
    static let mapLongEdge = 256
    nonisolated(unsafe) static var testingLastAllocatedBytes = 0
    nonisolated(unsafe) static var testingSourceImages: [UUID: CanonicalFusionWorkingImage] = [:]
    nonisolated(unsafe) static var testingRegisteredImages: [UUID: CanonicalFusionWorkingImage] = [:]

    static func resetTestingHooks() {
        testingLastAllocatedBytes = 0
        testingSourceImages = [:]
        testingRegisteredImages = [:]
    }

    /// Gate 3B.8 defers the 3072 Effectiveness pass so sharpness-loss can run first.
    static func deferredReport() -> ProductCameraFusionEffectivenessReport {
        ProductCameraFusionEffectivenessReport(
            planes: [],
            regions: [],
            baselineBias: ProductCameraFusionBaselineBiasAudit(
                epsilon: ProductCameraFusionPolicy.current.weakAdvantageEpsilon,
                minIslandCellsProduct: ProductCameraFusionPolicy.current.minIslandCellsProduct,
                productionAlternateCells: 0,
                alternateCellsWithoutEpsilon: 0,
                alternateCellsWithoutIslands: 0,
                alternateCellsWithoutBoth: 0,
                cellsSuppressedByEpsilon: 0,
                cellsSuppressedByIslands: 0
            ),
            sharpnessInventory: [],
            strongestSuccessfulRegion: nil,
            strongestFailedRegion: nil,
            diagnosedLossStage: .none,
            resultOfRecordUnchanged: true,
            cancelled: false,
            computeMs: 0,
            artifactMs: 0
        )
    }

    static func sharpnessInventory() -> [ProductCameraFusionSharpnessStage] {
        [
            ProductCameraFusionSharpnessStage(
                stage: "adaptiveAnalyzer",
                operatorName: "varianceOfLaplacian",
                normalization: "variance/0.010 clamped 0...1",
                tileSize: "8x8 on <=1024 proxy",
                maskBehavior: "bracket product inset 0.18 or tap disk 0.38",
                scale: "analysisProxyMaxLongEdge=1024"
            ),
            ProductCameraFusionSharpnessStage(
                stage: "focusMap",
                operatorName: "varianceOfLaplacian",
                normalization: "variance/0.010 clamped 0...1",
                tileSize: "32x32 on <=512 proxy",
                maskBehavior: "Vision subject raster grid cells; background forced to baseline",
                scale: "registrationProxyMaxLongEdge=512"
            ),
            ProductCameraFusionSharpnessStage(
                stage: "validation",
                operatorName: "varianceOfLaplacian",
                normalization: "raw variance; normalized /0.010",
                tileSize: "3x3 on validation proxy",
                maskBehavior: "subject pixel mask; requireNeighborsInMask",
                scale: "validationProxyMaxLongEdge=512 NN from working canvas"
            ),
            ProductCameraFusionSharpnessStage(
                stage: "qualityEvaluator",
                operatorName: "varianceOfLaplacian",
                normalization: "raw variance; fractional (fused-best)/best",
                tileSize: "dynamic min(16,max(4,min(w,h)/8))",
                maskBehavior: "same subject mask as validation",
                scale: "same validation proxy"
            )
        ]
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
        writeArtifacts: Bool = false,
        shouldContinue: () -> Bool = { true }
    ) -> ProductCameraFusionEffectivenessReport {
        testingLastAllocatedBytes = 0
        let inventory = sharpnessInventory()
        let analyzeStarted = ProcessInfo.processInfo.systemUptime
        var artifactMs = 0
        func elapsedMs() -> Int {
            max(0, Int(((ProcessInfo.processInfo.systemUptime - analyzeStarted) * 1000).rounded()))
        }
        guard shouldContinue(), width > 0, height > 0, frames.isEmpty == false else {
            return emptyReport(cancelled: !shouldContinue(), inventory: inventory, computeMs: elapsedMs())
        }
        let contributed = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: focusMap)
        let bias = auditBaselineBias(planeScores: planeScores, productMask: focusMap.productMask, policy: policy)
        var planes: [ProductCameraFusionEffectivenessPlane] = []
        for index in frames.indices {
            guard shouldContinue() else {
                return emptyReport(cancelled: true, inventory: inventory, computeMs: elapsedMs())
            }
            planes.append(
                summarizePlane(
                    index: index,
                    frame: frames[index],
                    frames: frames,
                    transforms: transforms,
                    focusMap: focusMap,
                    planeScores: planeScores,
                    contributed: contributed,
                    policy: policy
                )
            )
        }
        logPlaneEffectiveness(planes)
        let regionSeeds = selectRegions(
            frames: frames,
            focusMap: focusMap,
            planeScores: planeScores,
            width: width,
            height: height,
            policy: policy
        )
        var regions: [ProductCameraFusionRegionLineage] = []
        for (offset, seed) in regionSeeds.enumerated() {
            guard shouldContinue() else {
                return emptyReport(cancelled: true, inventory: inventory, computeMs: elapsedMs())
            }
            autoreleasepool {
                let lineage = measureRegion(
                    seed: seed,
                    index: offset + 1,
                    sequenceID: sequenceID,
                    frames: frames,
                    transforms: transforms,
                    focusMap: focusMap,
                    planeScores: planeScores,
                    bestPixels: bestPixels,
                    fusedPixels: fusedPixels,
                    width: width,
                    height: height,
                    bytesPerRow: bytesPerRow
                )
                regions.append(lineage)
                if writeArtifacts, let sequenceID {
                    let artifactStarted = ProcessInfo.processInfo.systemUptime
                    writeRegionCrops(
                        sequenceID: sequenceID,
                        lineage: lineage,
                        frames: frames,
                        transforms: transforms,
                        bestPixels: bestPixels,
                        fusedPixels: fusedPixels,
                        width: width,
                        height: height,
                        bytesPerRow: bytesPerRow
                    )
                    artifactMs += max(0, Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded()))
                }
            }
        }
        if writeArtifacts, let sequenceID, shouldContinue() {
            let artifactStarted = ProcessInfo.processInfo.systemUptime
            writeMaps(
                sequenceID: sequenceID,
                focusMap: focusMap,
                planeScores: planeScores,
                width: width,
                height: height
            )
            artifactMs += max(0, Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded()))
        }
        applyMeasuredGains(planes: &planes, regions: regions)
        let stage = diagnose(
            planes: planes,
            regions: regions,
            bias: bias
        )
        let successful = regions.max(by: { $0.finalGainPercent < $1.finalGainPercent })
        let failed = regions.min(by: { $0.finalGainPercent < $1.finalGainPercent })
        return ProductCameraFusionEffectivenessReport(
            planes: planes,
            regions: regions,
            baselineBias: bias,
            sharpnessInventory: inventory,
            strongestSuccessfulRegion: (successful?.finalGainPercent ?? 0) > 0 ? successful?.regionID : nil,
            strongestFailedRegion: (failed?.finalGainPercent ?? 0) < 0 ? failed?.regionID : nil,
            diagnosedLossStage: stage,
            resultOfRecordUnchanged: true,
            cancelled: false,
            computeMs: max(0, Int(((ProcessInfo.processInfo.systemUptime - analyzeStarted) * 1000).rounded()) - artifactMs),
            artifactMs: artifactMs
        )
    }

    static func auditBaselineBias(
        planeScores: [[Double]],
        productMask: [Bool],
        policy: ProductCameraFusionPolicy
    ) -> ProductCameraFusionBaselineBiasAudit {
        let production = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: policy
        )
        var noEpsilon = policy
        noEpsilon.weakAdvantageEpsilon = 0
        let withoutEpsilon = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: noEpsilon
        )
        var noIsland = policy
        noIsland.minIslandCellsProduct = 1
        noIsland.minIslandCellsBackground = 1
        let withoutIslands = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: noIsland
        )
        var noBoth = policy
        noBoth.weakAdvantageEpsilon = 0
        noBoth.minIslandCellsProduct = 1
        noBoth.minIslandCellsBackground = 1
        let withoutBoth = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: noBoth
        )
        func alternateCount(_ map: ProductCameraFocusMap) -> Int {
            zip(map.planeIndex, map.productMask).filter { $0.1 && $0.0 != 0 }.count
        }
        let productionCount = alternateCount(production)
        let epsilonCount = alternateCount(withoutEpsilon)
        let islandCount = alternateCount(withoutIslands)
        let bothCount = alternateCount(withoutBoth)
        return ProductCameraFusionBaselineBiasAudit(
            epsilon: policy.weakAdvantageEpsilon,
            minIslandCellsProduct: policy.minIslandCellsProduct,
            productionAlternateCells: productionCount,
            alternateCellsWithoutEpsilon: epsilonCount,
            alternateCellsWithoutIslands: islandCount,
            alternateCellsWithoutBoth: bothCount,
            cellsSuppressedByEpsilon: max(0, epsilonCount - productionCount),
            cellsSuppressedByIslands: max(0, islandCount - productionCount)
        )
    }

    static func zeroContributionReason(
        tilesWon: Int,
        strongestLosingMargin: Double,
        policy: ProductCameraFusionPolicy
    ) -> String? {
        if tilesWon > 0 { return nil }
        if strongestLosingMargin > policy.weakAdvantageEpsilon {
            return "islandCullOrCompetingPlane"
        }
        if strongestLosingMargin > 0 {
            return "lostAtFineGridDespiteAdaptiveComplement"
        }
        if strongestLosingMargin > -policy.weakAdvantageEpsilon {
            return "baselineTieOrBelowEpsilon"
        }
        return "baselinePreferredOnAllSubjectCells"
    }

    // MARK: - Plane / region

    private static func summarizePlane(
        index: Int,
        frame: ProductCameraBracketFrameRecord,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        contributed: [Double],
        policy: ProductCameraFusionPolicy
    ) -> ProductCameraFusionEffectivenessPlane {
        let transform = transforms[frame.captureID]
        var tilesWon = 0
        var evaluated = 0
        var strongestWin = 0.0
        var strongestLose = -Double.greatestFiniteMagnitude
        let baselineScores = planeScores.first ?? []
        let scores = planeScores.indices.contains(index) ? planeScores[index] : []
        for cell in 0..<min(focusMap.productMask.count, max(baselineScores.count, scores.count))
        where focusMap.productMask[cell] {
            evaluated += 1
            let base = cell < baselineScores.count ? baselineScores[cell] : 0
            let alt = cell < scores.count ? scores[cell] : 0
            let margin = alt - base
            if focusMap.planeIndex.indices.contains(cell), focusMap.planeIndex[cell] == index, index != 0 {
                tilesWon += 1
                strongestWin = max(strongestWin, margin)
            } else if index != 0 {
                strongestLose = max(strongestLose, margin)
            }
        }
        if strongestLose == -Double.greatestFiniteMagnitude {
            strongestLose = 0
        }
        let weights = weightStats(
            plane: index,
            map: focusMap,
            width: 32,
            height: 32
        )
        let source = sourceRegisteredGains(index: index, frames: frames)
        let reason: String?
        if index == 0 {
            reason = nil
        } else if tilesWon == 0 {
            reason = zeroContributionReason(
                tilesWon: tilesWon,
                strongestLosingMargin: strongestLose,
                policy: policy
            )
        } else {
            reason = nil
        }
        return ProductCameraFusionEffectivenessPlane(
            planeIndex: index,
            role: frame.role.rawValue,
            captureID: frame.captureID,
            classification: frame.classification.rawValue,
            adaptiveReasons: frame.classificationReasons,
            adaptiveContiguousProductGain: contiguousGain(from: frame.classificationReasons),
            translationWorkingX: transform?.translationWorkingX ?? 0,
            translationWorkingY: transform?.translationWorkingY ?? 0,
            sourceGainPercent: source.source,
            registeredGainPercent: source.registered,
            resampleLossPercent: source.loss,
            subjectTilesEvaluated: evaluated,
            tilesWon: tilesWon,
            subjectPixelsWon: tilesWon,
            strongestWinningMargin: strongestWin,
            strongestLosingMargin: strongestLose,
            hardOwnershipPercent: contributed.indices.contains(index) ? contributed[index] : 0,
            featheredContributionPercent: weights.mean * 100,
            contributedSubjectPercent: contributed.indices.contains(index) ? contributed[index] : 0,
            zeroContributionReason: reason
        )
    }

    private struct RegionSeed {
        var plane: Int
        var x: Int
        var y: Int
        var width: Int
        var height: Int
        var reason: String
    }

    private static func selectRegions(
        frames: [ProductCameraBracketFrameRecord],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        width: Int,
        height: Int,
        policy: ProductCameraFusionPolicy
    ) -> [RegionSeed] {
        var seeds: [RegionSeed] = []
        if let baseline = frames.first?.metrics {
            for frame in frames.dropFirst() {
                guard let metrics = frame.metrics else { continue }
                let improved = improvedAdaptiveTiles(candidate: metrics, baseline: baseline)
                if let group = largestImprovedRect(flags: improved, grid: metrics.tileGrid, width: width, height: height) {
                    let plane = frames.firstIndex(where: { $0.captureID == frame.captureID }) ?? 1
                    seeds.append(
                        RegionSeed(
                            plane: plane,
                            x: group.x,
                            y: group.y,
                            width: group.width,
                            height: group.height,
                            reason: "adaptiveComplement"
                        )
                    )
                }
            }
        }
        let grid = max(focusMap.grid, 1)
        let cellW = max(1, width / grid)
        let cellH = max(1, height / grid)
        var bestMargin = -1.0
        var bestCell = -1
        var worstMargin = 1.0
        var worstCell = -1
        let baseline = planeScores.first ?? []
        for cell in 0..<min(focusMap.productMask.count, baseline.count) where focusMap.productMask[cell] {
            let winner = focusMap.planeIndex.indices.contains(cell) ? focusMap.planeIndex[cell] : 0
            if winner != 0, planeScores.indices.contains(winner) {
                let margin = (planeScores[winner].indices.contains(cell) ? planeScores[winner][cell] : 0) - baseline[cell]
                if margin > bestMargin {
                    bestMargin = margin
                    bestCell = cell
                }
            } else {
                var strongest = 0.0
                for plane in 1..<planeScores.count {
                    let alt = planeScores[plane].indices.contains(cell) ? planeScores[plane][cell] : 0
                    strongest = max(strongest, alt - baseline[cell])
                }
                if strongest < worstMargin {
                    worstMargin = strongest
                    worstCell = cell
                }
            }
        }
        if bestCell >= 0 {
            seeds.append(cellSeed(bestCell, grid: grid, cellW: cellW, cellH: cellH, plane: focusMap.planeIndex[bestCell], reason: "focusMapWin"))
        }
        if worstCell >= 0 {
            seeds.append(cellSeed(worstCell, grid: grid, cellW: cellW, cellH: cellH, plane: 1, reason: "focusMapLoss"))
        }
        var unique = [RegionSeed]()
        for seed in seeds {
            if unique.contains(where: { overlap($0, seed) > 0.55 }) { continue }
            unique.append(seed)
            if unique.count >= maxRegions { break }
        }
        if unique.isEmpty {
            unique.append(
                RegionSeed(
                    plane: 1,
                    x: width / 4,
                    y: height / 4,
                    width: max(8, width / 4),
                    height: max(8, height / 4),
                    reason: "subjectCenter"
                )
            )
        }
        _ = policy
        return unique
    }

    private static func cellSeed(
        _ cell: Int,
        grid: Int,
        cellW: Int,
        cellH: Int,
        plane: Int,
        reason: String
    ) -> RegionSeed {
        let row = cell / grid
        let col = cell % grid
        return RegionSeed(
            plane: max(1, plane),
            x: col * cellW,
            y: row * cellH,
            width: cellW,
            height: cellH,
            reason: reason
        )
    }

    private static func measureRegion(
        seed: RegionSeed,
        index: Int,
        sequenceID: UUID?,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        bestPixels: [UInt8],
        fusedPixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> ProductCameraFusionRegionLineage {
        let rect = CGRect(x: seed.x, y: seed.y, width: seed.width, height: seed.height)
        let clamped = clamp(rect, width: width, height: height)
        let bestCrop = cropPixels(bestPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: clamped)
        let fusedCrop = cropPixels(fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: clamped)
        let plane = min(max(seed.plane, 1), max(frames.count - 1, 1))
        let frame = frames.indices.contains(plane) ? frames[plane] : frames[0]
        let transform = transforms[frame.captureID] ?? .identity(proxyWidth: width, proxyHeight: height)
        let source = sourceCrop(
            sequenceID: sequenceID,
            frame: frame,
            rect: clamped,
            destWidth: width,
            destHeight: height
        )
        let registered = registeredCrop(
            sequenceID: sequenceID,
            frame: frame,
            transform: transform,
            rect: clamped,
            destWidth: width,
            destHeight: height
        ) ?? source ?? bestCrop
        let sourceSharp = source.map(sharpness) ?? sourceRegionSharpness(
            frame: frame,
            rect: clamped,
            destWidth: width,
            destHeight: height
        )
        let baselineSharp = sharpness(bestCrop)
        let registeredSharp = sharpness(registered)
        let hardSharp = registeredSharp
        let fusedSharp = sharpness(fusedCrop)
        let sourceGain = percent(sourceSharp - baselineSharp, base: baselineSharp)
        let registeredGain = percent(registeredSharp - baselineSharp, base: baselineSharp)
        let weights = weightStats(plane: plane, map: focusMap, width: width, height: height, rect: clamped)
        let cell = focusCell(x: Int(clamped.midX), y: Int(clamped.midY), width: width, height: height, grid: focusMap.grid)
        var scores: [Double] = []
        for planeScoresRow in planeScores {
            scores.append(planeScoresRow.indices.contains(cell) ? planeScoresRow[cell] : 0)
        }
        let winner = focusMap.planeIndex.indices.contains(cell) ? focusMap.planeIndex[cell] : 0
        let baseScore = scores.first ?? 0
        let altScore = scores.indices.contains(plane) ? scores[plane] : 0
        let nearby = nearbyAlignment(
            bestCrop: bestCrop,
            registered: registered
        )
        testingLastAllocatedBytes += bestCrop.pixels.count + fusedCrop.pixels.count + registered.pixels.count
            + (source?.pixels.count ?? 0)
        return ProductCameraFusionRegionLineage(
            regionID: String(format: "region-%02d", index),
            x: Int(clamped.minX.rounded()),
            y: Int(clamped.minY.rounded()),
            width: Int(clamped.width.rounded()),
            height: Int(clamped.height.rounded()),
            space: ProductCameraFusionWorkingSpace.name,
            subjectCoverage: weights.subjectCoverage,
            baselineSharpness: baselineSharp,
            alternateSharpness: sourceSharp,
            sourceGainPercent: sourceGain,
            registeredSharpness: registeredSharp,
            registeredGainPercent: registeredGain,
            resampleLossPercent: sourceGain - registeredGain,
            sourceWinningPlane: plane,
            captureID: frame.captureID,
            role: frame.role.rawValue,
            translationWorkingX: transform.translationWorkingX,
            translationWorkingY: transform.translationWorkingY,
            residualBefore: transform.residualBefore,
            residualAfter: transform.residualAfter,
            registrationConfidence: transform.confidence,
            focusScores: scores,
            focusMapWinner: winner,
            winningMargin: altScore - baseScore,
            hardOwnershipPercent: winner == plane ? 100 : 0,
            featheredContributionPercent: weights.mean * 100,
            minAlternateWeight: weights.min,
            meanAlternateWeight: weights.mean,
            maxAlternateWeight: weights.max,
            weightBins: weights.bins,
            bestFinalSharpness: baselineSharp,
            registeredAlternateSharpness: registeredSharp,
            hardReplaceSharpness: hardSharp,
            fusedFinalSharpness: fusedSharp,
            finalGainPercent: percent(fusedSharp - baselineSharp, base: baselineSharp),
            nearbyBetterOffsetX: nearby.x,
            nearbyBetterOffsetY: nearby.y,
            nearbyResidualImprovement: nearby.improvement,
            reason: seed.reason
        )
    }

    // MARK: - Sharpness / crops

    private struct PixelBuffer {
        var pixels: [UInt8]
        var width: Int
        var height: Int
        var bytesPerRow: Int
    }

    private static func cropPixels(
        _ pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        rect: CGRect
    ) -> PixelBuffer {
        let crop = clamp(rect, width: width, height: height)
        let cw = max(1, Int(crop.width.rounded()))
        let ch = max(1, Int(crop.height.rounded()))
        let x0 = Int(crop.minX.rounded())
        let y0 = Int(crop.minY.rounded())
        var out = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch {
            for x in 0..<cw {
                let sx = min(width - 1, x0 + x)
                let sy = min(height - 1, y0 + y)
                let si = sy * bytesPerRow + sx * 4
                let di = (y * cw + x) * 4
                guard si + 2 < pixels.count else { continue }
                out[di] = pixels[si]
                out[di + 1] = pixels[si + 1]
                out[di + 2] = pixels[si + 2]
                out[di + 3] = 255
            }
        }
        return PixelBuffer(pixels: out, width: cw, height: ch, bytesPerRow: cw * 4)
    }

    private static func sourceWorkingImage(
        sequenceID: UUID?,
        frame: ProductCameraBracketFrameRecord,
        registered: Bool
    ) -> CanonicalFusionWorkingImage? {
        if registered, let injected = testingRegisteredImages[frame.captureID] {
            return injected
        }
        if let injected = testingSourceImages[frame.captureID] {
            return injected
        }
        if let sequenceID,
           let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frame.role),
           let decoded = ProductCameraFusionCanonicalWorking.decode(from: data, maxLongEdge: proxyMaxLongEdge) {
            return decoded
        }
        return nil
    }

    private static func sourceCrop(
        sequenceID: UUID?,
        frame: ProductCameraBracketFrameRecord,
        rect: CGRect,
        destWidth: Int,
        destHeight: Int
    ) -> PixelBuffer? {
        guard let working = sourceWorkingImage(sequenceID: sequenceID, frame: frame, registered: false) else {
            return nil
        }
        return sampleWorking(
            working: working,
            transform: .identity(proxyWidth: destWidth, proxyHeight: destHeight),
            rect: rect,
            destWidth: destWidth,
            destHeight: destHeight
        )
    }

    private static func registeredCrop(
        sequenceID: UUID?,
        frame: ProductCameraBracketFrameRecord,
        transform: ProductCameraFusionTransform,
        rect: CGRect,
        destWidth: Int,
        destHeight: Int
    ) -> PixelBuffer? {
        guard let working = sourceWorkingImage(sequenceID: sequenceID, frame: frame, registered: true) else {
            return nil
        }
        return sampleWorking(
            working: working,
            transform: transform,
            rect: rect,
            destWidth: destWidth,
            destHeight: destHeight
        )
    }

    private static func sampleWorking(
        working: CanonicalFusionWorkingImage,
        transform: ProductCameraFusionTransform,
        rect: CGRect,
        destWidth: Int,
        destHeight: Int
    ) -> PixelBuffer {
        let sx = destWidth > 0 ? Double(working.width) / Double(destWidth) : 1
        let sy = destHeight > 0 ? Double(working.height) / Double(destHeight) : 1
        let tx = transform.resolved(toWidth: destWidth, height: destHeight)
        let cw = max(1, Int(rect.width.rounded()))
        let ch = max(1, Int(rect.height.rounded()))
        var out = [UInt8](repeating: 0, count: cw * ch * 4)
        for y in 0..<ch {
            for x in 0..<cw {
                let rx = rect.minX + Double(x)
                let ry = rect.minY + Double(y)
                let mapped = tx.candidatePixel(referenceX: rx, referenceY: ry)
                let sxPix = Int((mapped.0 * sx).rounded())
                let syPix = Int((mapped.1 * sy).rounded())
                guard sxPix >= 0, syPix >= 0, sxPix < working.width, syPix < working.height else { continue }
                let si = syPix * working.bytesPerRow + sxPix * 4
                let di = (y * cw + x) * 4
                out[di] = working.pixels[si]
                out[di + 1] = working.pixels[si + 1]
                out[di + 2] = working.pixels[si + 2]
                out[di + 3] = 255
            }
        }
        return PixelBuffer(pixels: out, width: cw, height: ch, bytesPerRow: cw * 4)
    }

    private static func sourceRegionSharpness(
        frame: ProductCameraBracketFrameRecord,
        rect: CGRect,
        destWidth: Int,
        destHeight: Int
    ) -> Double {
        guard let metrics = frame.metrics, metrics.tileGrid > 0, metrics.tileMap.isEmpty == false else {
            return 0
        }
        let grid = metrics.tileGrid
        let col0 = min(grid - 1, max(0, Int(rect.minX / Double(max(destWidth, 1)) * Double(grid))))
        let row0 = min(grid - 1, max(0, Int(rect.minY / Double(max(destHeight, 1)) * Double(grid))))
        let col1 = min(grid - 1, max(col0, Int((rect.maxX - 1) / Double(max(destWidth, 1)) * Double(grid))))
        let row1 = min(grid - 1, max(row0, Int((rect.maxY - 1) / Double(max(destHeight, 1)) * Double(grid))))
        var sum = 0.0
        var count = 0
        for row in row0...row1 {
            for col in col0...col1 {
                let i = row * grid + col
                if metrics.tileMap.indices.contains(i) {
                    sum += metrics.tileMap[i]
                    count += 1
                }
            }
        }
        return count > 0 ? sum / Double(count) : 0
    }

    private static func sharpness(_ buffer: PixelBuffer) -> Double {
        var luma = [Double](repeating: 0, count: buffer.width * buffer.height)
        for y in 0..<buffer.height {
            for x in 0..<buffer.width {
                let i = y * buffer.bytesPerRow + x * 4
                luma[y * buffer.width + x] =
                    (0.2126 * Double(buffer.pixels[i])
                     + 0.7152 * Double(buffer.pixels[i + 1])
                     + 0.0722 * Double(buffer.pixels[i + 2])) / 255.0
            }
        }
        let raster = CaptureSharpnessKernel.Raster(
            originalPixelWidth: buffer.width,
            originalPixelHeight: buffer.height,
            width: buffer.width,
            height: buffer.height,
            luminance: luma
        )
        return CaptureSharpnessKernel.blurScore(
            raster: raster,
            region: CGRect(x: 0, y: 0, width: buffer.width, height: buffer.height)
        )
    }

    private static func nearbyAlignment(
        bestCrop: PixelBuffer,
        registered: PixelBuffer
    ) -> (x: Double?, y: Double?, improvement: Double?) {
        func residual(_ a: PixelBuffer, _ b: PixelBuffer, dx: Int, dy: Int) -> Double {
            var sum = 0.0
            var count = 0
            for y in 0..<min(a.height, b.height) {
                for x in 0..<min(a.width, b.width) {
                    let sx = min(b.width - 1, max(0, x + dx))
                    let sy = min(b.height - 1, max(0, y + dy))
                    let ai = y * a.bytesPerRow + x * 4
                    let bi = sy * b.bytesPerRow + sx * 4
                    let al = Double(a.pixels[ai]) * 0.2126 + Double(a.pixels[ai + 1]) * 0.7152 + Double(a.pixels[ai + 2]) * 0.0722
                    let bl = Double(b.pixels[bi]) * 0.2126 + Double(b.pixels[bi + 1]) * 0.7152 + Double(b.pixels[bi + 2]) * 0.0722
                    sum += abs(al - bl)
                    count += 1
                }
            }
            return count > 0 ? sum / Double(count) : 255
        }
        let accepted = residual(bestCrop, registered, dx: 0, dy: 0)
        var best = accepted
        var bestX = 0
        var bestY = 0
        for dy in -3...3 {
            for dx in -3...3 where !(dx == 0 && dy == 0) {
                let value = residual(bestCrop, registered, dx: dx, dy: dy)
                if value + 1.5 < best {
                    best = value
                    bestX = dx
                    bestY = dy
                }
            }
        }
        guard best + 1.5 < accepted else { return (nil, nil, nil) }
        return (Double(bestX), Double(bestY), accepted - best)
    }

    // MARK: - Maps / write

    private static func writeRegionCrops(
        sequenceID: UUID,
        lineage: ProductCameraFusionRegionLineage,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        bestPixels: [UInt8],
        fusedPixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) {
        let rect = CGRect(x: lineage.x, y: lineage.y, width: lineage.width, height: lineage.height)
        let best = cropPixels(bestPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let fused = cropPixels(fusedPixels, width: width, height: height, bytesPerRow: bytesPerRow, rect: rect)
        let plane = frames.firstIndex(where: { $0.captureID == lineage.captureID }) ?? lineage.sourceWinningPlane
        let frame = frames.indices.contains(plane) ? frames[plane] : nil
        let transform = frame.flatMap { transforms[$0.captureID] }
        let registered = frame.flatMap {
            registeredCrop(
                sequenceID: sequenceID,
                frame: $0,
                transform: transform ?? .identity(proxyWidth: width, proxyHeight: height),
                rect: rect,
                destWidth: width,
                destHeight: height
            )
        }
        func jpeg(_ buffer: PixelBuffer) -> Data? {
            ProductCameraFusionQualityEvaluator.cropJPEG(
                pixels: buffer.pixels,
                width: buffer.width,
                height: buffer.height,
                bytesPerRow: buffer.bytesPerRow,
                rect: CGRect(x: 0, y: 0, width: buffer.width, height: buffer.height)
            )
        }
        try? ProductCameraFusionStore.writeEffectivenessFile(
            sequenceID: sequenceID,
            name: "\(lineage.regionID)-best.jpg",
            data: jpeg(best) ?? Data()
        )
        if let frame, let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frame.role),
           let source = ProductCameraFusionCanonicalWorking.decode(from: data, maxLongEdge: proxyMaxLongEdge) {
            let sourceRect = CGRect(
                x: rect.minX * Double(source.width) / Double(max(width, 1)),
                y: rect.minY * Double(source.height) / Double(max(height, 1)),
                width: rect.width * Double(source.width) / Double(max(width, 1)),
                height: rect.height * Double(source.height) / Double(max(height, 1))
            )
            if let crop = ProductCameraFusionQualityEvaluator.cropJPEG(
                pixels: source.pixels,
                width: source.width,
                height: source.height,
                bytesPerRow: source.bytesPerRow,
                rect: sourceRect
            ) {
                try? ProductCameraFusionStore.writeEffectivenessFile(
                    sequenceID: sequenceID,
                    name: "\(lineage.regionID)-source-plane.jpg",
                    data: crop
                )
            }
        }
        if let registered, let data = jpeg(registered) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "\(lineage.regionID)-registered-plane.jpg",
                data: data
            )
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "\(lineage.regionID)-hard-replace.jpg",
                data: data
            )
        }
        if let data = jpeg(fused) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "\(lineage.regionID)-final-blend.jpg",
                data: data
            )
        }
        let meta: [String: Any] = [
            "regionID": lineage.regionID,
            "reason": lineage.reason,
            "plane": lineage.sourceWinningPlane,
            "role": lineage.role,
            "captureID": lineage.captureID?.uuidString ?? "",
            "space": lineage.space,
            "rect": [
                "x": lineage.x,
                "y": lineage.y,
                "width": lineage.width,
                "height": lineage.height
            ],
            "sourceGainPercent": lineage.sourceGainPercent,
            "registeredGainPercent": lineage.registeredGainPercent,
            "resampleLossPercent": lineage.resampleLossPercent,
            "finalGainPercent": lineage.finalGainPercent,
            "focusMapWinner": lineage.focusMapWinner
        ]
        if let data = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "\(lineage.regionID).json",
                data: data
            )
        }
    }

    private static func writeMaps(
        sequenceID: UUID,
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        width: Int,
        height: Int
    ) {
        let size = ProductCameraFusionRenderer.workingSize(width: width, height: height, maxLongEdge: mapLongEdge)
        if let image = scoreMapImage(map: focusMap, planeScores: planeScores, width: size.0, height: size.1),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "focus-score-map.png",
                data: png
            )
        }
        if let image = weightMapImage(map: focusMap, width: size.0, height: size.1),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: "blend-weight-map.png",
                data: png
            )
        }
    }

    static func scoreMapImage(
        map: ProductCameraFocusMap,
        planeScores: [[Double]],
        width: Int,
        height: Int
    ) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colors: [(UInt8, UInt8, UInt8)] = [
            (70, 70, 80),
            (40, 200, 90),
            (255, 190, 70),
            (230, 90, 160)
        ]
        let baseline = planeScores.first ?? []
        let grid = max(map.grid, 1)
        for y in 0..<height {
            for x in 0..<width {
                let cell = min(map.planeIndex.count - 1, (y * grid / max(height, 1)) * grid + (x * grid / max(width, 1)))
                let winner = map.planeIndex.indices.contains(cell) ? map.planeIndex[cell] : 0
                let base = baseline.indices.contains(cell) ? baseline[cell] : 0
                let winScore: Double
                if planeScores.indices.contains(winner), planeScores[winner].indices.contains(cell) {
                    winScore = planeScores[winner][cell]
                } else {
                    winScore = 0
                }
                let margin = max(0, min(1, (winScore - base + 0.05) / 0.20))
                var color = colors[min(winner, colors.count - 1)]
                if map.productMask.indices.contains(cell), !map.productMask[cell] {
                    color = (28, 28, 32)
                }
                let i = y * bytesPerRow + x * 4
                pixels[i] = UInt8(Double(color.0) * (0.45 + 0.55 * margin))
                pixels[i + 1] = UInt8(Double(color.1) * (0.45 + 0.55 * margin))
                pixels[i + 2] = UInt8(Double(color.2) * (0.45 + 0.55 * margin))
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

    static func weightMapImage(map: ProductCameraFocusMap, width: Int, height: Int) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                var weight = 0.0
                for plane in 1..<max(map.planeCount, 1) {
                    weight = max(
                        weight,
                        ProductCameraFocusMapBuilder.weight(
                            plane: plane, x: x, y: y, width: width, height: height, map: map
                        )
                    )
                }
                let v = UInt8(min(255, (weight * 255).rounded()))
                let i = y * bytesPerRow + x * 4
                pixels[i] = v
                pixels[i + 1] = v
                pixels[i + 2] = UInt8(min(255, Int(v) + 20))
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

    // MARK: - Helpers

    private static func weightStats(
        plane: Int,
        map: ProductCameraFocusMap,
        width: Int,
        height: Int,
        rect: CGRect? = nil
    ) -> (min: Double, mean: Double, max: Double, bins: [Int], subjectCoverage: Double) {
        let area = rect ?? CGRect(x: 0, y: 0, width: width, height: height)
        var minW = 1.0
        var maxW = 0.0
        var sum = 0.0
        var count = 0
        var subject = 0
        var bins = [0, 0, 0, 0, 0]
        let x0 = max(0, Int(area.minX.rounded()))
        let y0 = max(0, Int(area.minY.rounded()))
        let x1 = min(width, Int(area.maxX.rounded()))
        let y1 = min(height, Int(area.maxY.rounded()))
        let step = max(1, min(x1 - x0, y1 - y0) / 16)
        for y in stride(from: y0, to: max(y0 + 1, y1), by: step) {
            for x in stride(from: x0, to: max(x0 + 1, x1), by: step) {
                let w = ProductCameraFocusMapBuilder.weight(
                    plane: plane, x: x, y: y, width: width, height: height, map: map
                )
                minW = min(minW, w)
                maxW = max(maxW, w)
                sum += w
                count += 1
                if w <= 0 { bins[0] += 1 }
                else if w < 0.25 { bins[1] += 1 }
                else if w < 0.50 { bins[2] += 1 }
                else if w < 0.75 { bins[3] += 1 }
                else { bins[4] += 1 }
                if map.hasSubjectRaster {
                    if map.sampleSubjectAlpha(x: x, y: y, width: width, height: height) > 0.5 { subject += 1 }
                } else {
                    subject += 1
                }
            }
        }
        return (
            min: count > 0 ? minW : 0,
            mean: count > 0 ? sum / Double(count) : 0,
            max: maxW,
            bins: bins,
            subjectCoverage: count > 0 ? Double(subject) / Double(count) : 0
        )
    }

    private static func applyMeasuredGains(
        planes: inout [ProductCameraFusionEffectivenessPlane],
        regions: [ProductCameraFusionRegionLineage]
    ) {
        for index in planes.indices {
            let owned = regions.filter { $0.sourceWinningPlane == planes[index].planeIndex }
            guard let best = owned.max(by: { $0.sourceGainPercent < $1.sourceGainPercent }) else { continue }
            planes[index].sourceGainPercent = best.sourceGainPercent
            planes[index].registeredGainPercent = best.registeredGainPercent
            planes[index].resampleLossPercent = best.resampleLossPercent
        }
    }

    private static func sourceRegisteredGains(
        index: Int,
        frames: [ProductCameraBracketFrameRecord]
    ) -> (source: Double?, registered: Double?, loss: Double?) {
        guard index > 0,
              let baseline = frames.first?.metrics,
              frames.indices.contains(index),
              let metrics = frames[index].metrics
        else { return (nil, nil, nil) }
        let improved = improvedAdaptiveTiles(candidate: metrics, baseline: baseline)
        var source = 0.0
        var count = 0
        for i in 0..<min(metrics.tileMap.count, baseline.tileMap.count) where improved.indices.contains(i) && improved[i] {
            source += percent(metrics.tileMap[i] - baseline.tileMap[i], base: baseline.tileMap[i])
            count += 1
        }
        let sourceGain = count > 0 ? source / Double(count) : nil
        return (sourceGain, sourceGain, 0)
    }

    private static func improvedAdaptiveTiles(
        candidate: ProductCameraBracketFrameMetrics,
        baseline: ProductCameraBracketFrameMetrics
    ) -> [Bool] {
        let count = min(candidate.tileMap.count, baseline.tileMap.count)
        var flags = [Bool](repeating: false, count: count)
        for i in 0..<count {
            flags[i] = (candidate.tileMap[i] - baseline.tileMap[i]) >= ProductCameraBracketAnalysisPolicy.v1.usefulTileImprovement
        }
        return flags
    }

    private static func largestImprovedRect(
        flags: [Bool],
        grid: Int,
        width: Int,
        height: Int
    ) -> (x: Int, y: Int, width: Int, height: Int)? {
        var minC = grid, minR = grid, maxC = -1, maxR = -1
        for i in 0..<flags.count where flags[i] {
            minC = min(minC, i % grid)
            maxC = max(maxC, i % grid)
            minR = min(minR, i / grid)
            maxR = max(maxR, i / grid)
        }
        guard maxC >= minC else { return nil }
        let cellW = max(1, width / max(grid, 1))
        let cellH = max(1, height / max(grid, 1))
        return (minC * cellW, minR * cellH, (maxC - minC + 1) * cellW, (maxR - minR + 1) * cellH)
    }

    private static func diagnose(
        planes: [ProductCameraFusionEffectivenessPlane],
        regions: [ProductCameraFusionRegionLineage],
        bias: ProductCameraFusionBaselineBiasAudit
    ) -> ProductCameraFusionLossStage {
        let complements = planes.filter { $0.planeIndex > 0 && $0.classification == ProductCameraBracketClassification.usefulComplement.rawValue }
        let zeroOwned = complements.filter { $0.tilesWon == 0 }
        let resample = regions.contains { $0.resampleLossPercent >= 8 && $0.sourceGainPercent > 4 }
        let precision = regions.contains { ($0.nearbyResidualImprovement ?? 0) > 4 }
        let feather = regions.contains {
            $0.focusMapWinner != 0 && $0.meanAlternateWeight < 0.35 && $0.hardReplaceSharpness > $0.bestFinalSharpness
        }
        let blend = regions.contains {
            $0.hardReplaceSharpness > $0.bestFinalSharpness + 0.01
                && $0.fusedFinalSharpness + 0.005 < $0.hardReplaceSharpness
        }
        var hits: [ProductCameraFusionLossStage] = []
        if resample { hits.append(.registrationResampleLoss) }
        if precision { hits.append(.registrationPrecisionRisk) }
        if !zeroOwned.isEmpty {
            if bias.cellsSuppressedByEpsilon + bias.cellsSuppressedByIslands > 0 {
                hits.append(.baselineBias)
            }
            let analysisOnly = zeroOwned.contains {
                ($0.adaptiveContiguousProductGain ?? 0) >= 4 && $0.strongestLosingMargin > -0.12
            }
            hits.append(analysisOnly ? .analysisMismatch : .focusMapSuppression)
        }
        if feather { hits.append(.featherDilution) }
        if blend { hits.append(.blendRegression) }
        if hits.isEmpty {
            if complements.allSatisfy({ ($0.sourceGainPercent ?? 0) <= 1 }) {
                return .noRealComplementaryGain
            }
            return .none
        }
        return hits.count == 1 ? hits[0] : .mixed
    }

    private static func logPlaneEffectiveness(_ planes: [ProductCameraFusionEffectivenessPlane]) {
        for plane in planes where plane.planeIndex > 0 {
            ProductCameraFoundationTelemetry.logFusion(
                "FOCUS_PLANE_EFFECTIVENESS",
                "role=\(plane.role) capture=\(plane.captureID.uuidString) adaptive=\(plane.classification) contiguous=\(plane.adaptiveContiguousProductGain.map(String.init) ?? "nil") tilesEvaluated=\(plane.subjectTilesEvaluated) tilesWon=\(plane.tilesWon) subjectPixelsWon=\(plane.subjectPixelsWon) winMargin=\(String(format: "%.4f", plane.strongestWinningMargin)) loseMargin=\(String(format: "%.4f", plane.strongestLosingMargin)) zeroReason=\(plane.zeroContributionReason ?? "none")"
            )
        }
    }

    private static func emptyReport(
        cancelled: Bool,
        inventory: [ProductCameraFusionSharpnessStage],
        computeMs: Int = 0
    ) -> ProductCameraFusionEffectivenessReport {
        ProductCameraFusionEffectivenessReport(
            planes: [],
            regions: [],
            baselineBias: ProductCameraFusionBaselineBiasAudit(
                epsilon: ProductCameraFusionPolicy.current.weakAdvantageEpsilon,
                minIslandCellsProduct: ProductCameraFusionPolicy.current.minIslandCellsProduct,
                productionAlternateCells: 0,
                alternateCellsWithoutEpsilon: 0,
                alternateCellsWithoutIslands: 0,
                alternateCellsWithoutBoth: 0,
                cellsSuppressedByEpsilon: 0,
                cellsSuppressedByIslands: 0
            ),
            sharpnessInventory: inventory,
            strongestSuccessfulRegion: nil,
            strongestFailedRegion: nil,
            diagnosedLossStage: .none,
            resultOfRecordUnchanged: true,
            cancelled: cancelled,
            computeMs: computeMs
        )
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

    private static func percent(_ delta: Double, base: Double) -> Double {
        let denom = max(abs(base), 1e-6)
        return delta / denom * 100
    }

    private static func clamp(_ rect: CGRect, width: Int, height: Int) -> CGRect {
        let x = min(Double(width - 1), max(0, rect.minX))
        let y = min(Double(height - 1), max(0, rect.minY))
        return CGRect(
            x: x,
            y: y,
            width: min(Double(width) - x, max(1, rect.width)),
            height: min(Double(height) - y, max(1, rect.height))
        )
    }

    private static func focusCell(x: Int, y: Int, width: Int, height: Int, grid: Int) -> Int {
        let g = max(grid, 1)
        let col = min(g - 1, max(0, x * g / max(width, 1)))
        let row = min(g - 1, max(0, y * g / max(height, 1)))
        return row * g + col
    }

    private static func overlap(_ a: RegionSeed, _ b: RegionSeed) -> Double {
        let ar = CGRect(x: a.x, y: a.y, width: a.width, height: a.height)
        let br = CGRect(x: b.x, y: b.y, width: b.width, height: b.height)
        let inter = ar.intersection(br)
        guard !inter.isNull else { return 0 }
        return (inter.width * inter.height) / max(1, ar.width * ar.height)
    }
}
#endif
