#if DEBUG
import CoreGraphics
import Foundation

/// Gate 3B.6 DEBUG Adaptive 8×8 → Fusion 32×32 loss attribution.
/// Does not change Adaptive, epsilon, islands, ordering, masks, or quality policy.
enum ProductCameraFusionAdaptiveAttribution {
    static let fateMapFileName = "adaptive-to-fusion-fate-map.png"
    static let adaptiveGrid = ProductCameraBracketAnalysisPolicy.v1.tileGrid
    static let usefulTileImprovement = ProductCameraBracketAnalysisPolicy.v1.usefulTileImprovement
    nonisolated(unsafe) static var testingFailArtifacts = false

    static func resetTestingHooks() {
        testingFailArtifacts = false
    }

    static func fusionCells(
        forAdaptiveTile tile: Int,
        adaptiveGrid: Int = adaptiveGrid,
        fusionGrid: Int
    ) -> [Int] {
        guard adaptiveGrid > 0, fusionGrid > 0, tile >= 0, tile < adaptiveGrid * adaptiveGrid else {
            return []
        }
        let row = tile / adaptiveGrid
        let col = tile % adaptiveGrid
        let x0 = Double(col) / Double(adaptiveGrid)
        let y0 = Double(row) / Double(adaptiveGrid)
        let x1 = Double(col + 1) / Double(adaptiveGrid)
        let y1 = Double(row + 1) / Double(adaptiveGrid)
        let colStart = min(fusionGrid - 1, max(0, Int(floor(x0 * Double(fusionGrid) + 1e-9))))
        let colEnd = min(fusionGrid - 1, max(colStart, Int(ceil(x1 * Double(fusionGrid) - 1e-9)) - 1))
        let rowStart = min(fusionGrid - 1, max(0, Int(floor(y0 * Double(fusionGrid) + 1e-9))))
        let rowEnd = min(fusionGrid - 1, max(rowStart, Int(ceil(y1 * Double(fusionGrid) - 1e-9)) - 1))
        var cells: [Int] = []
        for fr in rowStart...rowEnd {
            for fc in colStart...colEnd {
                cells.append(fr * fusionGrid + fc)
            }
        }
        return cells
    }

    static func adaptiveNormalizedRect(tile: Int, adaptiveGrid: Int = adaptiveGrid) -> [Double] {
        let row = tile / adaptiveGrid
        let col = tile % adaptiveGrid
        return [
            Double(col) / Double(adaptiveGrid),
            Double(row) / Double(adaptiveGrid),
            1.0 / Double(adaptiveGrid),
            1.0 / Double(adaptiveGrid)
        ]
    }

