#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraAdaptiveBracketPerfTests: XCTestCase {
    override func tearDown() {
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testTimingTotalsExcludeOverlappingAndNestedStages() {
        var acc = ProductCameraBracketPerfAccumulator()
        acc.beginSequence(at: 0)
        acc.noteFrame(index: 0, role: "baseline")
        acc.begin("focusMove", bucket: .focus, at: 0, frameIndex: 0)
        acc.begin("tileAnalysis", bucket: .analysis, at: 0.050, frameIndex: 0)
        XCTAssertEqual(acc.end("tileAnalysis", at: 0.180), 130)
        XCTAssertEqual(acc.end("focusMove", at: 0.200), 200)
        acc.begin("capturePhoto", bucket: .capture, at: 0.200, frameIndex: 0)
        acc.begin("jpegWrite", bucket: .diagnostics, at: 0.210, frameIndex: 0, nested: true)
        XCTAssertEqual(acc.end("jpegWrite", at: 0.250), 40)
        acc.recordCompleted(
            "photoProcessing",
            bucket: .capture,
            durationMs: 12,
            at: 0.260,
            frameIndex: 0,
            nested: true
        )
        XCTAssertEqual(acc.end("capturePhoto", at: 0.300), 100)
        acc.begin("restoration", bucket: .restore, at: 0.300)
        XCTAssertEqual(acc.end("restoration", at: 0.350), 50)
        acc.recordCompleted("contactSheet", bucket: .diagnostics, durationMs: 80, at: 0.430)
        let summary = acc.summary(userVisibleMs: 350, totalMs: 430)
        XCTAssertEqual(summary.focusMs, 200)
        XCTAssertEqual(summary.analysisMs, 0)
        XCTAssertEqual(summary.captureMs, 100)
        XCTAssertEqual(summary.restoreMs, 50)
        XCTAssertEqual(summary.diagnosticsMs, 80)
        XCTAssertEqual(summary.userVisibleMs, 350)
        XCTAssertEqual(summary.totalMs, 430)
        XCTAssertEqual(summary.exclusiveCriticalPathMs, 430)
        XCTAssertEqual(summary.frames.first?.analysisMs, 130)
        XCTAssertEqual(summary.frames.first?.focusMs, 200)
        XCTAssertEqual(summary.frames.first?.captureMs, 100)
        XCTAssertLessThanOrEqual(summary.exclusiveCriticalPathMs, summary.totalMs)
    }

    func testUserVisibleCompletionHappensBeforeOptionalDiagnosticPackaging() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        let started = XCTestExpectation(description: "diagnostics-started")
        let release = DispatchSemaphore(value: 0)
        engine.coordinator.testingHoldDiagnostics = {
            started.fulfill()
            release.wait()
        }
        let finished = XCTestExpectation(description: "diagnostics-finished")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.lastUIResult?.statusText, "Best frame selected")
        XCTAssertEqual(engine.diagnosticsFinishCount, 0)
        XCTAssertEqual(engine.coordinator.pendingDiagnostics, 1)
        XCTAssertFalse(analysisExists(engine.coordinator.sequenceID))
        wait(for: [started], timeout: 1)
        release.signal()
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(engine.diagnosticsFinishCount, 1)
        let document = try decodeAnalysis(engine.coordinator.sequenceID)
        XCTAssertEqual(document.schemaVersion, 3)
        XCTAssertGreaterThanOrEqual(document.totalDurationMs, document.userVisibleDurationMs)
        XCTAssertEqual(
            document.diagnosticCompletionDurationMs,
            document.totalDurationMs - document.userVisibleDurationMs
        )
        XCTAssertTrue(contactSheetExists(engine.coordinator.sequenceID))
        XCTAssertEqual(engine.coordinator.pendingDiagnostics, 0)
    }

    @MainActor
    func testExportWaitsForDiagnosticCompletion() {
        let id = UUID()
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(true, sequenceID: id)
        let model = ProductCameraFoundationModel()
        XCTAssertFalse(model.canShareTestSet)
        XCTAssertEqual(model.saveControlStatus, "Preparing fusion…")
        XCTAssertEqual(model.requestExport(), .preparingDiagnostics)
        XCTAssertEqual(model.statusText, "Preparing fusion…")
        model.captureServiceDidFinishAdaptiveDiagnostics(sequenceID: id)
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(false, sequenceID: id)
        XCTAssertFalse(model.canShareTestSet)
        XCTAssertEqual(model.saveControlStatus, "No test captures available")
    }

    func testCloseDuringBackgroundDiagnosticsDropsFilesAndSkipsCallback() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        let started = XCTestExpectation(description: "diagnostics-started")
        let release = DispatchSemaphore(value: 0)
        engine.coordinator.testingHoldDiagnostics = {
            started.fulfill()
            release.wait()
        }
        engine.runThreeFrameSequence()
        wait(for: [started], timeout: 1)
        let sequenceID = engine.coordinator.sequenceID
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(sequenceID).path))
        engine.close()
        release.signal()
        spin(0.2)
        XCTAssertEqual(engine.diagnosticsFinishCount, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(sequenceID).path))
        XCTAssertFalse(ProductCameraAdaptiveBracketStore.isDiagnosticsPackaging())
        XCTAssertEqual(engine.coordinator.pendingDiagnostics, 0)
    }

    func testStaleDiagnosticCallbackAfterNewerSequenceIsIgnored() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        let started = XCTestExpectation(description: "first-diagnostics-started")
        let finished = XCTestExpectation(description: "first-diagnostics-finished")
        let release = DispatchSemaphore(value: 0)
        engine.coordinator.testingHoldDiagnostics = {
            started.fulfill()
            release.wait()
        }
        engine.runThreeFrameSequence()
        wait(for: [started], timeout: 1)
        let firstID = engine.coordinator.sequenceID
        XCTAssertEqual(engine.finishCount, 1)
        engine.onDiagnosticsFinished = { id in
            XCTAssertEqual(id, firstID)
            finished.fulfill()
        }
        XCTAssertTrue(engine.beginAdaptive())
        XCTAssertNotEqual(engine.coordinator.sequenceID, firstID)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(firstID).path))
        XCTAssertTrue(ProductCameraAdaptiveBracketStore.shouldContinuePackaging(firstID))
        release.signal()
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), firstID)
        engine.close()
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), firstID)
    }

    func testProxyAnalysisNeverRunsConcurrently() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsAnalysisInline = false
        let started = XCTestExpectation(description: "analysis-started")
        let release = DispatchSemaphore(value: 0)
        var holdFirst = true
        engine.coordinator.testingHoldAnalysis = {
            if holdFirst {
                holdFirst = false
                started.fulfill()
                release.wait()
            }
        }
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.finishPhoto()
        wait(for: [started], timeout: 1)
        XCTAssertEqual(engine.coordinator.analysisInFlightCount, 1)
        XCTAssertEqual(engine.coordinator.peakConcurrentAnalysis, 1)
        engine.fireFocus(actual: 0.36)
        engine.settleNow(lens: 0.36)
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        XCTAssertEqual(engine.coordinator.frames.count, 0)
        XCTAssertEqual(engine.coordinator.peakConcurrentAnalysis, 1)
        release.signal()
        waitUntil(engine, timeout: 1) { engine.coordinator.frames.count == 1 }
        XCTAssertEqual(engine.coordinator.analysisInFlightCount, 0)
        XCTAssertEqual(engine.coordinator.peakConcurrentAnalysis, 1)
        if engine.activePhotoDelegates == 0 {
            engine.fireFocus(actual: 0.36)
            engine.settleNow(lens: 0.36)
        }
        engine.finishPhoto()
        waitUntil(engine, timeout: 1) { engine.coordinator.frames.count == 2 }
        engine.fireFocus(actual: 0.48)
        engine.settleNow(lens: 0.48)
        engine.finishPhoto()
        waitUntil(engine, timeout: 1) { engine.coordinator.didComplete }
        XCTAssertEqual(engine.coordinator.peakConcurrentAnalysis, 1)
        XCTAssertEqual(engine.finishCount, 1)
    }

    func testDiagnosticsQueueDoesNotMutateSessionOrDevice() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        let finished = XCTestExpectation(description: "diagnostics-finished")
        engine.onDiagnosticsFinished = { _ in finished.fulfill() }
        engine.runThreeFrameSequence()
        let categoriesBefore = engine.device.mutationQueueCategories
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(engine.device.mutationQueueCategories, categoriesBefore)
        XCTAssertTrue(engine.device.mutationQueueCategories.allSatisfy { $0 == "sessionQueue" })
        XCTAssertTrue(engine.session.allMutationsOnSessionQueue)
    }

    func testRestorationOccursExactlyOnceAndCancelCannotScheduleAnotherFrame() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        XCTAssertEqual(engine.restoreContinuousCount, 1)
        engine.coordinator.cancel(reason: "repeat")
        engine.coordinator.resumeDeferredRestoreIfNeeded()
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        XCTAssertEqual(engine.coordinator.completionCount, 1)
        XCTAssertFalse(engine.didCaptureAfterCancel)
        engine.sessionQueue.sync {
            engine.coordinator.handleMemoryWarning()
        }
        XCTAssertEqual(engine.coordinator.completionCount, 1)
        XCTAssertFalse(engine.didCaptureAfterCancel)
    }

    func testTransientCoordinatorReferencesAreReleased() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        XCTAssertFalse(engine.coordinator.testingHasRegistrationProxy)
        XCTAssertFalse(engine.coordinator.testingHasContactSheetRaster)
        XCTAssertEqual(engine.coordinator.pendingDiagnostics, 0)
        XCTAssertEqual(engine.coordinator.analysisInFlightCount, 0)
        XCTAssertNil(engine.coordinator.lastPerfSummary?.stages.first(where: { $0.name == "contactSheet" && $0.onCriticalPath && $0.durationMs < 0 }))
        XCTAssertEqual(engine.activePhotoDelegates, 0)
    }

    func testProductionPickerUnchanged() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
        XCTAssertTrue(SystemCameraViewController.self is UINavigationControllerDelegate.Type)
    }

    func testJSONDurationFieldsDistinguishUserVisibleAndDiagnostics() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        let document = try decodeAnalysis(engine.coordinator.sequenceID)
        XCTAssertEqual(document.schemaVersion, 3)
        XCTAssertGreaterThan(document.userVisibleDurationMs, 0)
        XCTAssertGreaterThanOrEqual(document.totalDurationMs, document.userVisibleDurationMs)
        XCTAssertEqual(
            document.diagnosticCompletionDurationMs,
            max(0, document.totalDurationMs - document.userVisibleDurationMs)
        )
        XCTAssertEqual(engine.lastUIResult?.statusText, "Best frame selected")
        XCTAssertEqual(engine.diagnosticsFinishCount, 1)
    }

    private func analysisExists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: ProductCameraAdaptiveBracketStore.sequenceURL(id)
                .appendingPathComponent(ProductCameraAdaptiveBracketStore.analysisFileName).path
        )
    }

    private func contactSheetExists(_ id: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: ProductCameraAdaptiveBracketStore.sequenceURL(id)
                .appendingPathComponent(ProductCameraAdaptiveBracketStore.contactSheetFileName).path
        )
    }

    private func decodeAnalysis(_ id: UUID) throws -> ProductCameraBracketAnalysisDocument {
        let url = ProductCameraAdaptiveBracketStore.sequenceURL(id)
            .appendingPathComponent(ProductCameraAdaptiveBracketStore.analysisFileName)
        return try JSONDecoder().decode(ProductCameraBracketAnalysisDocument.self, from: try Data(contentsOf: url))
    }

    private func spin(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    private func waitUntil(
        _ engine: ProductCameraAdaptiveBracketEngine,
        timeout: TimeInterval,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            engine.sessionQueue.sync {}
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        }
        XCTFail("condition not met", file: file, line: line)
    }
}
#endif
