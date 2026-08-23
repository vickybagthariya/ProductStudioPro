#if DEBUG
import CoreGraphics
import Foundation

/// Gate 3B.7 DEBUG Adaptive-informed subject-eligibility A/B.
/// Control Fusion mask / epsilon / grid / order / registration stay untouched.
enum ProductCameraFusionSubjectMaskABVerdict: String, Equatable, Sendable, Codable {
    case adaptiveMaskClearlyHelpful
    case adaptiveMaskSomeImprovement
    case adaptiveMaskEquivalent
    case adaptiveMaskBackgroundLeak
    case adaptiveMaskQualityRegression
    case adaptiveMaskInconclusive
}

struct ProductCameraFusionSubjectMaskABCell: Equatable, Sendable, Codable {
    var cell: Int
    var planeIndex: Int
    var role: String
    var adaptiveTileID: Int
    var adaptiveDelta: Double
    var contiguousGroupSize: Int
    var distanceToControlMask: Int
    var touchesControlMask: Bool
    var isolated: Bool
    var nearImageBackground: Bool
    var admittedConnected: Bool
    var admittedAllQualified: Bool
}

struct ProductCameraFusionSubjectMaskABPlane: Equatable, Sendable, Codable {
    var planeIndex: Int
    var role: String
    var captureID: UUID
    var adaptiveWinningTiles: Int
    var controlMaskedOutMappedCells: Int
    var experimentalCellsAdmitted: Int
    var experimentalCellsAdmittedAllQualified: Int
    var controlOwnershipPercent: Double
    var experimentalOwnershipPercent: Double
    var allQualifiedOwnershipPercent: Double
    var controlCellsWon: Int
    var experimentalCellsWon: Int
}

struct ProductCameraFusionSubjectMaskABQualityView: Equatable, Sendable, Codable {
    var sharpnessGainPercent: Double?
    var improvedSubjectPercent: Double
    var worsenedSubjectPercent: Double
    var unchangedSubjectPercent: Double
    var improvedTiles: Int
    var worsenedTiles: Int
    var strongestLocalGainPercent: Double?
    var strongestLocalRegressionPercent: Double?
    var backgroundChangedPercent: Double
    var significantBackgroundChangedPercent: Double
    var ghosting: Double
    var halo: Double
    var seam: Double
    var registrationRisk: Bool
    var qualityClass: String
    var decisionReason: String
    var artifactsFlagged: [String]
}

struct ProductCameraFusionSubjectMaskABAddedQuality: Equatable, Sendable, Codable {
    var cellCount: Int
    var sharpnessGainPercent: Double?
    var improvedPercent: Double
    var worsenedPercent: Double
    var meanLumaDifference: Double
    var backgroundLike: Bool
    var ghosting: Double
    var halo: Double
    var seam: Double
    var visuallyConnectsToProduct: Bool
}

struct ProductCameraFusionSubjectMaskABTimings: Equatable, Sendable, Codable {
    var computeMs: Int = 0
    var experimentalFocusMapMs: Int = 0
    var experimentalRenderMs: Int = 0
    var qualityMs: Int = 0
    var artifactMs: Int = 0
    var totalMs: Int = 0
}

struct ProductCameraFusionSubjectMaskABMemory: Equatable, Sendable, Codable {
    var beginResidentMB: Double?
    var peakResidentMB: Double?
    var afterResidentMB: Double?
}

struct ProductCameraFusionSubjectMaskABReport: Equatable, Sendable, Codable {
    var controlMaskSource: String
    var controlCoveragePercent: Double
    var experimentalCoveragePercent: Double
    var allQualifiedCoveragePercent: Double
    var addedCoveragePercent: Double
    var addedCellCount: Int
    var addedAdaptiveTiles: Int
    var disconnectedAdditions: Int
    var nearBoundaryAdditions: Int
    var farBackgroundAdditions: Int
    var connectDistanceCells: Int
    var planes: [ProductCameraFusionSubjectMaskABPlane]
    var fartherOwnershipControl: Double
    var fartherOwnershipExperimental: Double
    var fartherOwnershipAllQualified: Double
    var fartherRecovered: Bool
    var originalMaskQuality: ProductCameraFusionSubjectMaskABQualityView?
    var expandedMaskQuality: ProductCameraFusionSubjectMaskABQualityView?
    var addedRegionQuality: ProductCameraFusionSubjectMaskABAddedQuality?
    var verdict: ProductCameraFusionSubjectMaskABVerdict
    var resultOfRecordUnchanged: Bool
    var cancelled: Bool
    var incomplete: Bool
    var visionReused: Bool
    var timings: ProductCameraFusionSubjectMaskABTimings
    var memory: ProductCameraFusionSubjectMaskABMemory
}

