#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionAdaptiveAttributionTests: XCTestCase {
    func testExactEightByEightToThirtyTwoMapping() {
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        XCTAssertEqual(cells.count, 16)
        XCTAssertEqual(
            cells,
            [0, 1, 2, 3, 32, 33, 34, 35, 64, 65, 66, 67, 96, 97, 98, 99]
        )
        let mid = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 9, fusionGrid: 32)
        // tile 9 = row 1 col 1 → fusion rows 4...7, cols 4...7
        XCTAssertEqual(mid.count, 16)
        XCTAssertEqual(mid.first, 4 * 32 + 4)
        XCTAssertEqual(mid.last, 7 * 32 + 7)
        let rect = ProductCameraFusionAdaptiveAttribution.adaptiveNormalizedRect(tile: 0)
        XCTAssertEqual(rect, [0, 0, 0.125, 0.125])
    }

    func testAdaptiveCoarseWinSurvivesAllFusionCells() {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: 0.12,
            winningTiles: [0],
            mask: true
        )
        XCTAssertEqual(report.tiles.count, 1)
        XCTAssertEqual(report.tiles[0].fate, .stillWinsFusion)
        XCTAssertEqual(report.tiles[0].fusionCells.count, 16)
        XCTAssertGreaterThan(report.planes[0].fusionCellsStillWon, 0)
        XCTAssertEqual(report.resultOfRecordUnchanged, true)
    }

    func testCoarseWinSplitsIntoSubThresholdFineCells() {
        var scores = uniformScores(planes: 2, delta: 0)
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        for (index, cell) in cells.enumerated() {
            scores[1][cell] = index < 2 ? 0.32 : 0.20
        }
        let report = analyze(adaptiveDelta: 0.20, winningTiles: [0], scores: scores)
        XCTAssertEqual(report.tiles[0].fate, .splitAcrossFineGrid)
        XCTAssertGreaterThan(report.planes[0].splitIntoSubThresholdCells, 0)
        XCTAssertEqual(report.fateCounts[ProductCameraFusionAdaptiveTileFate.splitAcrossFineGrid.rawValue], 1)
    }

    func testLostByEpsilon() {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: 0.025,
            winningTiles: [0],
            mask: true
        )
        XCTAssertEqual(report.tiles[0].fate, .lostToBaselineByEpsilon)
        XCTAssertGreaterThan(report.epsilonMarginHistogram.upTo0_04, 0)
        XCTAssertGreaterThan(report.tiles[0].wonBeforeEpsilonCount, 0)
        XCTAssertGreaterThan(report.tiles[0].removedByEpsilonCount, 0)
        XCTAssertEqual(report.tiles[0].fusionDeltaNonPositiveCount, 0)
        XCTAssertTrue(report.tiles[0].cells.contains { $0.removedByEpsilon && $0.alternateMinusBaseline > 0 })
    }

    func testLostByIslandCull() {
        var scores = uniformScores(planes: 2, delta: 0)
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        scores[1][cells[0]] = 0.40
        let report = analyze(adaptiveDelta: 0.20, winningTiles: [0], scores: scores)
        XCTAssertEqual(report.tiles[0].fate, .removedByIslandCull)
        XCTAssertFalse(report.islands.isEmpty)
        XCTAssertEqual(report.islands[0].islandSize, 1)
        XCTAssertGreaterThan(report.tiles[0].removedByIslandCount, 0)
        XCTAssertTrue(report.tiles[0].cells.contains { $0.survivedEpsilon && $0.removedByIsland })
    }

    func testOutsideFusionSubjectMask() {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: 0.12,
            winningTiles: [0],
            mask: false
        )
        XCTAssertEqual(report.tiles[0].fate, .outsideFusionSubjectMask)
        XCTAssertEqual(report.planes[0].outsideSubjectMask, 16)
        XCTAssertTrue(report.tiles[0].cells.allSatisfy { $0.fate == .outsideFusionSubjectMask })
    }

    func testLostToEarlierAlternate() {
        var scores = uniformScores(planes: 3, delta: 0)
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        for cell in cells {
            scores[1][cell] = 0.40
            scores[2][cell] = 0.36
        }
        let frames = [
            metricsFrame(role: .baseline, class: .baseline, delta: 0),
            metricsFrame(role: .nearerFocusPlane, class: .usefulComplement, delta: 0.20, tiles: []),
            metricsFrame(role: .fartherFocusPlane, class: .usefulComplement, delta: 0.20, tiles: [0])
        ]
        let nearerOnly = [
            metricsFrame(role: .baseline, class: .baseline, delta: 0),
            metricsFrame(role: .nearerFocusPlane, class: .baseline, delta: 0, tiles: []),
            metricsFrame(role: .fartherFocusPlane, class: .usefulComplement, delta: 0.20, tiles: [0])
        ]
        let report = ProductCameraFusionAdaptiveAttribution.analyze(
            sequenceID: nil,
            frames: nearerOnly,
            focusMap: map(mask: true, scores: scores),
            planeScores: scores
        )
        XCTAssertEqual(report.tiles[0].fate, .lostToExistingAlternate)
        XCTAssertEqual(report.tiles[0].currentWinnerBeforePlane, 1)
        XCTAssertGreaterThan(report.tiles[0].displacedByAlternateCount, 0)
        XCTAssertTrue(report.tiles[0].cells.contains { $0.displacedByAlternate })
        _ = frames
    }

    func testScoreDefinitionMismatch() {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: -0.05,
            winningTiles: [0],
            mask: true
        )
        XCTAssertEqual(report.tiles[0].fate, .scoreDefinitionMismatch)
        XCTAssertGreaterThan(report.tiles[0].fusionDeltaNonPositiveCount, 0)
        XCTAssertEqual(report.tiles[0].removedByEpsilonCount, 0)
        XCTAssertTrue(report.tiles[0].cells.allSatisfy { $0.fusionDeltaNonPositive })
    }

    func testMixedFate() {
        var scores = uniformScores(planes: 2, delta: 0.12)
        var mask = [Bool](repeating: true, count: 32 * 32)
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        for cell in cells.prefix(8) {
            mask[cell] = false
        }
        let report = analyze(adaptiveDelta: 0.20, winningTiles: [0], scores: scores, productMask: mask)
        XCTAssertTrue(report.tiles[0].fate == .mixed || report.tiles[0].fate == .splitAcrossFineGrid)
        XCTAssertGreaterThan(report.tiles[0].cellFateCounts.count, 1)
    }

    func testFartherBeatsBaselineButLosesCurrentWinner() {
        var scores = uniformScores(planes: 3, delta: 0)
        let cells = ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: 0, fusionGrid: 32)
        for cell in cells {
            scores[1][cell] = 0.42
            scores[2][cell] = 0.28
        }
        let frames = [
            metricsFrame(role: .baseline, class: .baseline, delta: 0),
            metricsFrame(role: .nearerFocusPlane, class: .duplicatePlane, delta: 0, tiles: []),
            metricsFrame(role: .fartherFocusPlane, class: .usefulComplement, delta: 0.20, tiles: [0])
        ]
        let report = ProductCameraFusionAdaptiveAttribution.analyze(
            sequenceID: nil,
            frames: frames,
            focusMap: map(mask: true, scores: scores),
            planeScores: scores
        )
        XCTAssertEqual(report.tiles[0].fate, .lostToExistingAlternate)
        XCTAssertGreaterThan(report.tiles[0].fartherMinusBaseline, 0)
        XCTAssertLessThanOrEqual(report.tiles[0].fartherMinusCurrentWinner, 0.040)
        XCTAssertGreaterThan(report.competingPlane.beatsBaselineButLosesCurrentWinner, 0)
    }

    func testFateCountsSumToAdaptiveWins() {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: 0.12,
            winningTiles: [0, 1, 8],
            mask: true
        )
        let summed = report.fateCounts.values.reduce(0, +)
        XCTAssertEqual(summed, report.tiles.count)
        XCTAssertEqual(summed, 3)
        XCTAssertEqual(report.planes[0].adaptiveWinningTiles, 3)
        let planeSum = report.planes[0].fateCounts.values.reduce(0, +)
        XCTAssertEqual(planeSum, 3)
    }

    func testDiagnosticsDoNotAlterResultOfRecord() throws {
        let report = analyze(
            adaptiveDelta: 0.20,
            fusionDelta: 0.025,
            winningTiles: [0],
            mask: true
        )
        XCTAssertTrue(report.resultOfRecordUnchanged)
        XCTAssertEqual(report.cancelled, false)
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let baseline = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        let complement = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60)
        )
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), baseline),
            (.nearerFocusPlane, .usefulComplement, 0.34, complement)
        ] as [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data)] {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            let info = ProductCameraFoundationImageIO.encodedInfo(from: data)
            var frame = metricsFrame(
                role: role,
                class: classification,
                delta: role == .baseline ? 0 : 0.20,
                tiles: role == .baseline ? [] : [0],
                lens: lens
            )
            frame.encodedPixelWidth = info?.pixelWidth ?? 96
            frame.encodedPixelHeight = info?.pixelHeight ?? 72
            frame.encodedByteSize = data.count
            frames.append(frame)
        }
        try ProductCameraAdaptiveBracketStore.writeAnalysis(
            ProductCameraBracketAnalysisDocument(
                schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
                policyVersion: 1,
                planningPolicyVersion: 2,
                sequenceID: id,
                deviceIdentifier: "test",
                deviceType: "builtInWideAngleCamera",
                baselineSource: .auto,
                baselinePosition: 0.4,
                focusPoint: "0.50,0.50",
                plannedPositions: frames.map(\.requestedLensPosition),
                actualPositions: frames.map(\.actualLensPosition),
                frames: frames,
                bestSingleCaptureID: frames[0].captureID,
                bestSingleReason: "validBaseline",
                beginResidentMB: 200,
                peakResidentMB: 210,
                preCleanupResidentMB: 210,
                postCleanupResidentMB: 205,
                endingResidentMB: 205,
                residentDeltaFromBeginMB: 10,
                userVisibleDurationMs: 4000,
                diagnosticCompletionDurationMs: 200,
                totalDurationMs: 4200,
                cancellationReason: nil,
                fallbackReason: nil,
                completed: true
            )
        )
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        let result = ProductCameraFusionEngine.run(
            sequenceID: id,
            frames: frames,
            bestSingleID: frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: id))
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        if let quality = analysis.quality {
            XCTAssertEqual(analysis.resultOfRecord, quality.resultOfRecord)
        }
        let attribution = try XCTUnwrap(analysis.adaptiveFusionAttribution)
        XCTAssertTrue(attribution.resultOfRecordUnchanged)
        XCTAssertTrue(attribution.computedAfterFocusMap)
        XCTAssertEqual(result.classification, analysis.classification)
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
    }

    func testZeroFusionOwnershipStillWritesAttributionWithoutRender() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionNoMeaningfulGain)
        XCTAssertEqual(result.fallbackReason, "noProductContribution")
        XCTAssertFalse(result.candidateRendered)
        XCTAssertFalse(result.candidateAccepted)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.classification, .fusionNoMeaningfulGain)
        XCTAssertEqual(analysis.fallbackReason, "noProductContribution")
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertNil(analysis.validation)
        XCTAssertNil(analysis.quality)
        XCTAssertEqual(analysis.durations.renderingMs, 0)
        XCTAssertEqual(analysis.durations.validationMs, 0)
        XCTAssertEqual(analysis.durations.qualityMs, 0)
        let attribution = try XCTUnwrap(analysis.adaptiveFusionAttribution)
        XCTAssertTrue(attribution.computedAfterFocusMap)
        XCTAssertFalse(attribution.tiles.isEmpty)
        XCTAssertEqual(attribution.resultOfRecordUnchanged, true)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
    }

    func testArtifactFailureKeepsComputedAttributionJSON() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionAdaptiveAttribution.testingFailArtifacts = true
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.fallbackReason, "noProductContribution")
        let attribution = try XCTUnwrap(analysis.adaptiveFusionAttribution)
        XCTAssertFalse(attribution.tiles.isEmpty)
        XCTAssertTrue(attribution.artifactsFailed)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
    }

    func testNoProductContributionWithAttributionRemainsExportable() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: seeded.id))
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: seeded.id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        ProductCameraAdaptiveBracketStore.finishPackaging(seeded.id, completed: true)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), seeded.id)
        XCTAssertNoThrow(try ProductCameraFocusPlaneStore.makeShareZip())
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
    }

    // MARK: - Fixtures

    private func analyze(
        adaptiveDelta: Double,
        fusionDelta: Double = 0,
        winningTiles: [Int],
        mask: Bool = true,
        scores: [[Double]]? = nil,
        productMask: [Bool]? = nil
    ) -> ProductCameraFusionAdaptiveAttributionReport {
        let planeScores = scores ?? uniformScores(planes: 2, delta: fusionDelta)
        return ProductCameraFusionAdaptiveAttribution.analyze(
            sequenceID: nil,
            frames: [
                metricsFrame(role: .baseline, class: .baseline, delta: 0),
                metricsFrame(
                    role: .nearerFocusPlane,
                    class: .usefulComplement,
                    delta: adaptiveDelta,
                    tiles: winningTiles
                )
            ],
            focusMap: map(mask: mask, scores: planeScores, productMask: productMask),
            planeScores: planeScores
        )
    }

    private func uniformScores(planes: Int, delta: Double) -> [[Double]] {
        let baseline = [Double](repeating: 0.20, count: 32 * 32)
        var all = [baseline]
        for _ in 1..<planes {
            all.append(baseline.map { $0 + delta })
        }
        return all
    }

    private func map(mask: Bool, scores: [[Double]], productMask: [Bool]? = nil) -> ProductCameraFocusMap {
        let built = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: productMask ?? [Bool](repeating: mask, count: 32 * 32),
            policy: .current
        )
        return built
    }

    private func metricsFrame(
        role: ProductCameraBracketRole,
        class classification: ProductCameraBracketClassification,
        delta: Double,
        tiles: [Int] = [],
        lens: Float = 0.4
    ) -> ProductCameraBracketFrameRecord {
        var tileMap = [Double](repeating: 0.20, count: 64)
        for tile in tiles {
            tileMap[tile] = 0.20 + delta
        }
        return ProductCameraBracketFrameRecord(
            captureID: UUID(),
            role: role,
            requestedLensPosition: lens,
            actualLensPosition: lens,
            settleResult: "settled",
            settleElapsedMs: 1,
            settleStableMs: 1,
            focusLockElapsedMs: 1,
            exposure: ProductCameraBracketExposureSample(
                iso: 64,
                exposureDurationSeconds: 0.01,
                exposureBias: 0,
                whiteBalanceRed: 1,
                whiteBalanceGreen: 1,
                whiteBalanceBlue: 1,
                exposureMode: "locked",
                whiteBalanceMode: "locked"
            ),
            encodedPixelWidth: 64,
            encodedPixelHeight: 64,
            encodedByteSize: 100,
            sha256: "test",
            fileName: role.fileName,
            metrics: ProductCameraBracketFrameMetrics(
                fullFrameSharpness: 0.3,
                centerSharpness: 0.3,
                tileMedian: 0.3,
                tileMin: 0.1,
                tileMax: 0.8,
                tileMap: tileMap,
                tileGrid: 8,
                productRegionScore: 0.3,
                edgeDetailCoverage: 0.4,
                saturationClipPercent: 0,
                extremelyDarkPercent: 0,
                globalDefocusScore: 0.2,
                analyzedWidth: 64,
                analyzedHeight: 64,
                proxyWidth: 64,
                proxyHeight: 64,
                analysisMs: 1
            ),
            motion: nil,
            classification: classification,
            classificationReasons: []
        )
    }

    private func seedIdenticalPlanesWithAdaptiveWins() throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let jpeg = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, tiles) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), [Int]()),
            (.nearerFocusPlane, .usefulComplement, 0.34, [0, 1, 8]),
            (.fartherFocusPlane, .usefulComplement, 0.28, [2, 3, 10])
        ] as [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, [Int])] {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: jpeg)
            try ProductCameraAdaptiveBracketStore.writeTileMap(
                sequenceID: id,
                role: role,
                data: Data("tile-map".utf8)
            )
            let info = ProductCameraFoundationImageIO.encodedInfo(from: jpeg)
            var frame = metricsFrame(
                role: role,
                class: classification,
                delta: tiles.isEmpty ? 0 : 0.20,
                tiles: tiles,
                lens: lens
            )
            frame.encodedPixelWidth = info?.pixelWidth ?? 96
            frame.encodedPixelHeight = info?.pixelHeight ?? 72
            frame.encodedByteSize = jpeg.count
            frames.append(frame)
        }
        try ProductCameraAdaptiveBracketStore.writeAnalysis(
            ProductCameraBracketAnalysisDocument(
                schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
                policyVersion: 1,
                planningPolicyVersion: 2,
                sequenceID: id,
                deviceIdentifier: "test",
                deviceType: "builtInWideAngleCamera",
                baselineSource: .auto,
                baselinePosition: 0.4,
                focusPoint: "0.50,0.50",
                plannedPositions: frames.map(\.requestedLensPosition),
                actualPositions: frames.map(\.actualLensPosition),
                frames: frames,
                bestSingleCaptureID: frames[0].captureID,
                bestSingleReason: "validBaseline",
                beginResidentMB: 200,
                peakResidentMB: 210,
                preCleanupResidentMB: 210,
                postCleanupResidentMB: 205,
                endingResidentMB: 205,
                residentDeltaFromBeginMB: 10,
                userVisibleDurationMs: 4000,
                diagnosticCompletionDurationMs: 200,
                totalDurationMs: 4200,
                cancellationReason: nil,
                fallbackReason: nil,
                completed: true
            )
        )
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        return (id, frames)
    }
}
#endif
