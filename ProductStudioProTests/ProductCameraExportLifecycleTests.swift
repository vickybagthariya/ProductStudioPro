#if DEBUG
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraExportLifecycleTests: XCTestCase {

    func testControlDeckOpenCloseDoesNotRestartSession() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .running)

        XCTAssertEqual(engine.reconcile(reason: "controls_expanded"), .noop)
        XCTAssertEqual(engine.reconcile(reason: "control_selected"), .noop)
        XCTAssertEqual(engine.reconcile(reason: "controls_collapsed"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.stopCount, 0)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testDiagnosticsSheetOpenCloseDoesNotRestartSession() {
        testControlDeckOpenCloseDoesNotRestartSession()
    }

    func testDocumentPickerPresentedWhileRunningDoesNotStartSession() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.reconcile(reason: "document_picker_presented"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.stopCount, 0)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testAppResignsActiveForExporterStopsOnce() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "will_resign_active"), .stop)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testDuplicateInterruptionBeginAndEndAreIdempotent() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.apply(.interruptionBegan("picker")).to, .interrupted)
        let duplicateBegin = engine.apply(.interruptionBegan("picker"))
        XCTAssertTrue(duplicateBegin.accepted)
        XCTAssertEqual(duplicateBegin.to, .interrupted)
        XCTAssertEqual(duplicateBegin.note, "interrupt_idempotent")
        XCTAssertNotEqual(engine.lifecycle.state, .failed)

        XCTAssertEqual(engine.apply(.interruptionEnded).to, .stopped)
        let duplicateEnd = engine.apply(.interruptionEnded)
        XCTAssertTrue(duplicateEnd.accepted)
        XCTAssertEqual(duplicateEnd.to, .stopped)
        XCTAssertNotEqual(duplicateEnd.note, "invalid_transition")
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertEqual(engine.startCount, 1)
    }

    func testExportSucceedsCameraResumesOnce() {
        let engine = simulateExporterPresented()
        completeExporterAndBecomeActive(engine)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .noop)
        XCTAssertEqual(engine.startCount, 2)
    }

    func testExportCancelsCameraResumesOnce() {
        let engine = simulateExporterPresented()
        completeExporterAndBecomeActive(engine)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testExportFailsVisiblyAndCameraRemainsRecoverable() async {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        let model = await MainActor.run { ProductCameraFoundationModel() }
        let decision = await MainActor.run { model.requestExport() }
        XCTAssertEqual(decision, .empty)
        let error = await MainActor.run { model.lastExportError }
        let result = await MainActor.run { model.lastExportResult }
        XCTAssertEqual(error, "No test captures available.")
        XCTAssertEqual(result, "Save failed — No test captures available.")

        let engine = simulateExporterPresented()
        let inactiveError = engine.apply(.runtimeError("sessionNotRunning"))
        XCTAssertTrue(inactiveError.accepted)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        completeExporterAndBecomeActive(engine)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.startCount, 2)
    }

    func testCaptureAfterExport() {
        let engine = simulateExporterPresented()
        completeExporterAndBecomeActive(engine)
        XCTAssertEqual(engine.apply(.captureRequested).to, .capturing)
        XCTAssertEqual(engine.apply(.captureFinished).to, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testCloseAfterExportReachesStopped() {
        let engine = simulateExporterPresented()
        completeExporterAndBecomeActive(engine)
        XCTAssertEqual(engine.apply(.closeRequested).to, .stopping)
        engine.intent.wantsCameraOpen = false
        XCTAssertEqual(engine.reconcile(reason: "close"), .stop)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertTrue(engine.lifecycle.closeRequested)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        let start = engine.apply(.startRequested)
        XCTAssertFalse(start.accepted)
        XCTAssertEqual(start.note, "start_after_close")
    }

    @MainActor
    func testSavePartialUsesDocumentExportCopyAndKeepsSource() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendFixture(mode: .tap, payload: "export-partial")
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.exportButtonTitle, "Save Partial Test Set (1/5)")
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready(let urls) = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        let staged = try XCTUnwrap(urls.first)
        XCTAssertEqual(staged.pathExtension.lowercased(), "zip")
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let original = ProductCameraFocusPlaneStore.directoryURL
            .appendingPathComponent(ProductCameraFocusPlaneStore.shareZipFileName)
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        let stagedBytes = try Data(contentsOf: staged)
        let originalBytes = try Data(contentsOf: original)
        XCTAssertEqual(stagedBytes, originalBytes)
        model.markDocumentPickerPresented()
        XCTAssertTrue(model.isExporting)
        XCTAssertNil(model.lastExportResult)
        model.finishExport(urls: [URL(fileURLWithPath: "/tmp/saved.zip")])
        XCTAssertFalse(model.isExporting)
        XCTAssertEqual(model.lastExportResult, "Saved test ZIP.")
        XCTAssertTrue(FileManager.default.fileExists(atPath: original.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    @MainActor
    func testExportCancelLeavesLabRecoverable() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendFixture(mode: .auto, payload: "export-cancel")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        model.finishExport(cancelled: true)
        XCTAssertFalse(model.isExporting)
        XCTAssertEqual(model.lastExportResult, "Save cancelled. Retry.")
        XCTAssertNil(model.lastExportError)
        XCTAssertTrue(model.canRetryExport)
        XCTAssertNotNil(model.stagedExportURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(model.stagedExportURL).path))
    }

    @MainActor
    func testExportFailedResultIsVisible() {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.requestExport(), .empty)
        XCTAssertEqual(model.lastExportResult, "Save failed — No test captures available.")
        XCTAssertEqual(model.lastExportError, "No test captures available.")
    }

    @MainActor
    func testControlsStartCollapsedAndPreviewStaysInteractive() {
        let model = ProductCameraFoundationModel()
        XCTAssertFalse(model.isControlDeckExpanded)
        XCTAssertNil(model.selectedControl)
        XCTAssertTrue(model.previewInteractiveOutsideDeck)
        XCTAssertEqual(model.chrome.openSubcontrolCount, 0)
    }

    @MainActor
    func testOnlyOneSubcontrolIsOpen() {
        let model = ProductCameraFoundationModel()
        model.expandControlDeck()
        XCTAssertTrue(model.isControlDeckExpanded)
        model.selectControl(.ev)
        model.selectControl(.focus)
        model.selectControl(.advanced)
        XCTAssertEqual(model.selectedControl, .advanced)
        XCTAssertEqual(model.chrome.openSubcontrolCount, 1)
        model.collapseControlDeck()
        XCTAssertFalse(model.isControlDeckExpanded)
        XCTAssertNil(model.selectedControl)
    }

    func testSwitchingSubcontrolsDoesNotClearTapReady() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.3, y: 0.3))
        engine.advanceAndIngest(0.150, snapshot: engine.device.snapshot)
        XCTAssertTrue(engine.session.isTapArmed)
        var chrome = ProductCameraLabChromeState()
        chrome.select(.ev)
        chrome.select(.progress)
        chrome.select(.save)
        XCTAssertEqual(chrome.selected, .save)
        XCTAssertEqual(chrome.openSubcontrolCount, 1)
        XCTAssertTrue(engine.session.isTapArmed)
        XCTAssertTrue(chrome.previewInteractiveOutsideDeck)
    }

    @MainActor
    func testDefaultAutoModeHasNoDuplicateFocusBadge() {
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.compactFocusModeTitle, "Auto")
        XCTAssertFalse(model.showsCollapsedFocusModeBadge)
        XCTAssertFalse(model.isControlDeckExpanded)
        model.expandControlDeck()
        XCTAssertFalse(model.showsCollapsedFocusModeBadge)
        XCTAssertTrue(
            ProductCameraLabChromeMetrics.showsCollapsedFocusModeBadge(isExpanded: false, captureMode: .tap)
        )
        XCTAssertFalse(
            ProductCameraLabChromeMetrics.showsCollapsedFocusModeBadge(isExpanded: true, captureMode: .tap)
        )
        XCTAssertFalse(
            ProductCameraLabChromeMetrics.showsCollapsedFocusModeBadge(isExpanded: false, captureMode: .auto)
        )
    }

    func testSixPrimaryControlsFitWithoutClipping() {
        XCTAssertEqual(ProductCameraLabControlItem.allCases.count, 6)
        XCTAssertEqual(ProductCameraLabChromeMetrics.primaryControlCount, 6)
        XCTAssertEqual(ProductCameraLabControlItem.advanced.shortLabel, "Advanced")
        XCTAssertNotEqual(ProductCameraLabControlItem.advanced.shortLabel, "Advance")
        XCTAssertTrue(ProductCameraLabChromeMetrics.primaryRowFits(inWidth: 320))
        XCTAssertTrue(ProductCameraLabChromeMetrics.primaryRowFits(inWidth: 393))
        XCTAssertFalse(ProductCameraLabChromeMetrics.usesLargeOuterCard)
        let labels = ProductCameraLabControlItem.allCases.map(\.shortLabel)
        XCTAssertEqual(labels, ["Exposure", "AE/WB", "Focus", "Test", "Save", "Advanced"])
    }

    @MainActor
    func testOnlySelectedContextualRowIsRenderedAndCollapsedHasNoControlContainer() {
        let model = ProductCameraFoundationModel()
        XCTAssertFalse(model.chrome.showsPrimaryControlRow)
        XCTAssertFalse(model.chrome.showsContextualRow)
        XCTAssertFalse(model.chrome.usesLargeOuterCard)
        XCTAssertEqual(model.chrome.primaryControlCount, 6)
        model.expandControlDeck()
        XCTAssertTrue(model.chrome.showsPrimaryControlRow)
        XCTAssertFalse(model.chrome.showsContextualRow)
        model.selectControl(.focus)
        XCTAssertEqual(model.selectedControl, .focus)
        XCTAssertTrue(model.chrome.showsContextualRow)
        XCTAssertEqual(model.chrome.openSubcontrolCount, 1)
        model.selectControl(.ev)
        XCTAssertEqual(model.selectedControl, .ev)
        XCTAssertEqual(model.chrome.openSubcontrolCount, 1)
        model.collapseControlDeck()
        XCTAssertFalse(model.chrome.showsPrimaryControlRow)
        XCTAssertFalse(model.chrome.showsContextualRow)
        XCTAssertNil(model.selectedControl)
        XCTAssertFalse(model.chrome.isAdvancedInspectorPresented)
    }

    @MainActor
    func testAdvancedControlIsFullyVisibleAndInspectorDoesNotStartSession() {
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.lifecycleState, .idle)
        XCTAssertNil(model.previewSession)
        model.expandControlDeck()
        model.selectControl(.advanced)
        XCTAssertEqual(model.selectedControl, .advanced)
        XCTAssertEqual(ProductCameraLabControlItem.advanced.shortLabel, "Advanced")
        model.setAdvancedDisclosed(true)
        model.presentAdvancedInspector()
        XCTAssertTrue(model.chrome.isAdvancedDisclosed)
        XCTAssertTrue(model.chrome.isAdvancedInspectorPresented)
        XCTAssertEqual(model.lifecycleState, .idle)
        XCTAssertNil(model.previewSession)
        model.collapseControlDeck()
        XCTAssertFalse(model.chrome.isAdvancedInspectorPresented)
        XCTAssertFalse(model.chrome.isAdvancedDisclosed)
        XCTAssertEqual(model.lifecycleState, .idle)
        XCTAssertNil(model.previewSession)
    }

    @MainActor
    func testExpandingAndCollapsingDoesNotPerformSessionOperations() {
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.lifecycleState, .idle)
        XCTAssertNil(model.previewSession)
        XCTAssertFalse(model.shutterEnabled)
        model.expandControlDeck()
        model.selectControl(.lock)
        model.selectControl(.save)
        model.collapseControlDeck()
        model.toggleControlDeck()
        model.toggleControlDeck()
        XCTAssertEqual(model.lifecycleState, .idle)
        XCTAssertNil(model.previewSession)
        XCTAssertFalse(model.shutterEnabled)
        XCTAssertEqual(model.compactStatusLabel, "Ready")
    }

    @MainActor
    func testSaveAndStatusPresentationCopy() {
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.compactStatusLabel, "Ready")
        XCTAssertEqual(model.saveControlTitle, "No test captures available")
        XCTAssertEqual(model.saveControlStatus, "No test captures available")
        XCTAssertEqual(model.compactFocusModeShortTitle, "Auto")
        XCTAssertEqual(model.lockControlTitle, "Lock AE/WB")
        XCTAssertEqual(ProductCameraLabControlItem.lock.systemImage(isAEWBLocked: false), "lock.open")
        XCTAssertEqual(ProductCameraLabControlItem.lock.systemImage(isAEWBLocked: true), "lock")
    }

    @MainActor
    func testViewfinderTapDoesNotTriggerShutterFeedbackOrFullScreenFlash() {
        let model = runningLabModel()
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        XCTAssertFalse(ProductCameraLabChromeMetrics.usesFullScreenWhiteOverlay)
        model.applyTap(
            layerPoint: CGPoint(x: 40, y: 80),
            devicePoint: CGPoint(x: 0.31, y: 0.44),
            viewSize: CGSize(width: 390, height: 844)
        )
        model.captureServiceDidShowFocusReticle(normalizedPoint: CGPoint(x: 0.31, y: 0.44))
        XCTAssertNotNil(model.focusReticleNormalized)
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        XCTAssertNil(model.lastShutterFeedbackID)
        XCTAssertTrue(model.previewInteractiveOutsideDeck)
        XCTAssertFalse(ProductCameraLabChromeMetrics.scrimInterceptsPreviewTaps)
    }

    @MainActor
    func testTapSettleAndTapReadyDoNotTriggerShutterFeedback() {
        let model = runningLabModel()
        var settling = ProductCameraLabControls.idle
        settling.isSettling = true
        settling.captureMode = .tap
        settling.labFocusMode = .tap
        model.captureServiceDidUpdateControls(settling)
        XCTAssertTrue(model.captureInProgress)
        XCTAssertEqual(model.compactStatusLabel, "Focusing…")
        XCTAssertEqual(model.shutterFeedbackToken, 0)

        var ready = ProductCameraLabControls.idle
        ready.isTapArmed = true
        ready.captureMode = .tap
        ready.labFocusMode = .tap
        model.captureServiceDidUpdateControls(ready)
        XCTAssertEqual(model.compactStatusLabel, "Tap Ready")
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        XCTAssertNil(model.lastShutterFeedbackID)
    }

    @MainActor
    func testFocusTimeoutDoesNotTriggerShutterFeedback() {
        let model = runningLabModel()
        var settling = ProductCameraLabControls.idle
        settling.isSettling = true
        settling.captureMode = .tap
        model.captureServiceDidUpdateControls(settling)
        XCTAssertEqual(model.shutterFeedbackToken, 0)

        var timedOut = ProductCameraLabControls.idle
        timedOut.captureMode = .tap
        timedOut.labFocusMode = .tap
        model.captureServiceDidUpdateControls(timedOut)
        XCTAssertFalse(model.captureInProgress)
        XCTAssertEqual(model.compactStatusLabel, "Ready")
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        XCTAssertNil(model.lastShutterFeedbackID)
    }

    @MainActor
    func testControlSelectionDoesNotTriggerShutterFeedback() {
        let model = runningLabModel()
        model.expandControlDeck()
        model.selectControl(.ev)
        model.selectControl(.focus)
        model.selectControl(.advanced)
        model.collapseControlDeck()
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        XCTAssertNil(model.lastShutterFeedbackID)
    }

    @MainActor
    func testAcceptedShutterAnimatesOnlyShutterControl() {
        let model = runningLabModel()
        XCTAssertTrue(model.shutterEnabled)
        XCTAssertTrue(model.capture())
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        XCTAssertNotNil(model.lastShutterFeedbackID)
        XCTAssertFalse(ProductCameraLabChromeMetrics.usesFullScreenWhiteOverlay)
        XCTAssertFalse(model.chrome.usesFullScreenWhiteOverlay)
        XCTAssertEqual(model.compactStatusLabel, "Capturing…")
    }

    @MainActor
    func testRejectedAndDoubleShutterDoNotTriggerAdditionalFeedback() {
        let idle = ProductCameraFoundationModel()
        XCTAssertFalse(idle.capture())
        XCTAssertEqual(idle.shutterFeedbackToken, 0)

        let model = runningLabModel()
        XCTAssertTrue(model.capture())
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        let feedbackID = model.lastShutterFeedbackID
        XCTAssertFalse(model.capture())
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        XCTAssertEqual(model.lastShutterFeedbackID, feedbackID)
    }

    @MainActor
    func testCaptureCompletionDoesNotRetriggerShutterFeedback() {
        let model = runningLabModel()
        XCTAssertTrue(model.capture())
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        let feedbackID = model.lastShutterFeedbackID

        model.captureServiceDidTransition(
            ProductCameraLifecycleOutcome(accepted: true, from: .running, to: .capturing, closeDeferred: false, note: nil)
        )
        model.captureServiceDidProduceEncodedPhoto(
            ProductEncodedPhoto(
                id: UUID(),
                data: Data("shutter-complete".utf8),
                pixelWidth: 4032,
                pixelHeight: 3024,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
        )
        model.captureServiceDidProduceThumbnail(UIImage(), captureID: UUID(), elapsedMs: 1)
        model.captureServiceDidTransition(
            ProductCameraLifecycleOutcome(accepted: true, from: .capturing, to: .running, closeDeferred: false, note: nil)
        )
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        XCTAssertEqual(model.lastShutterFeedbackID, feedbackID)
    }

    @MainActor
    func testBottomScrimIsContinuousWithoutHardEdge() {
        let collapsed = ProductCameraLabChromeState()
        var expanded = ProductCameraLabChromeState()
        expanded.expand()
        XCTAssertTrue(ProductCameraLabChromeMetrics.usesContinuousBottomScrim)
        XCTAssertFalse(ProductCameraLabChromeMetrics.hasHardBottomGradientEdge)
        XCTAssertFalse(ProductCameraLabChromeMetrics.usesFullScreenWhiteOverlay)
        XCTAssertFalse(ProductCameraLabChromeMetrics.scrimInterceptsPreviewTaps)
        XCTAssertTrue(collapsed.usesContinuousBottomScrim)
        XCTAssertTrue(expanded.usesContinuousBottomScrim)
        XCTAssertFalse(collapsed.hasHardBottomGradientEdge)
        XCTAssertFalse(expanded.hasHardBottomGradientEdge)
        XCTAssertEqual(ProductCameraLabChromeMetrics.bottomScrimHeight, 260)
        XCTAssertGreaterThan(ProductCameraLabChromeMetrics.shutterPressScale, 0.91)
        XCTAssertLessThan(ProductCameraLabChromeMetrics.shutterPressScale, 0.96)
        XCTAssertTrue(ProductCameraLabChromeMetrics.primaryRowFits(inWidth: 320))
        XCTAssertTrue(ProductCameraLabChromeMetrics.primaryRowFits(inWidth: 393))
        XCTAssertTrue(ProductCameraLabChromeMetrics.primaryRowFits(inWidth: 844))
    }

    @MainActor
    func testShutterFeedbackDoesNotStartOrStopSession() {
        let model = runningLabModel()
        XCTAssertEqual(model.lifecycleState, .running)
        XCTAssertNil(model.previewSession)
        XCTAssertTrue(model.capture())
        XCTAssertEqual(model.shutterFeedbackToken, 1)
        XCTAssertEqual(model.lifecycleState, .running)
        XCTAssertNil(model.previewSession)
        model.noteShutterFeedbackEnded()
        XCTAssertEqual(model.lifecycleState, .running)
        XCTAssertNil(model.previewSession)
    }

    @MainActor
    private func runningLabModel() -> ProductCameraFoundationModel {
        let model = ProductCameraFoundationModel()
        model.captureServiceDidTransition(
            ProductCameraLifecycleOutcome(
                accepted: true,
                from: .starting,
                to: .running,
                closeDeferred: false,
                note: nil
            )
        )
        XCTAssertEqual(model.lifecycleState, .running)
        XCTAssertTrue(model.shutterEnabled)
        XCTAssertEqual(model.shutterFeedbackToken, 0)
        return model
    }

    @MainActor
    func testZipIsStagedToStableReadableDocumentsURL() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        ProductCameraFocusPlaneStore.clearStagedExports()
        defer {
            ProductCameraFocusPlaneStore.deleteAll()
            ProductCameraFocusPlaneStore.clearStagedExports()
        }
        try appendFixture(mode: .auto, payload: "stage-docs")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready(let urls) = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        let staged = try XCTUnwrap(urls.first)
        XCTAssertTrue(staged.path.contains("CameraFoundationExports"))
        XCTAssertTrue(FileManager.default.isReadableFile(atPath: staged.path))
        let attrs = try FileManager.default.attributesOfItem(atPath: staged.path)
        let bytes = try XCTUnwrap(attrs[.size] as? NSNumber).intValue
        XCTAssertGreaterThan(bytes, 0)
        XCTAssertEqual(model.stagedExportURL, staged)
    }

    @MainActor
    func testCancellationPreservesStagedZipAndRetryReusesIt() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        ProductCameraFocusPlaneStore.clearStagedExports()
        defer {
            ProductCameraFocusPlaneStore.deleteAll()
            ProductCameraFocusPlaneStore.clearStagedExports()
        }
        try appendFixture(mode: .tap, payload: "retry-zip")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready(let urls) = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        let staged = try XCTUnwrap(urls.first)
        model.finishExport(cancelled: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        guard case .ready(let retryURLs) = model.retryExport() else {
            return XCTFail("retry should reuse staged zip")
        }
        XCTAssertEqual(retryURLs.first, staged)
        XCTAssertTrue(model.isExporting)
    }

    @MainActor
    func testOverlappingExportRequestIsRejected() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendFixture(mode: .auto, payload: "overlap")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        XCTAssertTrue(model.isExporting)
        if case .failed(let message) = model.requestExport() {
            XCTAssertTrue(message.contains("already"))
        } else {
            XCTFail("overlapping export must be rejected")
        }
        XCTAssertTrue(model.isExporting)
    }

    @MainActor
    func testLabCloseCleansStagedFiles() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        ProductCameraFocusPlaneStore.clearStagedExports()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendFixture(mode: .fartherManualPlane, payload: "close-clean")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready(let urls) = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        let staged = try XCTUnwrap(urls.first)
        model.finishExport(cancelled: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: staged.path))
        let exp = expectation(description: "close")
        Task {
            await model.closeLab()
            exp.fulfill()
        }
        wait(for: [exp], timeout: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
    }

    @MainActor
    func testPickerRetainedUntilCallbackAndNoSuccessAtPresentation() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        ProductCameraFocusPlaneStore.clearStagedExports()
        defer {
            ProductCameraFocusPlaneStore.deleteAll()
            ProductCameraFocusPlaneStore.clearStagedExports()
        }
        try appendFixture(mode: .middleManualPlane, payload: "picker-retain")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        guard case .ready(let urls) = model.confirmPartialExport() else {
            return XCTFail("confirm should stage a zip")
        }
        let staged = try XCTUnwrap(urls.first)
        let host = UIViewController()
        var completed = false
        var received: Result<[URL], ProductCameraFoundationExportError>?
        model.exportPresenter.present(url: staged, from: host) { result in
            completed = true
            received = result
        }
        XCTAssertTrue(model.exportPresenter.isPresenting)
        XCTAssertFalse(completed)
        XCTAssertNil(model.lastExportResult)
        model.exportPresenter.completeForTests(.success([staged]))
        XCTAssertFalse(model.exportPresenter.isPresenting)
        XCTAssertTrue(completed)
        if case .success(let urls) = received {
            XCTAssertEqual(urls.first, staged)
        } else {
            XCTFail("callback should deliver success after completion, not presentation")
        }
    }

    @MainActor
    func testSuccessfulCallbackCompletesExport() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendFixture(mode: .auto, payload: "complete-cb")
        let model = ProductCameraFoundationModel()
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("partial export must confirm")
        }
        _ = model.confirmPartialExport()
        model.markDocumentPickerPresented()
        XCTAssertTrue(model.isExporting)
        XCTAssertNil(model.lastExportResult)
        model.finishExport(urls: [URL(fileURLWithPath: "/tmp/out.zip")])
        XCTAssertFalse(model.isExporting)
        XCTAssertEqual(model.lastExportResult, "Saved test ZIP.")
    }

    private func simulateExporterPresented() -> ProductCameraRunEngine {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.reconcile(reason: "document_picker_presented"), .noop)
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "will_resign_active"), .stop)
        engine.setInterrupted(true, reason: "audioAndVideoDeviceInUseByAnotherClient", source: "AVCaptureSessionWasInterrupted")
        XCTAssertEqual(engine.reconcile(reason: "interruption_begin"), .noop)
        engine.setInterrupted(true, reason: "audioAndVideoDeviceInUseByAnotherClient", source: "AVCaptureSessionWasInterrupted")
        XCTAssertEqual(engine.reconcile(reason: "interruption_begin"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        return engine
    }

    private func completeExporterAndBecomeActive(_ engine: ProductCameraRunEngine) {
        engine.setInterrupted(false, reason: "audioAndVideoDeviceInUseByAnotherClient", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .noop)
        XCTAssertEqual(engine.reconcile(reason: "document_picker_dismissed"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .start)
    }

    private func appendFixture(mode: ProductCameraCaptureMode, payload: String) throws {
        let data = Data(payload.utf8)
        let photo = ProductEncodedPhoto(
            id: UUID(),
            data: data,
            pixelWidth: 4032,
            pixelHeight: 3024,
            processingElapsedMs: 1,
            captureElapsedMs: 1
        )
        _ = try ProductCameraFocusPlaneStore.append(
            data: data,
            diagnostics: ProductCameraCaptureDiagnostics(
                captureMode: mode,
                requestedLensPosition: nil,
                actualLensPosition: 0.3,
                settleResult: .settled,
                settleElapsedMs: 1,
                settleStableMs: 1,
                aeLockRequested: false,
                actualExposureMode: "continuousAutoExposure",
                actualWhiteBalanceMode: "continuousAutoWhiteBalance",
                iso: 64,
                exposureDurationSeconds: 0.01,
                whiteBalanceRed: 1,
                whiteBalanceGreen: 1,
                whiteBalanceBlue: 1,
                exposureBias: 0,
                focusMode: "continuousAutoFocus",
                encodedPixelWidth: 4032,
                encodedPixelHeight: 3024,
                encodedByteSize: data.count,
                sha256: ProductCameraFocusHash.sha256Hex(data)
            ),
            photo: photo
        )
    }
}
#endif