/// Adaptive-informed eligibility: Control mask ∪ qualified Adaptive winning fine cells.
enum ProductCameraFusionSubjectMaskAB {
    static let folderName = "mask-ab"
    static let connectDistanceCells = 1
    static let farBackgroundDistance = 3
    static let adaptiveGrid = ProductCameraBracketAnalysisPolicy.v1.tileGrid
    static let usefulTileImprovement = ProductCameraBracketAnalysisPolicy.v1.usefulTileImprovement
    static let usefulContiguousTileCount = ProductCameraBracketAnalysisPolicy.v1.usefulContiguousTileCount
    nonisolated(unsafe) static var testingFailArtifacts = false

    static func resetTestingHooks() {
        testingFailArtifacts = false
    }

    struct ComputeResult: Equatable {
        var report: ProductCameraFusionSubjectMaskABReport
        var connectedMask: [Bool]
        var allQualifiedMask: [Bool]
        var addedConnected: [Bool]
        var cells: [ProductCameraFusionSubjectMaskABCell]
        var experimentalMap: ProductCameraFocusMap
        var allQualifiedMap: ProductCameraFocusMap
    }

    static func compute(
        frames: [ProductCameraBracketFrameRecord],
        controlMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        tapPoint: CGPoint?,
        policy: ProductCameraFusionPolicy = .current,
        shouldContinue: () -> Bool = { true }
    ) -> ComputeResult {
        let started = ProcessInfo.processInfo.systemUptime
        let grid = max(controlMap.grid, 1)
        let cellCount = grid * grid
        let controlMask = normalizedMask(controlMap.productMask, count: cellCount)
        var connectedMask = controlMask
        var allQualifiedMask = controlMask
        var addedConnected = [Bool](repeating: false, count: cellCount)
        var addedAll = [Bool](repeating: false, count: cellCount)
        var cells: [ProductCameraFusionSubjectMaskABCell] = []
        var planeStats: [ProductCameraFusionSubjectMaskABPlane] = []

        ProductCameraFoundationTelemetry.logFusion(
            "SUBJECT_MASK_AB_BEGIN",
            "grid=\(grid) controlCoverage=\(String(format: "%.3f", coveragePercent(controlMask))) connectDistance=\(connectDistanceCells)"
        )

        let baselineMetrics = frames.first?.metrics
        for plane in 1..<frames.count {
            guard shouldContinue() else { break }
            let frame = frames[plane]
            guard frame.classification == .usefulComplement,
                  let metrics = frame.metrics,
                  let baseline = baselineMetrics
            else {
                planeStats.append(emptyPlane(frame: frame, plane: plane))
                continue
            }
            let wins = adaptiveWinningTiles(candidate: metrics, baseline: baseline)
            let adaptiveMask = ProductCameraBracketAnalyzer.productTileMask(
                grid: metrics.tileGrid,
                tapPoint: tapPoint,
                policy: .v1
            )
            let groups = contiguousGroups(flags: wins, grid: metrics.tileGrid)
            var admittedConnectedCount = 0
            var admittedAllCount = 0
            var maskedOut = 0
            var winningTileIDs: [Int] = []
            for tile in 0..<wins.count where wins[tile] {
                guard adaptiveMask.indices.contains(tile), adaptiveMask[tile] else { continue }
                guard groups[tile].size >= usefulContiguousTileCount else { continue }
                winningTileIDs.append(tile)
                let mapped = ProductCameraFusionAdaptiveAttribution.fusionCells(
                    forAdaptiveTile: tile,
                    adaptiveGrid: metrics.tileGrid,
                    fusionGrid: grid
                )
                let delta = tileDelta(candidate: metrics, baseline: baseline, tile: tile)
                for cell in mapped where cell >= 0 && cell < cellCount {
                    if controlMask[cell] { continue }
                    maskedOut += 1
                    let distance = chebyshevDistance(cell: cell, mask: controlMask, grid: grid)
                    let touches = distance <= 1
                    let nearBackground = isNearImageBackground(cell: cell, grid: grid)
                    let admitAll = true
                    let admitConnected = distance <= connectDistanceCells
                    if admitAll, !addedAll[cell] {
                        addedAll[cell] = true
                        allQualifiedMask[cell] = true
                        admittedAllCount += 1
                    }
                    if admitConnected, !addedConnected[cell] {
                        addedConnected[cell] = true
                        connectedMask[cell] = true
                        admittedConnectedCount += 1
                    }
                    cells.append(
                        ProductCameraFusionSubjectMaskABCell(
                            cell: cell,
                            planeIndex: plane,
                            role: frame.role.rawValue,
                            adaptiveTileID: tile,
                            adaptiveDelta: delta,
                            contiguousGroupSize: groups[tile].size,
                            distanceToControlMask: distance,
                            touchesControlMask: touches,
                            isolated: false,
                            nearImageBackground: nearBackground,
                            admittedConnected: admitConnected,
                            admittedAllQualified: admitAll
                        )
                    )
                }
            }
            planeStats.append(
                ProductCameraFusionSubjectMaskABPlane(
                    planeIndex: plane,
                    role: frame.role.rawValue,
                    captureID: frame.captureID,
                    adaptiveWinningTiles: winningTileIDs.count,
                    controlMaskedOutMappedCells: maskedOut,
                    experimentalCellsAdmitted: admittedConnectedCount,
                    experimentalCellsAdmittedAllQualified: admittedAllCount,
                    controlOwnershipPercent: 0,
                    experimentalOwnershipPercent: 0,
                    allQualifiedOwnershipPercent: 0,
                    controlCellsWon: 0,
                    experimentalCellsWon: 0
                )
            )
        }

        markIsolated(cells: &cells, added: addedAll, control: controlMask, grid: grid)

        let mapStarted = ProcessInfo.processInfo.systemUptime
        var experimentalMap = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: connectedMask,
            policy: policy
        )
        applyDerivedRaster(to: &experimentalMap, control: controlMap, extraCells: addedConnected)
        var allQualifiedMap = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: allQualifiedMask,
            policy: policy
        )
        applyDerivedRaster(to: &allQualifiedMap, control: controlMap, extraCells: addedAll)
        let experimentalFocusMapMs = max(
            0,
            Int(((ProcessInfo.processInfo.systemUptime - mapStarted) * 1000).rounded())
        )

        let controlContrib = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: controlMap)
        let experimentalContrib = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: experimentalMap)
        let allContrib = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: allQualifiedMap)
        for index in planeStats.indices {
            let plane = planeStats[index].planeIndex
            planeStats[index].controlOwnershipPercent = percent(controlContrib, plane: plane)
            planeStats[index].experimentalOwnershipPercent = percent(experimentalContrib, plane: plane)
            planeStats[index].allQualifiedOwnershipPercent = percent(allContrib, plane: plane)
            planeStats[index].controlCellsWon = wonCells(map: controlMap, plane: plane)
            planeStats[index].experimentalCellsWon = wonCells(map: experimentalMap, plane: plane)
            ProductCameraFoundationTelemetry.logFusion(
                "SUBJECT_MASK_AB_PLANE",
                "role=\(planeStats[index].role) adaptiveWins=\(planeStats[index].adaptiveWinningTiles) maskedOut=\(planeStats[index].controlMaskedOutMappedCells) admitted=\(planeStats[index].experimentalCellsAdmitted) controlOwn=\(String(format: "%.3f", planeStats[index].controlOwnershipPercent)) experimentalOwn=\(String(format: "%.3f", planeStats[index].experimentalOwnershipPercent))"
            )
        }

        let fartherIndex = frames.firstIndex(where: { $0.role == .fartherFocusPlane })
        let fartherControl = fartherIndex.map { percent(controlContrib, plane: $0) } ?? 0
        let fartherExperimental = fartherIndex.map { percent(experimentalContrib, plane: $0) } ?? 0
        let fartherAllQualified = fartherIndex.map { percent(allContrib, plane: $0) } ?? 0
        let addedCount = addedConnected.filter { $0 }.count
        let computeMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        var report = ProductCameraFusionSubjectMaskABReport(
            controlMaskSource: controlMap.subjectSource,
            controlCoveragePercent: coveragePercent(controlMask),
            experimentalCoveragePercent: coveragePercent(connectedMask),
            allQualifiedCoveragePercent: coveragePercent(allQualifiedMask),
            addedCoveragePercent: coveragePercent(addedConnected),
            addedCellCount: addedCount,
            addedAdaptiveTiles: Set(cells.filter(\.admittedConnected).map(\.adaptiveTileID)).count,
            disconnectedAdditions: disconnectedComponentCount(
                added: addedConnected,
                control: controlMask,
                grid: grid
            ),
            nearBoundaryAdditions: cells.filter { $0.admittedConnected && $0.touchesControlMask }.count,
            farBackgroundAdditions: cells.filter {
                $0.admittedConnected && $0.distanceToControlMask >= farBackgroundDistance
            }.count,
            connectDistanceCells: connectDistanceCells,
            planes: planeStats,
            fartherOwnershipControl: fartherControl,
            fartherOwnershipExperimental: fartherExperimental,
            fartherOwnershipAllQualified: fartherAllQualified,
            fartherRecovered: fartherExperimental > fartherControl + 0.05
                || fartherAllQualified > fartherControl + 0.05,
            originalMaskQuality: nil,
            expandedMaskQuality: nil,
            addedRegionQuality: nil,
            verdict: .adaptiveMaskInconclusive,
            resultOfRecordUnchanged: true,
            cancelled: !shouldContinue(),
            incomplete: false,
            visionReused: true,
            timings: ProductCameraFusionSubjectMaskABTimings(
                computeMs: computeMs,
                experimentalFocusMapMs: experimentalFocusMapMs
            ),
            memory: ProductCameraFusionSubjectMaskABMemory()
        )
        report.verdict = verdict(
            report: report,
            original: nil,
            expanded: nil,
            added: nil,
            experimentalHasContribution: complementContributes(experimentalMap)
        )
        return ComputeResult(
            report: report,
            connectedMask: connectedMask,
            allQualifiedMask: allQualifiedMask,
            addedConnected: addedConnected,
            cells: cells,
            experimentalMap: experimentalMap,
            allQualifiedMap: allQualifiedMap
        )
    }

    static func verdict(
        report: ProductCameraFusionSubjectMaskABReport,
        original: ProductCameraFusionSubjectMaskABQualityView?,
        expanded: ProductCameraFusionSubjectMaskABQualityView?,
        added: ProductCameraFusionSubjectMaskABAddedQuality?,
        experimentalHasContribution: Bool
    ) -> ProductCameraFusionSubjectMaskABVerdict {
        if report.cancelled || report.incomplete {
            return .adaptiveMaskInconclusive
        }
        let recovered = report.planes.contains {
            $0.experimentalOwnershipPercent > $0.controlOwnershipPercent + 0.05
        }
        if !recovered, !experimentalHasContribution {
            return .adaptiveMaskEquivalent
        }
        if let original {
            if original.qualityClass == ProductCameraFusionQualityClass.fusionRejectedSharpnessRegression.rawValue
                || original.worsenedSubjectPercent > max(original.improvedSubjectPercent, 8)
            {
                return .adaptiveMaskQualityRegression
            }
        }
        if expanded?.qualityClass == ProductCameraFusionQualityClass.fusionRejectedBackgroundChange.rawValue
            || added?.backgroundLike == true
        {
            return .adaptiveMaskBackgroundLeak
        }
        if let artifacts = expanded?.artifactsFlagged, artifacts.contains(where: {
            $0 == "ghosting" || $0 == "halo" || $0 == "tileSeams"
        }) {
            return .adaptiveMaskQualityRegression
        }
        if recovered,
           let original,
           original.worsenedSubjectPercent <= original.improvedSubjectPercent,
           added?.visuallyConnectsToProduct != false
        {
            let gain = original.sharpnessGainPercent ?? 0
            if gain >= ProductCameraFusionPolicy.current.minProductCoverageGain * 100,
               added?.backgroundLike != true
            {
                return .adaptiveMaskClearlyHelpful
            }
            return .adaptiveMaskSomeImprovement
        }
        if recovered {
            return .adaptiveMaskSomeImprovement
        }
        return .adaptiveMaskInconclusive
    }

    static func qualityView(
        from report: ProductCameraFusionQualityReport
    ) -> ProductCameraFusionSubjectMaskABQualityView {
        ProductCameraFusionSubjectMaskABQualityView(
            sharpnessGainPercent: report.sharpnessGainPercent,
            improvedSubjectPercent: report.improvedSubjectPercent,
            worsenedSubjectPercent: report.worsenedSubjectPercent,
            unchangedSubjectPercent: report.unchangedSubjectPercent,
            improvedTiles: report.tiles.improvedCount,
            worsenedTiles: report.tiles.worsenedCount,
            strongestLocalGainPercent: report.tiles.strongestLocalGainPercent,
            strongestLocalRegressionPercent: report.tiles.strongestLocalRegressionPercent,
            backgroundChangedPercent: report.backgroundChangedPercent,
            significantBackgroundChangedPercent: report.significantBackgroundChangedPercent,
            ghosting: report.artifacts.ghosting,
            halo: report.artifacts.halo,
            seam: report.artifacts.seam,
            registrationRisk: report.registrationRisk,
            qualityClass: report.qualityClass.rawValue,
            decisionReason: report.decisionReason,
            artifactsFlagged: report.artifacts.flagged
        )
    }

    static func addedRegionQuality(
        fused: CGImage,
        best: CGImage,
        addedCells: [Bool],
        controlMask: [Bool],
        grid: Int,
        policy: ProductCameraFusionPolicy = .current
    ) -> ProductCameraFusionSubjectMaskABAddedQuality? {
        guard let fusedRaster = ProductCameraFusionValidator.raster(from: fused),
              let bestRaster = ProductCameraFusionValidator.raster(from: best),
              fusedRaster.width == bestRaster.width,
              fusedRaster.height == bestRaster.height
        else { return nil }
        let width = fusedRaster.width
        let height = fusedRaster.height
        let pixelMask = upsampleCells(addedCells, grid: grid, width: width, height: height)
        let subjectPixels = pixelMask.filter { $0 }.count
        guard subjectPixels > 8 else {
            return ProductCameraFusionSubjectMaskABAddedQuality(
                cellCount: addedCells.filter { $0 }.count,
                sharpnessGainPercent: nil,
                improvedPercent: 0,
                worsenedPercent: 0,
                meanLumaDifference: 0,
                backgroundLike: false,
                ghosting: 0,
                halo: 0,
                seam: 0,
                visuallyConnectsToProduct: touches(addedCells, control: controlMask, grid: grid)
            )
        }
        let scratch = ProductCameraFocusMap(
            grid: grid,
            planeIndex: [Int](repeating: 0, count: grid * grid),
            productMask: normalizedMask(addedCells, count: grid * grid),
            planeCount: 1
        )
        let bestSharp = ProductCameraFusionValidator.measureSharpness(
            raster: bestRaster,
            map: scratch,
            pixelMask: pixelMask
        )
        let fusedSharp = ProductCameraFusionValidator.measureSharpness(
            raster: fusedRaster,
            map: scratch,
            pixelMask: pixelMask
        )
        var gain: Double?
        if let bestRaw = bestSharp.sharpnessRaw, let fusedRaw = fusedSharp.sharpnessRaw,
           let delta = ProductCameraFusionValidator.rawSharpnessDelta(bestRaw: bestRaw, fusedRaw: fusedRaw) {
            gain = delta.percent
        }
        var improved = 0
        var worsened = 0
        var lumaSum = 0.0
        var count = 0
        let tile = max(width / 8, 8)
        var tx = 0
        while tx < width {
            var ty = 0
            while ty < height {
                var bestLap = 0.0
                var fusedLap = 0.0
                var pixels = 0
                let x1 = min(width, tx + tile)
                let y1 = min(height, ty + tile)
                for y in ty..<y1 {
                    for x in tx..<x1 {
                        let i = y * width + x
                        guard pixelMask.indices.contains(i), pixelMask[i] else { continue }
                        bestLap += localLap(bestRaster.luminance, width: width, height: height, x: x, y: y)
                        fusedLap += localLap(fusedRaster.luminance, width: width, height: height, x: x, y: y)
                        lumaSum += abs(fusedRaster.luminance[i] - bestRaster.luminance[i])
                        pixels += 1
                        count += 1
                    }
                }
                if pixels > 4 {
                    let bestMean = bestLap / Double(pixels)
                    let fusedMean = fusedLap / Double(pixels)
                    if fusedMean > bestMean * 1.08 { improved += 1 }
                    else if fusedMean < bestMean * 0.92 { worsened += 1 }
                }
                ty += tile
            }
            tx += tile
        }
        let meanLuma = count > 0 ? lumaSum / Double(count) : 0
        let connects = touches(addedCells, control: controlMask, grid: grid)
        let backgroundLike = (!connects && meanLuma > policy.maxMeanAbsExposureDelta)
            || ((gain ?? 0) < 0 && meanLuma > policy.maxMeanAbsExposureDelta)
        return ProductCameraFusionSubjectMaskABAddedQuality(
            cellCount: addedCells.filter { $0 }.count,
            sharpnessGainPercent: gain,
            improvedPercent: subjectPixels > 0 ? Double(improved) / Double(max(improved + worsened, 1)) * 100 : 0,
            worsenedPercent: subjectPixels > 0 ? Double(worsened) / Double(max(improved + worsened, 1)) * 100 : 0,
            meanLumaDifference: meanLuma,
            backgroundLike: backgroundLike,
            ghosting: meanLuma,
            halo: meanLuma,
            seam: 0,
            visuallyConnectsToProduct: connects
        )
    }

    static func writeArtifacts(
        sequenceID: UUID,
        control: ProductCameraFocusMap,
        experimental: ProductCameraFocusMap,
        addedCells: [Bool],
        cells: [ProductCameraFusionSubjectMaskABCell],
        bestPixels: [UInt8]?,
        controlPixels: [UInt8]?,
        experimentalPixels: [UInt8]?,
        sourcePlanePixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> Bool {
        if testingFailArtifacts {
            testingFailArtifacts = false
            return false
        }
        if let image = maskImage(control.productMask, grid: control.grid),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeMaskABFile(
                sequenceID: sequenceID,
                name: "control-mask.png",
                data: png
            )
        }
        if let image = maskImage(experimental.productMask, grid: experimental.grid),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeMaskABFile(
                sequenceID: sequenceID,
                name: "experimental-mask.png",
                data: png
            )
        }
        if let image = maskImage(addedCells, grid: control.grid, highlight: true),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeMaskABFile(
                sequenceID: sequenceID,
                name: "mask-diff.png",
                data: png
            )
        }
        if let image = ProductCameraFusionRenderer.planeMapImage(map: control, width: 256, height: 256),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeMaskABFile(
                sequenceID: sequenceID,
                name: "control-focus-map.png",
                data: png
            )
        }
        if let image = ProductCameraFusionRenderer.planeMapImage(map: experimental, width: 256, height: 256),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeMaskABFile(
                sequenceID: sequenceID,
                name: "experimental-focus-map.png",
                data: png
            )
        }
        writeRegionCrops(
            sequenceID: sequenceID,
            cells: cells,
            addedCells: addedCells,
            grid: control.grid,
            bestPixels: bestPixels,
            controlPixels: controlPixels,
            experimentalPixels: experimentalPixels,
            sourcePlanePixels: sourcePlanePixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
        return true
    }

    static func complementContributes(_ map: ProductCameraFocusMap) -> Bool {
        (1..<max(map.planeCount, 1)).contains {
            ProductCameraFocusMapBuilder.hasContribution(plane: $0, map: map)
        }
    }

    static func needsB1Render(_ report: ProductCameraFusionSubjectMaskABReport) -> Bool {
        report.fartherRecovered
            || report.planes.contains {
                $0.experimentalOwnershipPercent > $0.controlOwnershipPercent + 0.05
            }
    }

    static func b1QualityCompleted(_ report: ProductCameraFusionSubjectMaskABReport) -> Bool {
        report.originalMaskQuality != nil
            || report.expandedMaskQuality != nil
            || report.addedRegionQuality != nil
            || report.timings.experimentalRenderMs > 0
    }

    // MARK: - Admission helpers

    private static func adaptiveWinningTiles(
        candidate: ProductCameraBracketFrameMetrics,
        baseline: ProductCameraBracketFrameMetrics
    ) -> [Bool] {
        let count = min(candidate.tileMap.count, baseline.tileMap.count)
        var flags = [Bool](repeating: false, count: max(count, 0))
        for i in 0..<count {
            flags[i] = (candidate.tileMap[i] - baseline.tileMap[i]) >= usefulTileImprovement
        }
        return flags
    }

    private struct ContiguousGroup {
        var id: Int
        var size: Int
    }

    private static func contiguousGroups(flags: [Bool], grid: Int) -> [ContiguousGroup] {
        var result = [ContiguousGroup](repeating: ContiguousGroup(id: -1, size: 0), count: flags.count)
        var seen = [Bool](repeating: false, count: flags.count)
        var nextID = 0
        for start in 0..<flags.count where flags[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var found = [start]
            while let current = stack.popLast() {
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let idx = nr * grid + nc
                    guard idx < flags.count, flags[idx], !seen[idx] else { continue }
                    seen[idx] = true
                    stack.append(idx)
                    found.append(idx)
                }
            }
            let group = ContiguousGroup(id: nextID, size: found.count)
            nextID += 1
            for cell in found { result[cell] = group }
        }
        return result
    }

    private static func tileDelta(
        candidate: ProductCameraBracketFrameMetrics,
        baseline: ProductCameraBracketFrameMetrics,
        tile: Int
    ) -> Double {
        guard candidate.tileMap.indices.contains(tile), baseline.tileMap.indices.contains(tile) else {
            return 0
        }
        return candidate.tileMap[tile] - baseline.tileMap[tile]
    }

    private static func chebyshevDistance(cell: Int, mask: [Bool], grid: Int) -> Int {
        let row = cell / grid
        let col = cell % grid
        var best = grid * 2
        for other in 0..<mask.count where mask[other] {
            let r = other / grid
            let c = other % grid
            best = min(best, max(abs(r - row), abs(c - col)))
        }
        return best
    }

    private static func isNearImageBackground(cell: Int, grid: Int) -> Bool {
        let row = cell / grid
        let col = cell % grid
        return row < 2 || col < 2 || row >= grid - 2 || col >= grid - 2
    }

    private static func markIsolated(
        cells: inout [ProductCameraFusionSubjectMaskABCell],
        added: [Bool],
        control: [Bool],
        grid: Int
    ) {
        for index in cells.indices {
            let cell = cells[index].cell
            let row = cell / grid
            let col = cell % grid
            var neighbor = false
            for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                let next = nr * grid + nc
                if (added.indices.contains(next) && added[next])
                    || (control.indices.contains(next) && control[next]) {
                    neighbor = true
                    break
                }
            }
            cells[index].isolated = !neighbor
        }
    }

    private static func disconnectedComponentCount(added: [Bool], control: [Bool], grid: Int) -> Int {
        var seen = [Bool](repeating: false, count: added.count)
        var count = 0
        for start in 0..<added.count where added[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var touchesControl = false
            while let current = stack.popLast() {
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let next = nr * grid + nc
                    if control.indices.contains(next), control[next] { touchesControl = true }
                    guard added.indices.contains(next), added[next], !seen[next] else { continue }
                    seen[next] = true
                    stack.append(next)
                }
            }
            if !touchesControl { count += 1 }
        }
        return count
    }

    private static func touches(_ added: [Bool], control: [Bool], grid: Int) -> Bool {
        for cell in 0..<added.count where added[cell] {
            if chebyshevDistance(cell: cell, mask: control, grid: grid) <= 1 {
                return true
            }
        }
        return false
    }

    static func applyDerivedRaster(
        to map: inout ProductCameraFocusMap,
        control: ProductCameraFocusMap,
        extraCells: [Bool]
    ) {
        map.subjectSource = control.subjectSource
        map.subjectReliable = control.subjectReliable
        guard control.hasSubjectRaster else {
            map.subjectCoveragePercent = coveragePercent(map.productMask)
            return
        }
        var binary = control.subjectBinary
        var alpha = control.subjectAlpha
        let width = control.subjectWidth
        let height = control.subjectHeight
        let grid = max(map.grid, 1)
        for y in 0..<height {
            for x in 0..<width {
                let cell = (y * grid / max(height, 1)) * grid + (x * grid / max(width, 1))
                guard extraCells.indices.contains(cell), extraCells[cell] else { continue }
                let i = y * width + x
                if binary.indices.contains(i) { binary[i] = true }
                if alpha.indices.contains(i) { alpha[i] = 255 }
            }
        }
        map.subjectWidth = width
        map.subjectHeight = height
        map.subjectBinary = binary
        map.subjectAlpha = alpha
        map.subjectCoveragePercent = coveragePercent(binary)
    }

    private static func upsampleCells(_ cells: [Bool], grid: Int, width: Int, height: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: max(width * height, 0))
        guard width > 0, height > 0, grid > 0 else { return out }
        for y in 0..<height {
            for x in 0..<width {
                let cell = (y * grid / height) * grid + (x * grid / width)
                out[y * width + x] = cells.indices.contains(cell) && cells[cell]
            }
        }
        return out
    }

    private static func localLap(_ luma: [Double], width: Int, height: Int, x: Int, y: Int) -> Double {
        let i = y * width + x
        guard i < luma.count else { return 0 }
        let left = x > 0 ? luma[i - 1] : luma[i]
        let right = x + 1 < width ? luma[i + 1] : luma[i]
        let up = y > 0 ? luma[i - width] : luma[i]
        let down = y + 1 < height ? luma[i + width] : luma[i]
        return abs(4 * luma[i] - left - right - up - down)
    }

    private static func normalizedMask(_ mask: [Bool], count: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: count)
        for i in 0..<min(mask.count, count) { out[i] = mask[i] }
        return out
    }

    private static func coveragePercent(_ mask: [Bool]) -> Double {
        guard mask.isEmpty == false else { return 0 }
        return Double(mask.filter { $0 }.count) / Double(mask.count) * 100
    }

    private static func percent(_ values: [Double], plane: Int) -> Double {
        values.indices.contains(plane) ? values[plane] : 0
    }

    private static func wonCells(map: ProductCameraFocusMap, plane: Int) -> Int {
        zip(map.planeIndex, map.productMask).filter { $0.1 && $0.0 == plane }.count
    }

    private static func emptyPlane(
        frame: ProductCameraBracketFrameRecord,
        plane: Int
    ) -> ProductCameraFusionSubjectMaskABPlane {
        ProductCameraFusionSubjectMaskABPlane(
            planeIndex: plane,
            role: frame.role.rawValue,
            captureID: frame.captureID,
            adaptiveWinningTiles: 0,
            controlMaskedOutMappedCells: 0,
            experimentalCellsAdmitted: 0,
            experimentalCellsAdmittedAllQualified: 0,
            controlOwnershipPercent: 0,
            experimentalOwnershipPercent: 0,
            allQualifiedOwnershipPercent: 0,
            controlCellsWon: 0,
            experimentalCellsWon: 0
        )
    }

    private static func maskImage(_ mask: [Bool], grid: Int, highlight: Bool = false, size: Int = 256) -> CGImage? {
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: size * bytesPerRow)
        for y in 0..<size {
            for x in 0..<size {
                let col = min(grid - 1, x * grid / max(size, 1))
                let row = min(grid - 1, y * grid / max(size, 1))
                let cell = row * grid + col
                let on = mask.indices.contains(cell) && mask[cell]
                let i = y * bytesPerRow + x * 4
                if on {
                    pixels[i] = highlight ? 230 : 40
                    pixels[i + 1] = highlight ? 80 : 180
                    pixels[i + 2] = highlight ? 40 : 90
                    pixels[i + 3] = 255
                } else {
                    pixels[i] = 20
                    pixels[i + 1] = 20
                    pixels[i + 2] = 20
                    pixels[i + 3] = 255
                }
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: size,
            height: size,
            bytesPerRow: bytesPerRow
        )
    }

    private static func writeRegionCrops(
        sequenceID: UUID,
        cells: [ProductCameraFusionSubjectMaskABCell],
        addedCells: [Bool],
        grid: Int,
        bestPixels: [UInt8]?,
        controlPixels: [UInt8]?,
        experimentalPixels: [UInt8]?,
        sourcePlanePixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) {
        guard width > 0, height > 0, bytesPerRow > 0, let bestPixels else { return }
        let ranked = prioritizedRegions(cells: cells, added: addedCells, grid: grid)
        for (index, region) in ranked.prefix(6).enumerated() {
            let n = index + 1
            let rect = CGRect(
                x: Double(region.col) / Double(grid) * Double(width),
                y: Double(region.row) / Double(grid) * Double(height),
                width: max(16, Double(region.width) / Double(grid) * Double(width)),
                height: max(16, Double(region.height) / Double(grid) * Double(height))
            )
            func write(_ side: String, pixels: [UInt8]?) {
                guard let pixels,
                      let data = ProductCameraFusionQualityEvaluator.cropJPEG(
                        pixels: pixels,
                        width: width,
                        height: height,
                        bytesPerRow: bytesPerRow,
                        rect: rect
                      )
                else { return }
                try? ProductCameraFusionStore.writeMaskABFile(
                    sequenceID: sequenceID,
                    name: String(format: "region-%02d-%@.jpg", n, side),
                    data: data
                )
            }
            write("best", pixels: bestPixels)
            write("source-plane", pixels: sourcePlanePixels ?? experimentalPixels)
            write("control", pixels: controlPixels ?? bestPixels)
            write("experimental", pixels: experimentalPixels)
        }
    }

    private struct Region {
        var row: Int
        var col: Int
        var width: Int
        var height: Int
        var score: Int
    }

    private static func prioritizedRegions(
        cells: [ProductCameraFusionSubjectMaskABCell],
        added: [Bool],
        grid: Int
    ) -> [Region] {
        var seen = [Bool](repeating: false, count: added.count)
        var regions: [Region] = []
        for start in 0..<added.count where added[start] && !seen[start] {
            var stack = [start]
            seen[start] = true
            var found = [start]
            while let current = stack.popLast() {
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let next = nr * grid + nc
                    guard added.indices.contains(next), added[next], !seen[next] else { continue }
                    seen[next] = true
                    stack.append(next)
                    found.append(next)
                }
            }
            let rows = found.map { $0 / grid }
            let cols = found.map { $0 % grid }
            let farther = cells.contains { $0.role == ProductCameraBracketRole.fartherFocusPlane.rawValue && found.contains($0.cell) }
            let disconnected = cells.contains { $0.isolated && found.contains($0.cell) }
            var score = found.count * 2
            if farther { score += 50 }
            if disconnected { score += 20 }
            if cells.contains(where: { $0.touchesControlMask && found.contains($0.cell) }) { score += 15 }
            regions.append(
                Region(
                    row: rows.min() ?? 0,
                    col: cols.min() ?? 0,
                    width: max(1, (cols.max() ?? 0) - (cols.min() ?? 0) + 1),
                    height: max(1, (rows.max() ?? 0) - (rows.min() ?? 0) + 1),
                    score: score
                )
            )
        }
        return regions.sorted { $0.score > $1.score }
    }
}
#endif
