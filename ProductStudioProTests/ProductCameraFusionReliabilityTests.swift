#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionReliabilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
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
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    func testAdaptiveTargetIsPassedToFocusAndMaskGeneration() {
        let engine = ProductCameraAdaptiveBracketEngine()
        XCTAssertTrue(engine.beginAdaptiveWithSubjectTarget(point: CGPoint(x: 0.37, y: 0.58)))
        XCTAssertEqual(engine.coordinator.testingTapPoint?.x ?? -1, 0.37, accuracy: 0.0001)
        XCTAssertEqual(engine.coordinator.testingFocusPoint.x, 0.37, accuracy: 0.0001)
        XCTAssertEqual(engine.session.captureMode, .adaptive)
        XCTAssertEqual(engine.session.labFocusMode, .adaptive)
        engine.sessionQueue.sync {
            engine.coordinator.cancel(reason: "cancelled", retainWritten: false)
        }
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
    }

    func testAdaptiveTargetCannotBecomeStaleAfterSuccess() {
        let engine = ProductCameraAdaptiveBracketEngine()
        XCTAssertTrue(engine.beginAdaptiveWithSubjectTarget(point: CGPoint(x: 0.4, y: 0.45)))
        engine.fireFocus(actual: 0.33)
        engine.settleNow(lens: 0.33)
        engine.settleNow(lens: 0.33)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.27)
        engine.settleNow(lens: 0.27)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.39)
        engine.settleNow(lens: 0.39)
        engine.finishPhoto()
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
        XCTAssertTrue(engine.beginAdaptive())
        XCTAssertNil(engine.coordinator.testingTapPoint)
        engine.sessionQueue.sync {
            engine.coordinator.cancel(reason: "cancelled", retainWritten: false)
        }
    }

    @MainActor
    func testValidationNeverReturnsStillMakesAdaptiveZipExportable() {
        let engine = hungFusionEngine()
        let block = DispatchSemaphore(value: 0)
        defer { block.signal() }
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = { block.wait() }
        let finished = expectation(description: "diagnostics-finished")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [finished], timeout: 4)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), engine.coordinator.sequenceID)
        XCTAssertNotNil(ProductCameraFusionStore.loadAnalysis(sequenceID: engine.coordinator.sequenceID))
        XCTAssertEqual(ProductCameraFusionStore.loadAnalysis(sequenceID: engine.coordinator.sequenceID)?.classification, .fusionFailed)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: engine.coordinator.sequenceID))
        XCTAssertGreaterThan(ProductCameraFusionEngine.testingLastTotalMs, 0)
        assertSaveIsAdaptiveZip(sequenceID: engine.coordinator.sequenceID)
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.subjectMaskRaster)
        block.signal()
        spin(0.15)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    func testOverallWatchdogFiresAndLateCompletionIsIgnored() {
        let engine = hungFusionEngine()
        engine.coordinator.timeoutPolicy = ProductCameraFusionTimeoutPolicy(
            version: 1,
            overallSeconds: 0.04,
            validationSeconds: 1,
            packagingSeconds: 0.25,
            proxySeconds: 1
        )
        ProductCameraFusionEngine.testingTimeoutPolicy = engine.coordinator.timeoutPolicy
        let block = DispatchSemaphore(value: 0)
        defer { block.signal() }
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = { block.wait() }
        let finished = expectation(description: "watchdog-finished")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [finished], timeout: 4)
        XCTAssertTrue(
            ["overallTimeout", "validationTimeout"].contains(ProductCameraFusionEngine.testingLastTerminalReason ?? ""),
            "timeout reason was \(ProductCameraFusionEngine.testingLastTerminalReason ?? "nil")"
        )
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), engine.coordinator.sequenceID)
        block.signal()
        spin(0.15)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    @MainActor
    func testProxySharpnessEncodeAndWriteFailuresRemainExportable() throws {
        try assertFailureExportable(flag: { ProductCameraFusionEngine.testingFailProxy = true }, reasonContains: "validationProxyFailed")
        try assertFailureExportable(flag: { ProductCameraFusionEngine.testingFailSharpness = true }, reasonContains: "sharpness")
        try assertFailureExportable(flag: { ProductCameraFusionEngine.testingFailEncode = true }, reasonContains: "encodeFailed")
        try assertFailureExportable(flag: { ProductCameraFusionEngine.testingFailWrite = true }, reasonContains: "writeFailed")
    }

    func testCloseDuringHungValidationFinishesExactlyOnce() {
        let engine = hungFusionEngine()
        let block = DispatchSemaphore(value: 0)
        defer { block.signal() }
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = { block.wait() }
        engine.runThreeFrameSequence()
        spin(0.05)
        engine.close()
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        block.signal()
        spin(0.15)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.subjectMaskProxy)
        XCTAssertFalse(flags.subjectMaskRaster)
        XCTAssertEqual(engine.activePhotoDelegatesForTesting, 0)
    }

    func testRepeatedSequenceAfterTimeoutWorks() {
        let engine = hungFusionEngine()
        let block = DispatchSemaphore(value: 0)
        defer { block.signal() }
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = { block.wait() }
        let firstFinished = expectation(description: "first-timeout")
        engine.onDiagnosticsFinished = { _ in firstFinished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [firstFinished], timeout: 4)
        block.signal()
        spin(0.1)
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        engine.coordinator.timeoutPolicy = ProductCameraFusionTimeoutPolicy.current
        let secondFinished = expectation(description: "second-complete")
        engine.onDiagnosticsFinished = { _ in secondFinished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [secondFinished], timeout: 4)
        XCTAssertEqual(engine.diagnosticsFinishCount, 2)
        XCTAssertNotNil(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
    }

    @MainActor
    func testSaveNeverRemainsPermanentlyPreparing() {
        let engine = hungFusionEngine()
        let block = DispatchSemaphore(value: 0)
        defer { block.signal() }
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = { block.wait() }
        let exportable = expectation(description: "exportable")
        engine.onDiagnosticsFinished = { _ in exportable.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [exportable], timeout: 4)
        XCTAssertNotNil(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        XCTAssertFalse(ProductCameraAdaptiveBracketStore.isDiagnosticsPackaging())
        assertSaveIsAdaptiveZip(sequenceID: engine.coordinator.sequenceID)
        block.signal()
    }

    func testValidationTimeoutAfterRenderWritesFallbackPackage() throws {
        let seeded = try seedComplementaryOnDisk()
        try runTimeout(
            sequenceID: seeded.id,
            frames: seeded.frames,
            hold: .validate,
            policy: ProductCameraFusionTimeoutPolicy(
                version: 1,
                overallSeconds: 2,
                validationSeconds: 0.05,
                packagingSeconds: 2,
                proxySeconds: 1
            )
        )
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "validationTimeout",
            requireTransforms: true,
            candidateRendered: true
        )
    }

    func testLabForceValidationTimeoutSwitchWritesTimeoutPackage() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.debugForceValidationTimeout = true
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertFalse(ProductCameraFusionEngine.debugForceValidationTimeout)
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "validationTimeout",
            requireTransforms: true,
            candidateRendered: true
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.validate.rawValue)
        XCTAssertEqual(analysis.validationCompleted, false)
        XCTAssertGreaterThan(ProductCameraFusionEngine.testingLastTotalMs, 0)
    }

    func testForceValidationTimeoutIsNotConsumedIfValidationNeverStarts() throws {
        let seeded = try seedSequence(roles: [
            (.baseline, .baseline, 0.40, ProductCameraBracketFixture.sharpJPEG())
        ])
        ProductCameraFusionEngine.debugForceValidationTimeout = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionUnavailable)
        XCTAssertTrue(ProductCameraFusionEngine.debugForceValidationTimeout)
    }

    func testOverallTimeoutBeforeValidationWritesFallbackPackage() throws {
        let seeded = try seedComplementaryOnDisk()
        try runTimeout(
            sequenceID: seeded.id,
            frames: seeded.frames,
            hold: .begin,
            policy: ProductCameraFusionTimeoutPolicy(
                version: 1,
                overallSeconds: 0.05,
                validationSeconds: 2,
                packagingSeconds: 2,
                proxySeconds: 1
            )
        )
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "overallTimeout",
            requireTransforms: false,
            candidateRendered: false
        )
    }

    func testTimeoutAfterPartialRegistrationPreservesTransforms() throws {
        let seeded = try seedComplementaryOnDisk()
        try runTimeout(
            sequenceID: seeded.id,
            frames: seeded.frames,
            hold: .register,
            policy: ProductCameraFusionTimeoutPolicy(
                version: 1,
                overallSeconds: 0.15,
                validationSeconds: 2,
                packagingSeconds: 2,
                proxySeconds: 1
            )
        )
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "overallTimeout",
            requireTransforms: true,
            candidateRendered: false
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertFalse(analysis.transforms.isEmpty)
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.register.rawValue)
    }

    func testTimeoutBeforeRegistrationWritesSchemaCompatibleAlignment() throws {
        let seeded = try seedComplementaryOnDisk()
        try runTimeout(
            sequenceID: seeded.id,
            frames: seeded.frames,
            hold: .subjectMask,
            policy: ProductCameraFusionTimeoutPolicy(
                version: 1,
                overallSeconds: 0.05,
                validationSeconds: 2,
                packagingSeconds: 2,
                proxySeconds: 1
            )
        )
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "overallTimeout",
            requireTransforms: false,
            candidateRendered: false
        )
        XCTAssertTrue(ProductCameraFusionStore.hasAlignment(seeded.id))
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.timeoutStage, ProductCameraFusionStage.subjectMask.rawValue)
        XCTAssertEqual(analysis.validationCompleted, false)
    }

    func testNoProductContributionFallbackPackageIsExportable() throws {
        let seeded = try seedIdenticalPlanesOnDisk()
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionNoMeaningfulGain)
        XCTAssertEqual(result.fallbackReason, "noProductContribution")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        try assertFallbackPackageExportable(sequenceID: seeded.id, document: seeded.document)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertTrue(analysis.fallbackIsResultOfRecord)
        XCTAssertEqual(analysis.bestSingleCaptureID, seeded.frames[0].captureID)
        XCTAssertGreaterThan(analysis.durations.totalMs, 0)
        XCTAssertNotNil(analysis.adaptiveFusionAttribution)
        XCTAssertTrue(analysis.adaptiveFusionAttribution?.computedAfterFocusMap ?? false)
        XCTAssertNotNil(analysis.subjectMaskAB)
        XCTAssertTrue(analysis.subjectMaskAB?.resultOfRecordUnchanged ?? false)
    }

    func testValidationRejectionFallbackPackageIsExportable() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingFailSharpness = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertNotEqual(result.classification, .fusionImproved)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        try assertFallbackPackageExportable(sequenceID: seeded.id, document: seeded.document)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertTrue(analysis.fallbackIsResultOfRecord)
        XCTAssertEqual(analysis.validationCompleted, true)
        XCTAssertFalse(analysis.candidateAccepted)
    }

    func testLateCallbackAfterTimeoutCannotMutateFallbackPackage() throws {
        let seeded = try seedComplementaryOnDisk()
        var snapshot: Data?
        ProductCameraFusionEngine.testingTimeoutPolicy = ProductCameraFusionTimeoutPolicy(
            version: 1,
            overallSeconds: 0.05,
            validationSeconds: 2,
            packagingSeconds: 2,
            proxySeconds: 1
        )
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = {
            Thread.sleep(forTimeInterval: 0.2)
            snapshot = try? Data(
                contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                    .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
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
        let after = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
        )
        XCTAssertEqual(snapshot, after)
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "overallTimeout")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertEqual(
            try Data(
                contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                    .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
            ),
            after
        )
        try assertTimeoutFallback(
            sequenceID: seeded.id,
            expectedReason: "overallTimeout",
            requireTransforms: false,
            candidateRendered: false
        )
    }

    func testDuplicateTerminalCallbacksDoNotRewritePackage() throws {
        let seeded = try seedComplementaryOnDisk()
        try runTimeout(
            sequenceID: seeded.id,
            frames: seeded.frames,
            hold: .begin,
            policy: ProductCameraFusionTimeoutPolicy(
                version: 1,
                overallSeconds: 0.05,
                validationSeconds: 2,
                packagingSeconds: 2,
                proxySeconds: 1
            )
        )
        let analysis = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
        )
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "validationTimeout")
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "overallTimeout")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertEqual(
            try Data(
                contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                    .appendingPathComponent(ProductCameraFusionStore.analysisFileName)
            ),
            analysis
        )
    }

    func testFallbackArtifactWriteFailureDoesNotBecomeExportable() {
        ProductCameraFusionEngine.testingFailFallbackPackage = true
        let engine = hungFusionEngine()
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = {
            Thread.sleep(forTimeInterval: 0.25)
        }
        let finished = expectation(description: "diagnostics-failed-package")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [finished], timeout: 4)
        XCTAssertNil(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        XCTAssertFalse(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: engine.coordinator.sequenceID))
        XCTAssertFalse(ProductCameraFusionEngine.testingLastPackageReady)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        assertNoFusionBuffers()
        engine.close()
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        XCTAssertEqual(engine.activePhotoDelegatesForTesting, 0)
    }

    func testAdaptiveExportableIsNotPublishedBeforeFallbackArtifacts() {
        let engine = hungFusionEngine()
        let publishedEarly = Flag()
        ProductCameraFusionEngine.testingHoldStage = .begin
        ProductCameraFusionEngine.testingHold = {
            if ProductCameraAdaptiveBracketStore.exportableSequenceID() != nil {
                publishedEarly.value = true
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
        let finished = expectation(description: "diagnostics-after-package")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        wait(for: [finished], timeout: 4)
        XCTAssertFalse(publishedEarly.value)
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: engine.coordinator.sequenceID))
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), engine.coordinator.sequenceID)
        XCTAssertGreaterThan(ProductCameraFusionEngine.testingLastTotalMs, 0)
    }

    func testProductionCameraRemainsSystemPicker() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
    }

    private func hungFusionEngine() -> ProductCameraAdaptiveBracketEngine {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsFusion = true
        engine.coordinator.runsDiagnosticsInline = false
        engine.coordinator.timeoutPolicy = ProductCameraFusionTimeoutPolicy(
            version: 1,
            overallSeconds: 0.06,
            validationSeconds: 0.05,
            packagingSeconds: 0.12,
            proxySeconds: 0.04
        )
        ProductCameraFusionEngine.testingTimeoutPolicy = engine.coordinator.timeoutPolicy
        return engine
    }

    @MainActor
    private func assertFailureExportable(flag: () -> Void, reasonContains: String) throws {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        flag()
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsFusion = true
        engine.coordinator.runsDiagnosticsInline = true
        engine.runThreeFrameSequence()
        let id = try XCTUnwrap(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: id))
        XCTAssertNotEqual(analysis.classification, .fusionImproved)
        XCTAssertFalse(analysis.candidateAccepted)
        XCTAssertTrue(
            analysis.fallbackReason?.localizedCaseInsensitiveContains(reasonContains) == true
                || analysis.classification == .fusionFailed
                || analysis.classification == .fusionRejectedArtifacts
                || analysis.classification == .fusionUnavailable
        )
        assertSaveIsAdaptiveZip(sequenceID: id)
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.encodedCandidateBytes)
    }

    @MainActor
    private func assertSaveIsAdaptiveZip(sequenceID: UUID) {
        _ = sequenceID
        let model = ProductCameraFoundationModel()
        model.captureServiceDidMarkAdaptiveExportable(sequenceID: sequenceID)
        XCTAssertTrue(model.canShareTestSet)
        XCTAssertEqual(model.saveControlTitle, "Save Adaptive Test ZIP")
        XCTAssertNotEqual(model.saveControlStatus, "Preparing fusion…")
        XCTAssertNotEqual(model.exportButtonTitle, "Preparing fusion…")
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequenceID))
        XCTAssertNoThrow(try ProductCameraFocusPlaneStore.makeShareZip())
    }

    private func runTimeout(
        sequenceID: UUID,
        frames: [ProductCameraBracketFrameRecord],
        hold: ProductCameraFusionStage,
        policy: ProductCameraFusionTimeoutPolicy
    ) throws {
        ProductCameraFusionEngine.testingTimeoutPolicy = policy
        ProductCameraFusionEngine.testingHoldStage = hold
        ProductCameraFusionEngine.testingHold = {
            let limit = hold == .validate ? policy.validationSeconds : policy.overallSeconds
            Thread.sleep(forTimeInterval: limit + 0.15)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: sequenceID,
            frames: frames,
            bestSingleID: frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            timeoutPolicy: policy,
            shouldContinue: { true }
        )
    }

    private func assertTimeoutFallback(
        sequenceID: UUID,
        expectedReason: String,
        requireTransforms: Bool,
        candidateRendered: Bool
    ) throws {
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertEqual(ProductCameraFusionEngine.testingLastTerminalReason, expectedReason)
        XCTAssertGreaterThan(ProductCameraFusionEngine.testingLastTotalMs, 0)
        XCTAssertTrue(ProductCameraFusionEngine.testingLastPackageReady)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        assertNoFusionBuffers()
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequenceID))
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: sequenceID))
        XCTAssertEqual(analysis.classification, .fusionFailed)
        XCTAssertEqual(analysis.fallbackReason, expectedReason)
        XCTAssertTrue(analysis.fallbackIsResultOfRecord)
        XCTAssertFalse(analysis.candidateAccepted)
        XCTAssertEqual(analysis.candidateRendered, candidateRendered)
        XCTAssertEqual(analysis.terminalExactOnce, true)
        XCTAssertGreaterThan(analysis.durations.totalMs, 0)
        XCTAssertEqual(analysis.durations.totalMs, ProductCameraFusionEngine.testingLastTotalMs)
        XCTAssertNotNil(analysis.bestSingleCaptureID)
        if requireTransforms {
            XCTAssertFalse(analysis.transforms.isEmpty)
        }
        let entries = ProductCameraAdaptiveBracketStore.zipEntries(for: sequenceID)
        let validation = ProductCameraAdaptiveBracketStore.fileValidation(sequenceID: sequenceID, entries: entries)
        XCTAssertTrue(validation.missing.isEmpty, "missing \(validation.missing)")
        try assertShareZipSucceeds(sequenceID: sequenceID)
    }

    private func assertFallbackPackageExportable(
        sequenceID: UUID,
        document: ProductCameraBracketAnalysisDocument
    ) throws {
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequenceID))
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: sequenceID,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        try ProductCameraAdaptiveBracketStore.writeAnalysis(document)
        ProductCameraAdaptiveBracketStore.finishPackaging(sequenceID, completed: true)
        let entries = ProductCameraAdaptiveBracketStore.zipEntries(for: sequenceID)
        let validation = ProductCameraAdaptiveBracketStore.fileValidation(sequenceID: sequenceID, entries: entries)
        XCTAssertTrue(validation.missing.isEmpty, "missing \(validation.missing)")
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), sequenceID)
        XCTAssertNoThrow(try ProductCameraFocusPlaneStore.makeShareZip())
        assertNoFusionBuffers()
    }

    private func assertShareZipSucceeds(sequenceID: UUID) throws {
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: sequenceID,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        ProductCameraAdaptiveBracketStore.finishPackaging(sequenceID, completed: true)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), sequenceID)
        XCTAssertNoThrow(try ProductCameraFocusPlaneStore.makeShareZip())
    }

    private func assertNoFusionBuffers() {
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.sourceRaster)
        XCTAssertFalse(flags.subjectMaskRaster)
        XCTAssertFalse(flags.encodedCandidateBytes)
        let retained = ProductCameraFusionEngine.retainedRasters()
        XCTAssertEqual(retained.sources, 0)
        XCTAssertEqual(retained.tiles, 0)
        XCTAssertFalse(retained.contactSheet)
    }

    private func seedComplementaryOnDisk() throws -> Seeded {
        try seedSequence(roles: [
            (
                .baseline,
                .baseline,
                0.40,
                ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60))
            ),
            (
                .nearerFocusPlane,
                .usefulComplement,
                0.34,
                ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60))
            )
        ])
    }

    private func seedIdenticalPlanesOnDisk() throws -> Seeded {
        let jpeg = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        return try seedSequence(roles: [
            (.baseline, .baseline, 0.40, jpeg),
            (.nearerFocusPlane, .usefulComplement, 0.34, jpeg)
        ])
    }

    private func seedSequence(
        roles: [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data)]
    ) throws -> Seeded {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data) in roles {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            var record = frame(role, lens: lens, class: classification)
            record.encodedByteSize = data.count
            frames.append(record)
        }
        let document = ProductCameraBracketAnalysisDocument(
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
        try ProductCameraAdaptiveBracketStore.writeAnalysis(document)
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        return Seeded(id: id, frames: frames, document: document)
    }

    private func frame(
        _ role: ProductCameraBracketRole,
        lens: Float,
        class classification: ProductCameraBracketClassification,
        id: UUID = UUID()
    ) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: id,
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
            encodedPixelWidth: 96,
            encodedPixelHeight: 72,
            encodedByteSize: 100,
            sha256: "test",
            fileName: role.fileName,
            metrics: nil,
            motion: nil,
            classification: classification,
            classificationReasons: []
        )
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }
}

private struct Seeded {
    var id: UUID
    var frames: [ProductCameraBracketFrameRecord]
    var document: ProductCameraBracketAnalysisDocument
}

private final class Flag: @unchecked Sendable {
    var value = false
}

private extension ProductCameraAdaptiveBracketEngine {
    var activePhotoDelegatesForTesting: Int { activePhotoDelegates }
}
#endif