    static func analyze(
        sequenceID: UUID?,
        frames: [ProductCameraBracketFrameRecord],
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        registeredScores: [[Double]]? = nil,
        tapPoint: CGPoint? = nil,
        policy: ProductCameraFusionPolicy = .current,
        bestPixels: [UInt8]? = nil,
        fusedPixels: [UInt8]? = nil,
        width: Int = 0,
        height: Int = 0,
        bytesPerRow: Int = 0,
        writeArtifacts: Bool = false,
        shouldContinue: () -> Bool = { true }
    ) -> ProductCameraFusionAdaptiveAttributionReport {
        let empty = emptyReport(cancelled: !shouldContinue())
        let analyzeStarted = ProcessInfo.processInfo.systemUptime
        var artifactMs = 0
        var artifactsFailed = false
        guard shouldContinue(), frames.isEmpty == false, planeScores.isEmpty == false else {
            return empty
        }
        let audit = auditFocusMap(planeScores: planeScores, productMask: focusMap.productMask, policy: policy)
        let registeredAudit = registeredScores.map {
            auditFocusMap(planeScores: $0, productMask: focusMap.productMask, policy: policy)
        }
        let fusionGrid = max(focusMap.grid, 1)
        let baselineMetrics = frames.first?.metrics
        var tiles: [ProductCameraFusionAdaptiveTileLineage] = []
        var planes: [ProductCameraFusionAdaptivePlaneSummary] = []
        var fateCounts: [String: Int] = [:]
        var histogram = ProductCameraFusionEpsilonMarginHistogram(
            lessOrEqualZero: 0,
            upTo0_01: 0,
            upTo0_02: 0,
            upTo0_04: 0,
            above0_04: 0
        )
        var islands: [ProductCameraFusionIslandCullRecord] = []
        var competing = CompetingAccumulator()
        var cellFates = [ProductCameraFusionAdaptiveTileFate?](repeating: nil, count: fusionGrid * fusionGrid)

        for plane in 1..<frames.count {
            guard shouldContinue() else {
                return emptyReport(cancelled: true)
            }
            let frame = frames[plane]
            guard frame.classification == .usefulComplement,
                  let metrics = frame.metrics,
                  let baseline = baselineMetrics
            else { continue }
            let wins = adaptiveWinningTiles(candidate: metrics, baseline: baseline)
            let groups = contiguousGroups(flags: wins, grid: metrics.tileGrid)
            let mask = ProductCameraBracketAnalyzer.productTileMask(
                grid: metrics.tileGrid,
                tapPoint: tapPoint,
                policy: .v1
            )
            var planeTiles: [ProductCameraFusionAdaptiveTileLineage] = []
            for tile in 0..<wins.count where wins[tile] {
                let lineage = lineageForTile(
                    tile: tile,
                    plane: plane,
                    frame: frame,
                    metrics: metrics,
                    baseline: baseline,
                    group: groups[tile],
                    adaptiveMask: mask,
                    fusionGrid: fusionGrid,
                    focusMap: focusMap,
                    planeScores: planeScores,
                    audit: audit,
                    registeredAudit: registeredAudit,
                    policy: policy
                )
                planeTiles.append(lineage)
                tiles.append(lineage)
                fateCounts[lineage.fate.rawValue, default: 0] += 1
                for cell in lineage.fusionCells {
                    if cellFates.indices.contains(cell) {
                        cellFates[cell] = lineage.fate
                    }
                }
                accumulateHistogram(lineage, histogram: &histogram)
                accumulateCompeting(lineage, plane: plane, frames: frames, competing: &competing)
            }
            let mappedCells = Set(planeTiles.flatMap(\.fusionCells))
            var cellFateRollup: [ProductCameraFusionAdaptiveTileFate: Int] = [:]
            for tile in planeTiles {
                for (key, count) in tile.cellFateCounts {
                    guard let fate = ProductCameraFusionAdaptiveTileFate(rawValue: key) else { continue }
                    cellFateRollup[fate, default: 0] += count
                }
            }
            let adaptiveWins = planeTiles.count
            let tileFateCounts = Dictionary(
                planeTiles.map { ($0.fate.rawValue, 1) },
                uniquingKeysWith: +
            )
            let splitCells = planeTiles.reduce(0) { sum, tile in
                if tile.fate == .splitAcrossFineGrid {
                    let won = tile.cellFateCounts[ProductCameraFusionAdaptiveTileFate.stillWinsFusion.rawValue] ?? 0
                    return sum + max(0, tile.fusionCells.count - won)
                }
                return sum + (tile.cellFateCounts[ProductCameraFusionAdaptiveTileFate.splitAcrossFineGrid.rawValue] ?? 0)
            }
            planes.append(
                ProductCameraFusionAdaptivePlaneSummary(
                    planeIndex: plane,
                    role: frame.role.rawValue,
                    captureID: frame.captureID,
                    adaptiveWinningTiles: adaptiveWins,
                    mappedFusionCells: mappedCells.count,
                    fusionCellsStillWon: cellFateRollup[.stillWinsFusion, default: 0],
                    lostByEpsilon: cellFateRollup[.lostToBaselineByEpsilon, default: 0],
                    lostToAnotherAlternate: cellFateRollup[.lostToExistingAlternate, default: 0],
                    culledAsIslands: cellFateRollup[.removedByIslandCull, default: 0],
                    outsideSubjectMask: cellFateRollup[.outsideFusionSubjectMask, default: 0],
                    splitIntoSubThresholdCells: splitCells,
                    invalidOrOOB: cellFateRollup[.invalidCoverage, default: 0],
                    other: max(
                        0,
                        cellFateRollup.values.reduce(0, +)
                            - cellFateRollup[.stillWinsFusion, default: 0]
                            - cellFateRollup[.lostToBaselineByEpsilon, default: 0]
                            - cellFateRollup[.lostToExistingAlternate, default: 0]
                            - cellFateRollup[.removedByIslandCull, default: 0]
                            - cellFateRollup[.outsideFusionSubjectMask, default: 0]
                            - cellFateRollup[.splitAcrossFineGrid, default: 0]
                            - cellFateRollup[.invalidCoverage, default: 0]
                    ),
                    fateCounts: tileFateCounts
                )
            )
            ProductCameraFoundationTelemetry.logFusion(
                "ADAPTIVE_FUSION_FATE",
                "role=\(frame.role.rawValue) adaptiveWins=\(adaptiveWins) mappedCells=\(mappedCells.count) fusionWins=\(cellFateRollup[.stillWinsFusion, default: 0]) epsilonLoss=\(cellFateRollup[.lostToBaselineByEpsilon, default: 0]) islandLoss=\(cellFateRollup[.removedByIslandCull, default: 0]) maskLoss=\(cellFateRollup[.outsideFusionSubjectMask, default: 0])"
            )
            islands.append(contentsOf: islandRecords(plane: plane, role: frame.role.rawValue, audit: audit, mask: focusMap.productMask))
        }

        let dominant = dominantCause(planes: planes, tiles: tiles, competing: competing.stats())
        if writeArtifacts, let sequenceID, shouldContinue() {
            let artifactStarted = ProcessInfo.processInfo.systemUptime
            let wrote = Self.writeArtifacts(
                sequenceID: sequenceID,
                tiles: tiles,
                fusionGrid: fusionGrid,
                bestPixels: bestPixels,
                fusedPixels: fusedPixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow
            )
            artifactMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded()))
            artifactsFailed = !wrote
        }
        let totalMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - analyzeStarted) * 1000).rounded()))
        return ProductCameraFusionAdaptiveAttributionReport(
            planes: planes,
            tiles: tiles,
            fateCounts: fateCounts,
            epsilonMarginHistogram: histogram,
            islands: islands,
            competingPlane: competing.stats(),
            dominantLossCause: dominant,
            resultOfRecordUnchanged: true,
            cancelled: !shouldContinue(),
            computeMs: max(0, totalMs - artifactMs),
            artifactMs: artifactMs,
            computedAfterFocusMap: true,
            artifactsFailed: artifactsFailed
        )
    }

    /// Writes fate-map / crops after compute is already stored. Failure must not erase JSON.
    @discardableResult
    static func writeArtifacts(
        sequenceID: UUID,
        report: ProductCameraFusionAdaptiveAttributionReport,
        fusionGrid: Int,
        bestPixels: [UInt8]?,
        fusedPixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> Bool {
        writeArtifacts(
            sequenceID: sequenceID,
            tiles: report.tiles,
            fusionGrid: fusionGrid,
            bestPixels: bestPixels,
            fusedPixels: fusedPixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    @discardableResult
    static func writeArtifacts(
        sequenceID: UUID,
        tiles: [ProductCameraFusionAdaptiveTileLineage],
        fusionGrid: Int,
        bestPixels: [UInt8]?,
        fusedPixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> Bool {
        if testingFailArtifacts {
            testingFailArtifacts = false
            return false
        }
        var cellFates = [ProductCameraFusionAdaptiveTileFate?](repeating: nil, count: max(fusionGrid * fusionGrid, 1))
        for tile in tiles {
            for evidence in tile.cells where cellFates.indices.contains(evidence.cell) {
                cellFates[evidence.cell] = evidence.fate
            }
            for cell in tile.fusionCells where cellFates.indices.contains(cell) && cellFates[cell] == nil {
                cellFates[cell] = tile.fate
            }
        }
        writeVisuals(
            sequenceID: sequenceID,
            cellFates: cellFates,
            fusionGrid: fusionGrid,
            tiles: tiles,
            bestPixels: bestPixels,
            fusedPixels: fusedPixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
        return true
    }

    static func emptyReport(cancelled: Bool) -> ProductCameraFusionAdaptiveAttributionReport {
        ProductCameraFusionAdaptiveAttributionReport(
            planes: [],
            tiles: [],
            fateCounts: [:],
            epsilonMarginHistogram: ProductCameraFusionEpsilonMarginHistogram(
                lessOrEqualZero: 0,
                upTo0_01: 0,
                upTo0_02: 0,
                upTo0_04: 0,
                above0_04: 0
            ),
            islands: [],
            competingPlane: ProductCameraFusionCompetingPlaneStats(
                fartherMappedCells: 0,
                beatsBaseline: 0,
                beatsBaselineButLosesCurrentWinner: 0,
                meanFartherMinusBaseline: 0,
                meanFartherMinusCurrentWinner: 0,
                meanNearerIfOwning: nil
            ),
            dominantLossCause: .mixed,
            resultOfRecordUnchanged: true,
            cancelled: cancelled
        )
    }

    // MARK: - Mapping / scoring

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
            var cells = [start]
            while let current = stack.popLast() {
                let row = current / grid
                let col = current % grid
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nc >= 0, nr < grid, nc < grid else { continue }
                    let idx = nr * grid + nc
                    guard idx < flags.count, flags[idx], !seen[idx] else { continue }
                    seen[idx] = true
                    stack.append(idx)
                    cells.append(idx)
                }
            }
            let group = ContiguousGroup(id: nextID, size: cells.count)
            nextID += 1
            for cell in cells {
                result[cell] = group
            }
        }
        return result
    }

    private struct FocusAudit {
        var preCullWinners: [Int]
        var postCullWinners: [Int]
        var currentWinnerBeforePlane: [[Int]]
        var currentScoreBeforePlane: [[Double]]
        var beatEpsilon: [[Bool]]
        var islandSize: [Int]
        var culled: [Bool]
        var islandSubjectCoverage: [Double]
        var islandMeanMargin: [Double]
    }

    private static func auditFocusMap(
        planeScores: [[Double]],
        productMask: [Bool],
        policy: ProductCameraFusionPolicy
    ) -> FocusAudit {
        let planeCount = planeScores.count
        let cellCount = planeScores.first?.count ?? 0
        var winners = [Int](repeating: 0, count: cellCount)
        var currentWinnerBefore = [[Int]](repeating: [Int](repeating: 0, count: cellCount), count: max(planeCount, 1))
        var currentScoreBefore = [[Double]](repeating: [Double](repeating: 0, count: cellCount), count: max(planeCount, 1))
        var beatEpsilon = [[Bool]](repeating: [Bool](repeating: false, count: cellCount), count: max(planeCount, 1))
        for cell in 0..<cellCount {
            let inProduct = productMask.indices.contains(cell) && productMask[cell]
            var bestScore = score(planeScores, plane: 0, cell: cell)
            var winner = 0
            if inProduct {
                for plane in 1..<planeCount {
                    currentWinnerBefore[plane][cell] = winner
                    currentScoreBefore[plane][cell] = bestScore
                    let raw = score(planeScores, plane: plane, cell: cell)
                    let beats = raw > bestScore + policy.weakAdvantageEpsilon
                    beatEpsilon[plane][cell] = beats
                    if beats {
                        bestScore = raw
                        winner = plane
                    }
                }
            }
            winners[cell] = inProduct ? winner : 0
        }
        let preCull = winners
        let culledWinners = removeIslands(
            winners: winners,
            grid: Int(sqrt(Double(max(cellCount, 1))).rounded()),
            productMask: productMask,
            policy: policy
        )
        var islandSize = [Int](repeating: 1, count: cellCount)
        var culled = [Bool](repeating: false, count: cellCount)
        var islandCoverage = [Double](repeating: 0, count: cellCount)
        var islandMargin = [Double](repeating: 0, count: cellCount)
        annotateIslands(
            preCull: preCull,
            postCull: culledWinners,
            planeScores: planeScores,
            productMask: productMask,
            islandSize: &islandSize,
            culled: &culled,
            islandCoverage: &islandCoverage,
            islandMargin: &islandMargin
        )
        return FocusAudit(
            preCullWinners: preCull,
            postCullWinners: culledWinners,
            currentWinnerBeforePlane: currentWinnerBefore,
            currentScoreBeforePlane: currentScoreBefore,
            beatEpsilon: beatEpsilon,
            islandSize: islandSize,
            culled: culled,
            islandSubjectCoverage: islandCoverage,
            islandMeanMargin: islandMargin
        )
    }

    private static func removeIslands(
        winners: [Int],
        grid: Int,
        productMask: [Bool],
        policy: ProductCameraFusionPolicy
    ) -> [Int] {
        var result = winners
        var seen = [Bool](repeating: false, count: winners.count)
        for start in 0..<winners.count where !seen[start] {
            let plane = winners[start]
            var stack = [start]
            seen[start] = true
            var cells = [start]
            var inProduct = false
            while let current = stack.popLast() {
                if productMask.indices.contains(current), productMask[current] { inProduct = true }
                let row = current / max(grid, 1)
                let col = current % max(grid, 1)
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nr < grid, nc >= 0, nc < grid else { continue }
                    let next = nr * grid + nc
                    guard next < winners.count, !seen[next], winners[next] == plane else { continue }
                    seen[next] = true
                    stack.append(next)
                    cells.append(next)
                }
            }
            if plane == 0 { continue }
            let minimum = inProduct ? policy.minIslandCellsProduct : policy.minIslandCellsBackground
            if cells.count < minimum {
                for cell in cells {
                    result[cell] = 0
                }
            }
        }
        return result
    }

    private static func annotateIslands(
        preCull: [Int],
        postCull: [Int],
        planeScores: [[Double]],
        productMask: [Bool],
        islandSize: inout [Int],
        culled: inout [Bool],
        islandCoverage: inout [Double],
        islandMargin: inout [Double]
    ) {
        let grid = Int(sqrt(Double(max(preCull.count, 1))).rounded())
        var seen = [Bool](repeating: false, count: preCull.count)
        for start in 0..<preCull.count where !seen[start] {
            let plane = preCull[start]
            var stack = [start]
            seen[start] = true
            var cells = [start]
            while let current = stack.popLast() {
                let row = current / max(grid, 1)
                let col = current % max(grid, 1)
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nr < grid, nc >= 0, nc < grid else { continue }
                    let next = nr * grid + nc
                    guard next < preCull.count, !seen[next], preCull[next] == plane else { continue }
                    seen[next] = true
                    stack.append(next)
                    cells.append(next)
                }
            }
            let subject = cells.filter { productMask.indices.contains($0) && productMask[$0] }.count
            let coverage = cells.isEmpty ? 0 : Double(subject) / Double(cells.count)
            var marginSum = 0.0
            for cell in cells {
                let alt = score(planeScores, plane: plane, cell: cell)
                let base = score(planeScores, plane: 0, cell: cell)
                marginSum += alt - base
            }
            let mean = cells.isEmpty ? 0 : marginSum / Double(cells.count)
            let wasCulled = plane != 0 && cells.contains { postCull.indices.contains($0) && postCull[$0] != plane }
            for cell in cells {
                islandSize[cell] = cells.count
                culled[cell] = wasCulled && postCull[cell] != plane
                islandCoverage[cell] = coverage
                islandMargin[cell] = mean
            }
        }
    }

    private static func lineageForTile(
        tile: Int,
        plane: Int,
        frame: ProductCameraBracketFrameRecord,
        metrics: ProductCameraBracketFrameMetrics,
        baseline: ProductCameraBracketFrameMetrics,
        group: ContiguousGroup,
        adaptiveMask: [Bool],
        fusionGrid: Int,
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        audit: FocusAudit,
        registeredAudit: FocusAudit?,
        policy: ProductCameraFusionPolicy
    ) -> ProductCameraFusionAdaptiveTileLineage {
        let grid = max(metrics.tileGrid, 1)
        let row = tile / grid
        let col = tile % grid
        let adaptiveBaseline = baseline.tileMap.indices.contains(tile) ? baseline.tileMap[tile] : 0
        let adaptiveAlternate = metrics.tileMap.indices.contains(tile) ? metrics.tileMap[tile] : 0
        let adaptiveDelta = adaptiveAlternate - adaptiveBaseline
        let cells = fusionCells(forAdaptiveTile: tile, adaptiveGrid: grid, fusionGrid: fusionGrid)
        var cellFateCounts: [String: Int] = [:]
        var subjectHits = 0
        var fusionBaseSum = 0.0
        var fusionAltSum = 0.0
        var currentWinner = 0
        var currentScore = 0.0
        var beatEpsilon = false
        var islandSize = 0
        var finalOwner = 0
        var sampleCount = 0
        var registeredWouldWin = 0
        var cellEvidence: [ProductCameraFusionAdaptiveCellEvidence] = []
        var wonBeforeEpsilonCount = 0
        var removedByEpsilonCount = 0
        var removedByIslandCount = 0
        var displacedByAlternateCount = 0
        var fusionDeltaNonPositiveCount = 0

        for cell in cells {
            let fate = cellFate(
                cell: cell,
                plane: plane,
                focusMap: focusMap,
                planeScores: planeScores,
                audit: audit,
                registeredAudit: registeredAudit,
                adaptiveDelta: adaptiveDelta,
                policy: policy
            )
            cellFateCounts[fate.fate.rawValue, default: 0] += 1
            if fate.inSubject { subjectHits += 1 }
            fusionBaseSum += fate.baseline
            fusionAltSum += fate.alternate
            currentWinner = fate.currentWinner
            currentScore = fate.currentScore
            if fate.beatEpsilon { beatEpsilon = true }
            islandSize = max(islandSize, fate.islandSize)
            finalOwner = fate.finalOwner
            if fate.registeredWouldWin { registeredWouldWin += 1 }
            if fate.wonBeforeEpsilon { wonBeforeEpsilonCount += 1 }
            if fate.removedByEpsilon { removedByEpsilonCount += 1 }
            if fate.removedByIsland { removedByIslandCount += 1 }
            if fate.displacedByAlternate { displacedByAlternateCount += 1 }
            if fate.fusionDeltaNonPositive { fusionDeltaNonPositiveCount += 1 }
            cellEvidence.append(
                ProductCameraFusionAdaptiveCellEvidence(
                    cell: cell,
                    alternateMinusBaseline: fate.alternate - fate.baseline,
                    alternateMinusCurrentWinner: fate.alternate - fate.currentScore,
                    currentWinnerBeforePlane: fate.currentWinner,
                    wonBeforeEpsilon: fate.wonBeforeEpsilon,
                    removedByEpsilon: fate.removedByEpsilon,
                    survivedEpsilon: fate.beatEpsilon,
                    removedByIsland: fate.removedByIsland,
                    displacedByAlternate: fate.displacedByAlternate,
                    fusionDeltaNonPositive: fate.fusionDeltaNonPositive,
                    fate: fate.fate
                )
            )
            sampleCount += 1
        }

        let fusionFineBaseline = sampleCount > 0 ? fusionBaseSum / Double(sampleCount) : 0
        let fusionFineAlternate = sampleCount > 0 ? fusionAltSum / Double(sampleCount) : 0
        let fusionFineDelta = fusionFineAlternate - fusionFineBaseline
        let coarse = coarseFusionScores(tile: tile, adaptiveGrid: grid, fusionGrid: fusionGrid, planeScores: planeScores, plane: plane)
        let scoreCompare = ProductCameraFusionAdaptiveScoreCompare(
            adaptiveBaseline: adaptiveBaseline,
            adaptiveAlternate: adaptiveAlternate,
            adaptiveDelta: adaptiveDelta,
            fusionFineBaseline: fusionFineBaseline,
            fusionFineAlternate: fusionFineAlternate,
            fusionFineDelta: fusionFineDelta,
            fusionCoarse8x8Baseline: coarse.baseline,
            fusionCoarse8x8Alternate: coarse.alternate,
            fusionCoarse8x8Delta: coarse.delta,
            resolutionDelta: adaptiveDelta - coarse.delta,
            tileSizeDelta: coarse.delta - fusionFineDelta
        )
        let tileFate = tileLevelFate(
            cellFateCounts: cellFateCounts,
            scoreCompare: scoreCompare,
            registeredWouldWin: registeredWouldWin,
            mappedCount: cells.count,
            policy: policy
        )
        let fartherMinusBaseline = fusionFineAlternate - fusionFineBaseline
        let fartherMinusCurrent = fusionFineAlternate - currentScore
        return ProductCameraFusionAdaptiveTileLineage(
            adaptiveTileID: tile,
            adaptiveCol: col,
            adaptiveRow: row,
            adaptiveNormalizedRect: adaptiveNormalizedRect(tile: tile, adaptiveGrid: grid),
            role: frame.role.rawValue,
            captureID: frame.captureID,
            planeIndex: plane,
            adaptiveBaselineScore: adaptiveBaseline,
            adaptiveAlternateScore: adaptiveAlternate,
            adaptiveDelta: adaptiveDelta,
            contiguousGroupID: group.id,
            contiguousGroupSize: group.size,
            isEdgeTile: isEdgeTile(tile: tile, mask: adaptiveMask, grid: grid),
            fusionCells: cells,
            fusionSubjectCoverage: cells.isEmpty ? 0 : Double(subjectHits) / Double(cells.count),
            fusionBaselineScore: fusionFineBaseline,
            fusionAlternateScore: fusionFineAlternate,
            currentWinnerBeforePlane: currentWinner,
            currentWinnerScore: currentScore,
            fartherMinusBaseline: fartherMinusBaseline,
            fartherMinusCurrentWinner: fartherMinusCurrent,
            beatEpsilonBeforeCull: beatEpsilon,
            islandSize: islandSize,
            finalOwner: finalOwner,
            fate: tileFate,
            scoreCompare: scoreCompare,
            cellFateCounts: cellFateCounts,
            cells: cellEvidence,
            wonBeforeEpsilonCount: wonBeforeEpsilonCount,
            removedByEpsilonCount: removedByEpsilonCount,
            removedByIslandCount: removedByIslandCount,
            displacedByAlternateCount: displacedByAlternateCount,
            fusionDeltaNonPositiveCount: fusionDeltaNonPositiveCount
        )
    }

    private struct CellFateResult {
        var fate: ProductCameraFusionAdaptiveTileFate
        var inSubject: Bool
        var baseline: Double
        var alternate: Double
        var currentWinner: Int
        var currentScore: Double
        var beatEpsilon: Bool
        var islandSize: Int
        var finalOwner: Int
        var registeredWouldWin: Bool
        var wonBeforeEpsilon: Bool
        var removedByEpsilon: Bool
        var removedByIsland: Bool
        var displacedByAlternate: Bool
        var fusionDeltaNonPositive: Bool
    }

    private static func cellFate(
        cell: Int,
        plane: Int,
        focusMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        audit: FocusAudit,
        registeredAudit: FocusAudit?,
        adaptiveDelta: Double,
        policy: ProductCameraFusionPolicy
    ) -> CellFateResult {
        let baseline = score(planeScores, plane: 0, cell: cell)
        let alternate = score(planeScores, plane: plane, cell: cell)
        let inSubject = focusMap.productMask.indices.contains(cell) && focusMap.productMask[cell]
        let currentWinner = audit.currentWinnerBeforePlane.indices.contains(plane)
            && audit.currentWinnerBeforePlane[plane].indices.contains(cell)
            ? audit.currentWinnerBeforePlane[plane][cell]
            : 0
        let currentScore = audit.currentScoreBeforePlane.indices.contains(plane)
            && audit.currentScoreBeforePlane[plane].indices.contains(cell)
            ? audit.currentScoreBeforePlane[plane][cell]
            : baseline
        let beat = audit.beatEpsilon.indices.contains(plane)
            && audit.beatEpsilon[plane].indices.contains(cell)
            && audit.beatEpsilon[plane][cell]
        let island = audit.islandSize.indices.contains(cell) ? audit.islandSize[cell] : 0
        let finalOwner = audit.postCullWinners.indices.contains(cell) ? audit.postCullWinners[cell] : 0
        let registeredWouldWin = registeredAudit?.postCullWinners.indices.contains(cell) == true
            && registeredAudit?.postCullWinners[cell] == plane
        let wonBeforeEpsilon = alternate > currentScore
        let removedByEpsilon = wonBeforeEpsilon && !beat
        let removedByIsland = beat && audit.culled.indices.contains(cell) && audit.culled[cell]
        let displacedByAlternate = currentWinner != 0 && currentWinner != plane && !beat
        let fusionDeltaNonPositive = alternate - baseline <= 0
        func make(_ fate: ProductCameraFusionAdaptiveTileFate, subject: Bool = inSubject) -> CellFateResult {
            CellFateResult(
                fate: fate,
                inSubject: subject,
                baseline: baseline,
                alternate: alternate,
                currentWinner: currentWinner,
                currentScore: currentScore,
                beatEpsilon: beat,
                islandSize: island,
                finalOwner: finalOwner,
                registeredWouldWin: registeredWouldWin,
                wonBeforeEpsilon: wonBeforeEpsilon,
                removedByEpsilon: removedByEpsilon,
                removedByIsland: removedByIsland,
                displacedByAlternate: displacedByAlternate,
                fusionDeltaNonPositive: fusionDeltaNonPositive
            )
        }
        guard planeScores.first?.indices.contains(cell) == true else {
            return make(.invalidCoverage, subject: false)
        }
        if !inSubject {
            return make(.outsideFusionSubjectMask, subject: false)
        }
        if removedByIsland {
            return make(.removedByIslandCull)
        }
        if finalOwner == plane {
            return make(.stillWinsFusion)
        }
        if displacedByAlternate {
            return make(.lostToExistingAlternate)
        }
        if registeredWouldWin, finalOwner != plane {
            return make(.registrationShiftMismatch)
        }
        if adaptiveDelta >= usefulTileImprovement, fusionDeltaNonPositive {
            return make(.scoreDefinitionMismatch)
        }
        let margin = alternate - currentScore
        if margin > 0, margin <= policy.weakAdvantageEpsilon {
            return make(.lostToBaselineByEpsilon)
        }
        if adaptiveDelta >= usefulTileImprovement {
            return make(.splitAcrossFineGrid)
        }
        return make(.lostToBaselineByEpsilon)
    }

    private static func tileLevelFate(
        cellFateCounts: [String: Int],
        scoreCompare: ProductCameraFusionAdaptiveScoreCompare,
        registeredWouldWin: Int,
        mappedCount: Int,
        policy: ProductCameraFusionPolicy
    ) -> ProductCameraFusionAdaptiveTileFate {
        let wins = cellFateCounts[ProductCameraFusionAdaptiveTileFate.stillWinsFusion.rawValue, default: 0]
        let island = cellFateCounts[ProductCameraFusionAdaptiveTileFate.removedByIslandCull.rawValue, default: 0]
        let distinct = cellFateCounts.filter { $0.value > 0 }.map(\.key)
        if island > 0, wins == 0 {
            return .removedByIslandCull
        }
        if wins > 0, wins < mappedCount {
            if wins * 2 <= mappedCount { return .splitAcrossFineGrid }
            return .mixed
        }
        if distinct.count > 1 {
            if scoreCompare.adaptiveDelta >= usefulTileImprovement,
               wins == 0,
               scoreCompare.fusionFineDelta < policy.weakAdvantageEpsilon {
                return .splitAcrossFineGrid
            }
            return .mixed
        }
        if let only = distinct.first, let fate = ProductCameraFusionAdaptiveTileFate(rawValue: only) {
            if fate != .stillWinsFusion,
               registeredWouldWin == mappedCount,
               mappedCount > 0 {
                return .registrationShiftMismatch
            }
            return fate
        }
        if mappedCount == 0 { return .invalidCoverage }
        return .mixed
    }

    private static func coarseFusionScores(
        tile: Int,
        adaptiveGrid: Int,
        fusionGrid: Int,
        planeScores: [[Double]],
        plane: Int
    ) -> (baseline: Double, alternate: Double, delta: Double) {
        let cells = fusionCells(forAdaptiveTile: tile, adaptiveGrid: adaptiveGrid, fusionGrid: fusionGrid)
        guard !cells.isEmpty else { return (0, 0, 0) }
        var base = 0.0
        var alt = 0.0
        for cell in cells {
            base += score(planeScores, plane: 0, cell: cell)
            alt += score(planeScores, plane: plane, cell: cell)
        }
        let n = Double(cells.count)
        return (base / n, alt / n, (alt - base) / n)
    }

    private static func isEdgeTile(tile: Int, mask: [Bool], grid: Int) -> Bool {
        var rows: [Int] = []
        var cols: [Int] = []
        for i in 0..<mask.count where mask[i] {
            rows.append(i / grid)
            cols.append(i % grid)
        }
        guard let minR = rows.min(), let maxR = rows.max(),
              let minC = cols.min(), let maxC = cols.max() else {
            return false
        }
        let row = tile / grid
        let col = tile % grid
        return row == minR || row == maxR || col == minC || col == maxC
    }

    private static func score(_ planes: [[Double]], plane: Int, cell: Int) -> Double {
        guard planes.indices.contains(plane), planes[plane].indices.contains(cell) else { return 0 }
        return planes[plane][cell]
    }

    private static func accumulateHistogram(
        _ lineage: ProductCameraFusionAdaptiveTileLineage,
        histogram: inout ProductCameraFusionEpsilonMarginHistogram
    ) {
        let margin = lineage.fartherMinusCurrentWinner
        if margin <= 0 {
            histogram.lessOrEqualZero += 1
        } else if margin <= 0.01 {
            histogram.upTo0_01 += 1
        } else if margin <= 0.02 {
            histogram.upTo0_02 += 1
        } else if margin <= 0.04 {
            histogram.upTo0_04 += 1
        } else {
            histogram.above0_04 += 1
        }
    }

    private struct CompetingAccumulator {
        var fartherCells = 0
        var beatsBaseline = 0
        var beatsBaselineLosesCurrent = 0
        var minusBaseline = 0.0
        var minusCurrent = 0.0
        var nearerSum = 0.0
        var nearerCount = 0

        mutating func add(
            fartherMinusBaseline: Double,
            fartherMinusCurrent: Double,
            nearerScore: Double?,
            currentWinner: Int
        ) {
            fartherCells += 1
            minusBaseline += fartherMinusBaseline
            minusCurrent += fartherMinusCurrent
            if fartherMinusBaseline > 0 { beatsBaseline += 1 }
            if fartherMinusBaseline > 0, fartherMinusCurrent <= 0 {
                beatsBaselineLosesCurrent += 1
            }
            if let nearerScore, currentWinner == 1 {
                nearerSum += nearerScore
                nearerCount += 1
            }
        }

        func stats() -> ProductCameraFusionCompetingPlaneStats {
            ProductCameraFusionCompetingPlaneStats(
                fartherMappedCells: fartherCells,
                beatsBaseline: beatsBaseline,
                beatsBaselineButLosesCurrentWinner: beatsBaselineLosesCurrent,
                meanFartherMinusBaseline: fartherCells > 0 ? minusBaseline / Double(fartherCells) : 0,
                meanFartherMinusCurrentWinner: fartherCells > 0 ? minusCurrent / Double(fartherCells) : 0,
                meanNearerIfOwning: nearerCount > 0 ? nearerSum / Double(nearerCount) : nil
            )
        }
    }

    private static func accumulateCompeting(
        _ lineage: ProductCameraFusionAdaptiveTileLineage,
        plane: Int,
        frames: [ProductCameraBracketFrameRecord],
        competing: inout CompetingAccumulator
    ) {
        guard frames.indices.contains(plane), frames[plane].role == .fartherFocusPlane
                || frames[plane].role == .optionalFartherFocusPlane else { return }
        competing.add(
            fartherMinusBaseline: lineage.fartherMinusBaseline,
            fartherMinusCurrent: lineage.fartherMinusCurrentWinner,
            nearerScore: lineage.currentWinnerBeforePlane == 1 ? lineage.currentWinnerScore : nil,
            currentWinner: lineage.currentWinnerBeforePlane
        )
    }

    private static func islandRecords(
        plane: Int,
        role: String,
        audit: FocusAudit,
        mask: [Bool]
    ) -> [ProductCameraFusionIslandCullRecord] {
        var seen = Set<Int>()
        var records: [ProductCameraFusionIslandCullRecord] = []
        for cell in 0..<audit.preCullWinners.count
        where audit.preCullWinners[cell] == plane && audit.culled[cell] {
            let size = audit.islandSize[cell]
            if seen.contains(size * 10_000 + cell / max(size, 1)) { continue }
            seen.insert(size * 10_000 + cell / max(size, 1))
            records.append(
                ProductCameraFusionIslandCullRecord(
                    planeIndex: plane,
                    role: role,
                    islandSize: size,
                    subjectCoverage: audit.islandSubjectCoverage[cell],
                    meanWinningMargin: audit.islandMeanMargin[cell],
                    cullReason: "islandSize<\(ProductCameraFusionPolicy.current.minIslandCellsProduct)"
                )
            )
        }
        _ = mask
        return records
    }

    private static func dominantCause(
        planes: [ProductCameraFusionAdaptivePlaneSummary],
        tiles: [ProductCameraFusionAdaptiveTileLineage],
        competing: ProductCameraFusionCompetingPlaneStats
    ) -> ProductCameraFusionAdaptiveDominantCause {
        if tiles.isEmpty { return .mixed }
        let wins = tiles.filter { $0.fate == .stillWinsFusion }.count
        if wins == tiles.count { return .noTrueFineScaleGain }
        var weights: [ProductCameraFusionAdaptiveDominantCause: Int] = [:]
        for tile in tiles {
            switch tile.fate {
            case .stillWinsFusion:
                break
            case .lostToBaselineByEpsilon:
                if tile.scoreCompare.fusionCoarse8x8Delta >= usefulTileImprovement {
                    weights[.fineGridSuppression, default: 0] += 1
                } else if tile.scoreCompare.fusionFineDelta <= 0 {
                    weights[.noTrueFineScaleGain, default: 0] += 1
                } else {
                    weights[.epsilonDominant, default: 0] += 1
                }
            case .lostToExistingAlternate:
                weights[.candidateOrderingDominant, default: 0] += 1
            case .removedByIslandCull:
                weights[.islandCullDominant, default: 0] += 1
            case .outsideFusionSubjectMask:
                weights[.subjectMaskMismatch, default: 0] += 1
            case .splitAcrossFineGrid:
                weights[.coarseGridOverstatement, default: 0] += 1
            case .scoreDefinitionMismatch:
                if abs(tile.scoreCompare.resolutionDelta) >= abs(tile.scoreCompare.tileSizeDelta) {
                    weights[.scoreResolutionMismatch, default: 0] += 1
                } else {
                    weights[.coarseGridOverstatement, default: 0] += 1
                }
            case .registrationShiftMismatch:
                weights[.mixed, default: 0] += 1
            case .invalidCoverage, .mixed:
                weights[.mixed, default: 0] += 1
            }
        }
        if competing.beatsBaselineButLosesCurrentWinner > competing.fartherMappedCells / 2,
           competing.fartherMappedCells > 0 {
            weights[.candidateOrderingDominant, default: 0] += competing.beatsBaselineButLosesCurrentWinner
        }
        _ = planes
        let ranked = weights.sorted { $0.value > $1.value }
        guard let top = ranked.first, top.value > 0 else { return .mixed }
        if ranked.count >= 2, ranked[1].value * 2 >= top.value {
            return .mixed
        }
        return top.key
    }

    // MARK: - Visuals

    private static func writeVisuals(
        sequenceID: UUID,
        cellFates: [ProductCameraFusionAdaptiveTileFate?],
        fusionGrid: Int,
        tiles: [ProductCameraFusionAdaptiveTileLineage],
        bestPixels: [UInt8]?,
        fusedPixels: [UInt8]?,
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) {
        if let image = fateMapImage(cellFates: cellFates, grid: fusionGrid),
           let png = ProductCameraFoundationImageIO.encodePNG(cgImage: image) {
            try? ProductCameraFusionStore.writeEffectivenessFile(
                sequenceID: sequenceID,
                name: fateMapFileName,
                data: png
            )
        }
        guard let bestPixels, width > 0, height > 0, bytesPerRow > 0 else { return }
        let wanted: [ProductCameraFusionAdaptiveTileFate] = [
            .lostToBaselineByEpsilon,
            .removedByIslandCull,
            .lostToExistingAlternate,
            .stillWinsFusion
        ]
        var written = 0
        for fate in wanted {
            guard let tile = tiles.first(where: { $0.fate == fate }) else { continue }
            let rect = CGRect(
                x: tile.adaptiveNormalizedRect[0] * Double(width),
                y: tile.adaptiveNormalizedRect[1] * Double(height),
                width: max(8, tile.adaptiveNormalizedRect[2] * Double(width)),
                height: max(8, tile.adaptiveNormalizedRect[3] * Double(height))
            )
            if let data = ProductCameraFusionQualityEvaluator.cropJPEG(
                pixels: bestPixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                rect: rect
            ) {
                try? ProductCameraFusionStore.writeEffectivenessFile(
                    sequenceID: sequenceID,
                    name: "adaptive-to-fusion-\(fate.rawValue)-best.jpg",
                    data: data
                )
            }
            if let fusedPixels, let data = ProductCameraFusionQualityEvaluator.cropJPEG(
                pixels: fusedPixels,
                width: width,
                height: height,
                bytesPerRow: bytesPerRow,
                rect: rect
            ) {
                try? ProductCameraFusionStore.writeEffectivenessFile(
                    sequenceID: sequenceID,
                    name: "adaptive-to-fusion-\(fate.rawValue)-fused.jpg",
                    data: data
                )
            }
            written += 1
            if written >= 4 { break }
        }
    }

    static func fateMapImage(
        cellFates: [ProductCameraFusionAdaptiveTileFate?],
        grid: Int,
        size: Int = 256
    ) -> CGImage? {
        let bytesPerRow = size * 4
        var pixels = [UInt8](repeating: 0, count: size * bytesPerRow)
        for y in 0..<size {
            for x in 0..<size {
                let col = min(grid - 1, x * grid / max(size, 1))
                let row = min(grid - 1, y * grid / max(size, 1))
                let cell = row * grid + col
                let color = color(for: cellFates.indices.contains(cell) ? cellFates[cell] : nil)
                let i = y * bytesPerRow + x * 4
                pixels[i] = color.0
                pixels[i + 1] = color.1
                pixels[i + 2] = color.2
                pixels[i + 3] = 255
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: size,
            height: size,
            bytesPerRow: bytesPerRow
        )
    }

    private static func color(for fate: ProductCameraFusionAdaptiveTileFate?) -> (UInt8, UInt8, UInt8) {
        switch fate {
        case .stillWinsFusion: return (46, 204, 113)
        case .lostToBaselineByEpsilon: return (230, 126, 34)
        case .lostToExistingAlternate: return (155, 89, 182)
        case .removedByIslandCull: return (192, 57, 43)
        case .outsideFusionSubjectMask: return (127, 140, 141)
        case .splitAcrossFineGrid: return (241, 196, 15)
        case .scoreDefinitionMismatch: return (26, 188, 156)
        case .registrationShiftMismatch: return (211, 84, 0)
        case .invalidCoverage: return (20, 20, 20)
        case .mixed: return (232, 67, 147)
        case .none: return (44, 62, 80)
        }
    }
}
#endif
