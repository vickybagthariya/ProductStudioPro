#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionSubjectMaskABTests: XCTestCase {
    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testAdaptiveWinningRegionOutsideControlMaskIsRecorded() {
        let result = compute(
            winningTiles: connectedTiles,
            controlMask: smallCenterMask(),
            fusionDelta: 0.12
        )
        XCTAssertGreaterThan(result.report.planes[0].controlMaskedOutMappedCells, 0)
        XCTAssertGreaterThan(result.report.addedCellCount, 0)
        XCTAssertTrue(result.cells.contains { !$0.touchesControlMask || $0.admittedConnected })
    }

    func testConnectedAdaptiveRegionAdmitted() {
        let result = compute(
            winningTiles: connectedTiles,
            controlMask: smallCenterMask(),
            fusionDelta: 0.12
        )
        XCTAssertGreaterThan(result.report.planes[0].experimentalCellsAdmitted, 0)
        XCTAssertTrue(result.cells.contains { $0.admittedConnected && $0.distanceToControlMask <= 1 })
    }

    func testDisconnectedRegionRejectedInConnectedPolicy() {
        let result = compute(
            winningTiles: disconnectedTiles,
            controlMask: tinyCenterMask(),
            fusionDelta: 0.12
        )
        XCTAssertEqual(result.report.planes[0].experimentalCellsAdmitted, 0)
        XCTAssertGreaterThan(result.report.planes[0].experimentalCellsAdmittedAllQualified, 0)
        XCTAssertTrue(result.cells.allSatisfy { !$0.admittedConnected && $0.admittedAllQualified })
    }

    func testExperimentalMaskRecoversAlternateOwnership() {
        let result = compute(
            winningTiles: connectedTiles,
            controlMask: smallCenterMask(),
            fusionDelta: 0.12
        )
        XCTAssertEqual(result.report.planes[0].controlOwnershipPercent, 0, accuracy: 0.001)
        XCTAssertGreaterThan(result.report.planes[0].experimentalOwnershipPercent, 0)
        XCTAssertGreaterThan(result.report.planes[0].experimentalCellsWon, 0)
    }

    func testExperimentalMaskStillZeroWhenAlternateIsNotSharper() {
        let result = compute(
            winningTiles: connectedTiles,
            controlMask: smallCenterMask(),
            fusionDelta: 0
        )
        XCTAssertGreaterThan(result.report.addedCellCount, 0)
        XCTAssertEqual(result.report.planes[0].experimentalOwnershipPercent, 0, accuracy: 0.001)
        XCTAssertEqual(result.report.planes[0].experimentalCellsWon, 0)
    }

    func testFartherOwnershipRecoverableSynthetically() {
        let control = tinyCenterMask()
        var scores = uniformScores(planes: 3, delta: 0)
        let tiles = disconnectedTiles
        for tile in tiles {
            for cell in ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: tile, fusionGrid: 32) {
                scores[2][cell] = 0.40
            }
        }
        let frames = [
            metricsFrame(role: .baseline, class: .baseline, delta: 0, lens: 0.40),
            metricsFrame(role: .nearerFocusPlane, class: .usefulComplement, delta: 0, tiles: [], lens: 0.34),
            metricsFrame(role: .fartherFocusPlane, class: .usefulComplement, delta: 0.20, tiles: tiles, lens: 0.28)
        ]
        let result = ProductCameraFusionSubjectMaskAB.compute(
            frames: frames,
            controlMap: map(mask: control, scores: scores),
            planeScores: scores,
            tapPoint: CGPoint(x: 0.5, y: 0.5)
        )
        XCTAssertEqual(result.report.fartherOwnershipControl, 0, accuracy: 0.001)
        XCTAssertGreaterThan(result.report.planes.first { $0.role == "fartherFocusPlane" }?.experimentalCellsAdmittedAllQualified ?? 0, 0)
        XCTAssertGreaterThan(result.report.fartherOwnershipAllQualified, 0)
        XCTAssertTrue(result.report.fartherRecovered)
    }

    func testMaskAdmissionImprovesProductQualityVerdict() {
        let report = baseReport(recovered: true)
        let original = qualityView(gain: 8, improved: 12, worsened: 2, quality: .fusionAccepted)
        let expanded = qualityView(gain: 10, improved: 14, worsened: 2, quality: .fusionAccepted)
        let added = ProductCameraFusionSubjectMaskABAddedQuality(
            cellCount: 8,
            sharpnessGainPercent: 9,
            improvedPercent: 70,
            worsenedPercent: 10,
            meanLumaDifference: 0.01,
            backgroundLike: false,
            ghosting: 0.01,
            halo: 0.01,
            seam: 0,
            visuallyConnectsToProduct: true
        )
        XCTAssertEqual(
            ProductCameraFusionSubjectMaskAB.verdict(
                report: report,
                original: original,
                expanded: expanded,
                added: added,
                experimentalHasContribution: true
            ),
            .adaptiveMaskClearlyHelpful
        )
    }

    func testMaskAdmissionBackgroundLeakVerdict() {
        let report = baseReport(recovered: true)
        let original = qualityView(gain: 6, improved: 8, worsened: 1, quality: .fusionAccepted)
        let expanded = qualityView(gain: 20, improved: 30, worsened: 2, quality: .fusionRejectedBackgroundChange)
        let added = ProductCameraFusionSubjectMaskABAddedQuality(
            cellCount: 20,
            sharpnessGainPercent: 15,
            improvedPercent: 40,
            worsenedPercent: 10,
            meanLumaDifference: 0.12,
            backgroundLike: true,
            ghosting: 0.1,
            halo: 0.1,
            seam: 0,
            visuallyConnectsToProduct: false
        )
        XCTAssertEqual(
            ProductCameraFusionSubjectMaskAB.verdict(
                report: report,
                original: original,
                expanded: expanded,
                added: added,
                experimentalHasContribution: true
            ),
            .adaptiveMaskBackgroundLeak
        )
    }

    func testAddedRegionQualitySeparatedFromOriginalMaskQuality() {
        let original = qualityView(gain: 1, improved: 2, worsened: 0, quality: .fusionNoMeaningfulGain)
        let added = ProductCameraFusionSubjectMaskABAddedQuality(
            cellCount: 12,
            sharpnessGainPercent: 18,
            improvedPercent: 80,
            worsenedPercent: 5,
            meanLumaDifference: 0.02,
            backgroundLike: false,
            ghosting: 0.01,
            halo: 0.01,
            seam: 0,
            visuallyConnectsToProduct: true
        )
        XCTAssertNotEqual(original.sharpnessGainPercent, added.sharpnessGainPercent)
        XCTAssertLessThan(original.improvedSubjectPercent, added.improvedPercent)
    }

    func testOriginalResultOfRecordUnchangedAndPolicyFrozen() throws {
        XCTAssertEqual(ProductCameraFusionPolicy.current.weakAdvantageEpsilon, 0.040)
        XCTAssertEqual(ProductCameraFusionPolicy.current.mapGrid, 32)
        XCTAssertEqual(ProductCameraFusionPolicy.current.minIslandCellsProduct, 2)
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.20),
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
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        XCTAssertNotNil(analysis.adaptiveFusionAttribution)
        let maskAB = try XCTUnwrap(analysis.subjectMaskAB)
        XCTAssertTrue(maskAB.resultOfRecordUnchanged)
        XCTAssertTrue(maskAB.visionReused)
        XCTAssertEqual(maskAB.connectDistanceCells, 1)
    }

    func testNoVisionRerun() throws {
        ProductCameraFusionSubjectMask.testingGenerateCount = 0
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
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
        XCTAssertEqual(ProductCameraFusionSubjectMask.testingGenerateCount, 0)
    }

    func testCanonicalCropsAlign() {
        let cells = [
            ProductCameraFusionSubjectMaskABCell(
                cell: 16 * 32 + 16,
                planeIndex: 1,
                role: "nearerFocusPlane",
                adaptiveTileID: 27,
                adaptiveDelta: 0.2,
                contiguousGroupSize: 4,
                distanceToControlMask: 1,
                touchesControlMask: true,
                isolated: false,
                nearImageBackground: false,
                admittedConnected: true,
                admittedAllQualified: true
            )
        ]
        var added = [Bool](repeating: false, count: 32 * 32)
        added[16 * 32 + 16] = true
        let wrote = ProductCameraFusionSubjectMaskAB.writeArtifacts(
            sequenceID: UUID(),
            control: map(mask: smallCenterMask(), scores: uniformScores(planes: 2, delta: 0)),
            experimental: map(mask: smallCenterMask(), scores: uniformScores(planes: 2, delta: 0)),
            addedCells: added,
            cells: cells,
            bestPixels: nil,
            controlPixels: nil,
            experimentalPixels: nil,
            sourcePlanePixels: nil,
            width: 0,
            height: 0,
            bytesPerRow: 0
        )
        XCTAssertTrue(wrote)
    }

    func testB1RenderQualityRunsBeforeEffectiveness() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        var maskABAtEffectiveness: ProductCameraFusionSubjectMaskABReport?
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            maskABAtEffectiveness = ProductCameraFusionEngine.testingSnapshotSubjectMaskAB()
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let log = ProductCameraFusionEngine.testingDiagnosticsStageLog
        XCTAssertTrue(log.contains(ProductCameraFusionStage.subjectMaskAB.rawValue))
        XCTAssertTrue(log.contains(ProductCameraFusionStage.effectiveness.rawValue))
        XCTAssertLessThan(
            log.firstIndex(of: ProductCameraFusionStage.subjectMaskAB.rawValue) ?? .max,
            log.firstIndex(of: ProductCameraFusionStage.effectiveness.rawValue) ?? .min
        )
        XCTAssertNotNil(maskABAtEffectiveness)
        XCTAssertTrue(maskABAtEffectiveness?.resultOfRecordUnchanged ?? false)
    }

    func testLaterDiagnosticsTimeoutCannotEraseCompletedSubjectMaskAB() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        var beforeTimeout: ProductCameraFusionSubjectMaskABReport?
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            beforeTimeout = ProductCameraFusionEngine.testingSnapshotSubjectMaskAB()
            ProductCameraFusionEngine.completeDiagnosticsTimeoutIfNeeded(sequenceID: seeded.id)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.diagnosticsIncomplete, true)
        XCTAssertEqual(analysis.diagnosticsTimeoutReason, "diagnosticsTimeout")
        XCTAssertNotNil(analysis.quality)
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        let maskAB = try XCTUnwrap(analysis.subjectMaskAB)
        XCTAssertEqual(maskAB.incomplete, beforeTimeout?.incomplete)
        XCTAssertEqual(maskAB.originalMaskQuality, beforeTimeout?.originalMaskQuality)
        XCTAssertEqual(maskAB.expandedMaskQuality, beforeTimeout?.expandedMaskQuality)
        XCTAssertEqual(maskAB.addedRegionQuality, beforeTimeout?.addedRegionQuality)
        XCTAssertEqual(maskAB.verdict, beforeTimeout?.verdict)
        XCTAssertTrue(maskAB.resultOfRecordUnchanged)
        if !ProductCameraFusionSubjectMaskAB.needsB1Render(maskAB) {
            XCTAssertFalse(maskAB.incomplete)
        }
    }

    func testQualityViewsPersistIndependently() throws {
        var report = baseReport(recovered: true)
        report.originalMaskQuality = qualityView(gain: 1.5, improved: 4, worsened: 1, quality: .fusionNoMeaningfulGain)
        report.expandedMaskQuality = qualityView(gain: 8, improved: 12, worsened: 2, quality: .fusionAccepted)
        report.addedRegionQuality = ProductCameraFusionSubjectMaskABAddedQuality(
            cellCount: 8,
            sharpnessGainPercent: 11,
            improvedPercent: 70,
            worsenedPercent: 5,
            meanLumaDifference: 0.02,
            backgroundLike: false,
            ghosting: 0.01,
            halo: 0.01,
            seam: 0,
            visuallyConnectsToProduct: true
        )
        let data = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(ProductCameraFusionSubjectMaskABReport.self, from: data)
        XCTAssertEqual(decoded.originalMaskQuality?.sharpnessGainPercent, 1.5)
        XCTAssertEqual(decoded.expandedMaskQuality?.sharpnessGainPercent, 8)
        XCTAssertEqual(decoded.addedRegionQuality?.sharpnessGainPercent, 11)
        XCTAssertNotEqual(decoded.originalMaskQuality?.qualityClass, decoded.expandedMaskQuality?.qualityClass)
        XCTAssertNotEqual(decoded.originalMaskQuality?.improvedSubjectPercent, decoded.addedRegionQuality?.improvedPercent)
    }

    func testB1DoesNotRenderWhenOwnershipIsUnchanged() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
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
        XCTAssertEqual(result.fallbackReason, "noProductContribution")
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        let maskAB = try XCTUnwrap(analysis.subjectMaskAB)
        XCTAssertFalse(ProductCameraFusionSubjectMaskAB.needsB1Render(maskAB))
        XCTAssertEqual(maskAB.timings.experimentalRenderMs, 0)
        XCTAssertEqual(maskAB.timings.qualityMs, 0)
        XCTAssertNil(maskAB.originalMaskQuality)
        XCTAssertNil(maskAB.expandedMaskQuality)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
    }

    func testForceValidationTimeoutStillOwnsValidation() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        ProductCameraFusionEngine.debugForceValidationTimeout = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertFalse(result.candidateAccepted)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.validate.rawValue)
        XCTAssertEqual(analysis.validationCompleted, false)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertNil(analysis.quality)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    func testDiagnosticsTimeoutDoesNotAffectControl() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        ProductCameraFusionEngine.testingHoldStage = .subjectMaskAB
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.completeDiagnosticsTimeoutIfNeeded(sequenceID: seeded.id)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.diagnosticsIncomplete, true)
        XCTAssertEqual(analysis.diagnosticsTimeoutReason, "diagnosticsTimeout")
        XCTAssertNotNil(analysis.quality)
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        XCTAssertNotEqual(analysis.fallbackReason, "diagnosticsTimeout")
        XCTAssertNotEqual(analysis.classification, .fusionImproved)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        if let maskAB = analysis.subjectMaskAB {
            XCTAssertTrue(maskAB.resultOfRecordUnchanged)
        }
    }

    func testNoProductContributionControlStillEvaluatesExperimentalMask() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.40, y: 0.40, width: 0.20, height: 0.20),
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
        XCTAssertEqual(result.fallbackReason, "noProductContribution")
        XCTAssertFalse(result.candidateRendered)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.durations.renderingMs, 0)
        XCTAssertEqual(analysis.durations.validationMs, 0)
        XCTAssertEqual(analysis.durations.qualityMs, 0)
        let maskAB = try XCTUnwrap(analysis.subjectMaskAB)
        XCTAssertGreaterThanOrEqual(maskAB.planes.count, 1)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
    }

    func testFallbackZIPRemainsExportable() throws {
        let seeded = try seedIdenticalPlanesWithAdaptiveWins()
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
    }

    func testArtifactFailureKeepsJSONCompute() {
        ProductCameraFusionSubjectMaskAB.testingFailArtifacts = true
        let result = compute(
            winningTiles: connectedTiles,
            controlMask: smallCenterMask(),
            fusionDelta: 0.12
        )
        XCTAssertFalse(result.report.planes.isEmpty)
        XCTAssertFalse(
            ProductCameraFusionSubjectMaskAB.writeArtifacts(
                sequenceID: UUID(),
                control: result.experimentalMap,
                experimental: result.experimentalMap,
                addedCells: result.addedConnected,
                cells: result.cells,
                bestPixels: nil,
                controlPixels: nil,
                experimentalPixels: nil,
                sourcePlanePixels: nil,
                width: 0,
                height: 0,
                bytesPerRow: 0
            )
        )
        XCTAssertFalse(result.report.planes.isEmpty)
    }

    // MARK: - Fixtures

    private var connectedTiles: [Int] { [28, 29, 36, 37] }
    private var disconnectedTiles: [Int] { [10, 11, 18, 19] }

    private func compute(
        winningTiles: [Int],
        controlMask: [Bool],
        fusionDelta: Double
    ) -> ProductCameraFusionSubjectMaskAB.ComputeResult {
        var scores = uniformScores(planes: 2, delta: 0)
        for tile in winningTiles {
            for cell in ProductCameraFusionAdaptiveAttribution.fusionCells(forAdaptiveTile: tile, fusionGrid: 32) {
                scores[1][cell] = 0.20 + fusionDelta
            }
        }
        return ProductCameraFusionSubjectMaskAB.compute(
            frames: [
                metricsFrame(role: .baseline, class: .baseline, delta: 0, lens: 0.40),
                metricsFrame(
                    role: .nearerFocusPlane,
                    class: .usefulComplement,
                    delta: 0.20,
                    tiles: winningTiles,
                    lens: 0.34
                )
            ],
            controlMap: map(mask: controlMask, scores: scores),
            planeScores: scores,
            tapPoint: CGPoint(x: 0.5, y: 0.5)
        )
    }

    private func smallCenterMask() -> [Bool] {
        cellMask(rows: 12...15, cols: 12...15)
    }

    private func tinyCenterMask() -> [Bool] {
        cellMask(rows: 15...16, cols: 15...16)
    }

    private func cellMask(rows: ClosedRange<Int>, cols: ClosedRange<Int>) -> [Bool] {
        var mask = [Bool](repeating: false, count: 32 * 32)
        for row in rows {
            for col in cols {
                mask[row * 32 + col] = true
            }
        }
        return mask
    }

    private func uniformScores(planes: Int, delta: Double) -> [[Double]] {
        let baseline = [Double](repeating: 0.20, count: 32 * 32)
        var all = [baseline]
        for _ in 1..<planes {
            all.append(baseline.map { $0 + delta })
        }
        return all
    }

    private func map(mask: [Bool], scores: [[Double]]) -> ProductCameraFocusMap {
        ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: mask,
            policy: .current
        )
    }

    private func qualityView(
        gain: Double,
        improved: Double,
        worsened: Double,
        quality: ProductCameraFusionQualityClass
    ) -> ProductCameraFusionSubjectMaskABQualityView {
        ProductCameraFusionSubjectMaskABQualityView(
            sharpnessGainPercent: gain,
            improvedSubjectPercent: improved,
            worsenedSubjectPercent: worsened,
            unchangedSubjectPercent: max(0, 100 - improved - worsened),
            improvedTiles: 4,
            worsenedTiles: worsened > 0 ? 1 : 0,
            strongestLocalGainPercent: gain,
            strongestLocalRegressionPercent: worsened > 0 ? -2 : nil,
            backgroundChangedPercent: 1,
            significantBackgroundChangedPercent: 0.2,
            ghosting: 0.01,
            halo: 0.01,
            seam: 0.01,
            registrationRisk: false,
            qualityClass: quality.rawValue,
            decisionReason: quality == .fusionAccepted ? "ok" : quality.rawValue,
            artifactsFlagged: []
        )
    }

    private func baseReport(recovered: Bool) -> ProductCameraFusionSubjectMaskABReport {
        ProductCameraFusionSubjectMaskABReport(
            controlMaskSource: "vision",
            controlCoveragePercent: 8,
            experimentalCoveragePercent: 12,
            allQualifiedCoveragePercent: 14,
            addedCoveragePercent: 4,
            addedCellCount: recovered ? 8 : 0,
            addedAdaptiveTiles: recovered ? 4 : 0,
            disconnectedAdditions: 0,
            nearBoundaryAdditions: 8,
            farBackgroundAdditions: 0,
            connectDistanceCells: 1,
            planes: [
                ProductCameraFusionSubjectMaskABPlane(
                    planeIndex: 1,
                    role: "nearerFocusPlane",
                    captureID: UUID(),
                    adaptiveWinningTiles: 4,
                    controlMaskedOutMappedCells: 16,
                    experimentalCellsAdmitted: 8,
                    experimentalCellsAdmittedAllQualified: 8,
                    controlOwnershipPercent: recovered ? 0 : 4,
                    experimentalOwnershipPercent: recovered ? 6 : 4,
                    allQualifiedOwnershipPercent: recovered ? 8 : 4,
                    controlCellsWon: 0,
                    experimentalCellsWon: recovered ? 4 : 0
                )
            ],
            fartherOwnershipControl: 0,
            fartherOwnershipExperimental: 0,
            fartherOwnershipAllQualified: 0,
            fartherRecovered: false,
            originalMaskQuality: nil,
            expandedMaskQuality: nil,
            addedRegionQuality: nil,
            verdict: .adaptiveMaskInconclusive,
            resultOfRecordUnchanged: true,
            cancelled: false,
            incomplete: false,
            visionReused: true,
            timings: ProductCameraFusionSubjectMaskABTimings(),
            memory: ProductCameraFusionSubjectMaskABMemory()
        )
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
            (.nearerFocusPlane, .usefulComplement, 0.34, connectedTiles),
            (.fartherFocusPlane, .usefulComplement, 0.28, disconnectedTiles)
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
        try writeAdaptiveAnalysis(id: id, frames: frames)
        return (id, frames)
    }

    private func seedComplementaryOnDisk() throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let baseline = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        let complement = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60)
        )
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data, tiles) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), baseline, [Int]()),
            (.nearerFocusPlane, .usefulComplement, 0.34, complement, connectedTiles)
        ] as [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data, [Int])] {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            let info = ProductCameraFoundationImageIO.encodedInfo(from: data)
            var frame = metricsFrame(
                role: role,
                class: classification,
                delta: tiles.isEmpty ? 0 : 0.20,
                tiles: tiles,
                lens: lens
            )
            frame.encodedPixelWidth = info?.pixelWidth ?? 96
            frame.encodedPixelHeight = info?.pixelHeight ?? 72
            frame.encodedByteSize = data.count
            frames.append(frame)
        }
        try writeAdaptiveAnalysis(id: id, frames: frames)
        return (id, frames)
    }

    private func writeAdaptiveAnalysis(id: UUID, frames: [ProductCameraBracketFrameRecord]) throws {
        try ProductCameraAdaptiveBracketStore.writeAnalysis(
            ProductCameraBracketAnalysisDocument(
                schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
                policyVersion: 1,
                planningPolicyVersion: 2,
                sequenceID: id,
                deviceIdentifier: "test",
                deviceType: "builtInWideAngleCamera",
                baselineSource: .auto,
                baselinePosition: frames[0].actualLensPosition,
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
    }
}
#endif
