#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionWatchdogOwnershipTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testValidationEndThenEffectivenessStallIsNotValidationTimeout() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: seeded.id,
                reason: "validationTimeout"
            )
            Thread.sleep(forTimeInterval: 0.05)
        }
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertNotEqual(result.fallbackReason, "validationTimeout")
        XCTAssertNotEqual(ProductCameraFusionEngine.testingLastTerminalReason, "validationTimeout")
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNotEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertNotNil(analysis.quality)
        XCTAssertNotEqual(analysis.timeoutStage, ProductCameraFusionStage.validate.rawValue)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    func testQualityEndThenABStallKeepsResultOfRecord() throws {
        let seeded = try seedComplementaryOnDisk()
        var lockedRecord: String?
        ProductCameraFusionEngine.testingHoldStage = .focusMapAB
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: seeded.id,
                reason: "validationTimeout"
            )
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        lockedRecord = analysis.quality?.resultOfRecord
        XCTAssertEqual(analysis.resultOfRecord, lockedRecord)
        XCTAssertNotEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertNotNil(analysis.quality)
        XCTAssertEqual(analysis.quality?.resultOfRecord, analysis.resultOfRecord)
    }

    func testRealValidationTimeoutStillOwnsValidationWindow() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingTimeoutPolicy = ProductCameraFusionTimeoutPolicy(
            version: 1,
            overallSeconds: 4,
            validationSeconds: 0.05,
            packagingSeconds: 2,
            proxySeconds: 1
        )
        ProductCameraFusionEngine.testingHoldStage = .validate
        ProductCameraFusionEngine.testingHold = {
            Thread.sleep(forTimeInterval: 0.20)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            timeoutPolicy: ProductCameraFusionEngine.testingTimeoutPolicy ?? .current,
            shouldContinue: { true }
        )
        XCTAssertEqual(ProductCameraFusionEngine.testingLastTerminalReason, "validationTimeout")
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertEqual(analysis.classification, .fusionFailed)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.validate.rawValue)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    func testForceValidationTimeoutUnchanged() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.debugForceValidationTimeout = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertFalse(ProductCameraFusionEngine.debugForceValidationTimeout)
        XCTAssertFalse(result.candidateAccepted)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.validate.rawValue)
        XCTAssertEqual(analysis.validationCompleted, false)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertNil(analysis.quality)
    }

    func testCoreOverallAfterQualityDoesNotCancelDiagnostics() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: seeded.id,
                reason: "overallTimeout"
            )
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNotEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertNotEqual(analysis.fallbackReason, "overallTimeout")
        XCTAssertNotEqual(analysis.diagnosticsTimeoutReason, "overallTimeout")
        XCTAssertNotEqual(analysis.diagnosticsIncomplete, true)
        XCTAssertNotNil(analysis.quality)
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        XCTAssertNotEqual(ProductCameraFusionEngine.testingLastTerminalReason, "validationTimeout")
        XCTAssertNotEqual(ProductCameraFusionEngine.testingLastTerminalReason, "overallTimeout")
        XCTAssertNil(ProductCameraFusionEngine.testingLastDiagnosticsTimeoutReason)
        XCTAssertEqual(analysis.effectiveness?.cancelled, false)
    }

    func testDiagnosticsTimeoutLeavesResultOfRecordAndExportsZIP() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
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
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.effectiveness.rawValue)
        XCTAssertNotNil(analysis.quality)
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        XCTAssertNotEqual(analysis.fallbackReason, "validationTimeout")
        XCTAssertNotEqual(analysis.fallbackReason, "overallTimeout")
        XCTAssertNotEqual(analysis.fallbackReason, "diagnosticsTimeout")
        XCTAssertNotEqual(analysis.classification, .fusionImproved)
        XCTAssertEqual(ProductCameraFusionEngine.testingLastDiagnosticsTimeoutReason, "diagnosticsTimeout")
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

    func testLateDiagnosticCallbacksCannotOverrideCompletedQuality() throws {
        let seeded = try seedComplementaryOnDisk()
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let url = ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
            .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
        let before = try Data(contentsOf: url)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        let record = analysis.resultOfRecord
        let classification = analysis.classification
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "validationTimeout")
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "overallTimeout")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertEqual(try Data(contentsOf: url), before)
        let after = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(after.resultOfRecord, record)
        XCTAssertEqual(after.classification, classification)
        XCTAssertNotEqual(after.fallbackReason, "validationTimeout")
    }

    func testExactOnceOwnershipPreservedAfterQuality() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: seeded.id,
                reason: "validationTimeout"
            )
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: seeded.id,
                reason: "overallTimeout"
            )
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.terminalExactOnce, true)
        XCTAssertNotEqual(analysis.fallbackReason, "validationTimeout")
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
        for (role, classification, lens, data) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), baseline),
            (.nearerFocusPlane, .usefulComplement, 0.34, complement)
        ] as [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data)] {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            let info = ProductCameraFoundationImageIO.encodedInfo(from: data)
            frames.append(
                ProductCameraBracketFrameRecord(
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
                    encodedPixelWidth: info?.pixelWidth ?? 96,
                    encodedPixelHeight: info?.pixelHeight ?? 72,
                    encodedByteSize: data.count,
                    sha256: "test",
                    fileName: role.fileName,
                    metrics: nil,
                    motion: nil,
                    classification: classification,
                    classificationReasons: classification == .usefulComplement ? ["contiguousProductGain=5"] : []
                )
            )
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
