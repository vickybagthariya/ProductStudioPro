#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraRunReconcilerTests: XCTestCase {

    func testBackgroundThenAVInterruptionBeginStopsOnce() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .running)

        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "background"), .stop)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)

        engine.setInterrupted(true, reason: "background", source: "AVCaptureSessionWasInterrupted")
        XCTAssertEqual(engine.reconcile(reason: "interruption_begin"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testInterruptionEndWhileBackgroundedDoesNotStart() {
        let engine = backgroundedAfterInterrupt()
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testForegroundAfterInterruptionEndedStartsOnce() {
        let engine = backgroundedAfterInterrupt()
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        _ = engine.reconcile(reason: "interruption_end")
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .start)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .noop)
        XCTAssertEqual(engine.startCount, 2)
    }

    func testForegroundWhileInterruptionRemainsDoesNotStart() {
        let engine = backgroundedAfterInterrupt()
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testInterruptionEndsAfterForegroundStartsOnce() {
        let engine = backgroundedAfterInterrupt()
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .noop)
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .start)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testDuplicateForegroundDoesNotStartTwice() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "background")
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .start)
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .noop)
        XCTAssertEqual(engine.startCount, 2)
    }

    func testDuplicateInterruptionEndedDoesNotStartTwice() {
        let engine = backgroundedAfterInterrupt()
        engine.setAppActive(true)
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .start)
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .noop)
        XCTAssertEqual(engine.startCount, 2)
    }

    func testStartWhileAlreadyStartingIsNoOpNeverFailed() {
        let engine = ProductCameraRunEngine()
        engine.intent.wantsCameraOpen = true
        engine.intent.isConfigured = true
        _ = engine.apply(.authorizationGranted)
        _ = engine.apply(.configureSucceeded)
        XCTAssertEqual(engine.performStart(), .invoked)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.performStart(), .skipped)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)

        let starting = ProductCameraRunEngine()
        starting.intent.wantsCameraOpen = true
        starting.intent.isConfigured = true
        _ = starting.apply(.authorizationGranted)
        _ = starting.apply(.configureSucceeded)
        _ = starting.apply(.startRequested)
        XCTAssertEqual(starting.lifecycle.state, .starting)
        starting.intent.isStartInFlight = true
        XCTAssertEqual(starting.reconcile(reason: "duplicate_start"), .noop)
        XCTAssertEqual(starting.performStart(), .skipped)
        XCTAssertEqual(starting.startCount, 0)
        XCTAssertEqual(starting.lifecycle.state, .starting)
        XCTAssertNotEqual(starting.lifecycle.state, .failed)
    }

    func testStartWhileRunningIsNoOp() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.reconcile(reason: "foreground"), .noop)
        XCTAssertEqual(engine.performStart(), .skipped)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testBackgroundDuringCaptureStopsAfterDelegateFinishes() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.apply(.captureRequested).to, .capturing)
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "background"), .noop)
        XCTAssertEqual(engine.stopCount, 0)
        XCTAssertTrue(engine.lifecycle.captureInFlight)
        _ = engine.apply(.captureFinished)
        XCTAssertEqual(engine.reconcile(reason: "capture_finished"), .stop)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertFalse(engine.lifecycle.closeRequested)
    }

    func testCloseWhileBackgrounded() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "background")
        XCTAssertEqual(engine.stopCount, 1)
        engine.intent.wantsCameraOpen = false
        _ = engine.apply(.closeRequested)
        XCTAssertEqual(engine.reconcile(reason: "close"), .noop)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertTrue(engine.lifecycle.closeRequested)
    }

    func testCloseWhileInterruptionActive() {
        let engine = backgroundedAfterInterrupt()
        engine.intent.wantsCameraOpen = false
        _ = engine.apply(.closeRequested)
        XCTAssertEqual(engine.reconcile(reason: "close"), .noop)
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertTrue(engine.lifecycle.closeRequested)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testReopenAfterBackgroundCloseStartsOnce() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "background")
        engine.intent.wantsCameraOpen = false
        _ = engine.apply(.closeRequested)
        _ = engine.apply(.resetForReopen)
        engine.intent.wantsCameraOpen = true
        engine.intent.isAppActive = true
        engine.intent.isSessionInterrupted = false
        engine.intent.isConfigured = true
        engine.intent.sessionRunning = false
        _ = engine.apply(.authorizationGranted)
        _ = engine.apply(.configureSucceeded)
        XCTAssertEqual(engine.reconcile(reason: "open"), .start)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testRejectedLifecycleTransitionHasNoStartOrStopSideEffect() {
        let engine = ProductCameraRunEngine()
        XCTAssertEqual(engine.performStart(), .skipped)
        XCTAssertEqual(engine.startCount, 0)
        _ = engine.apply(.requestAuthorization)
        _ = engine.apply(.authorizationDenied("denied"))
        XCTAssertEqual(engine.lifecycle.state, .failed)
        engine.intent.wantsCameraOpen = true
        engine.intent.isConfigured = true
        engine.intent.isAppActive = true
        XCTAssertEqual(engine.reconcile(reason: "open"), .noop)
        XCTAssertEqual(engine.performStart(), .skipped)
        XCTAssertEqual(engine.startCount, 0)
        XCTAssertEqual(engine.stopCount, 0)
        XCTAssertEqual(engine.lifecycle.state, .failed)
    }

    func testBackgroundDuringCaptureThenWillEnterForegroundDoesNotStart() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.apply(.captureRequested).to, .capturing)
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "will_resign_active"), .noop)
        _ = engine.apply(.captureFinished)
        XCTAssertEqual(engine.reconcile(reason: "capture_finished"), .stop)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertEqual(engine.stopCount, 1)

        XCTAssertEqual(engine.reconcile(reason: "will_enter_foreground"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertFalse(engine.intent.isAppActive)

        engine.setInterrupted(true, reason: "background", source: "AVCaptureSessionWasInterrupted")
        XCTAssertEqual(engine.reconcile(reason: "interruption_begin"), .noop)
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .noop)
        XCTAssertEqual(engine.startCount, 1)

        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .start)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertEqual(engine.apply(.captureRequested).to, .capturing)
        _ = engine.apply(.captureFinished)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testWillEnterForegroundAloneNeverStarts() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "will_resign_active")
        XCTAssertEqual(engine.reconcile(reason: "will_enter_foreground"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertFalse(engine.intent.isAppActive)
    }

    func testDidBecomeActiveWhileSessionInterruptedDoesNotStart() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "will_resign_active")
        engine.intent.sessionIsInterrupted = true
        engine.setAppActive(true)
        XCTAssertTrue(engine.intent.effectiveInterrupted)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .noop)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testInterruptionEndsAfterDidBecomeActiveStartsOnce() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "will_resign_active")
        engine.intent.sessionIsInterrupted = true
        engine.setAppActive(true)
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .noop)
        engine.intent.sessionIsInterrupted = false
        engine.setInterrupted(false, reason: "background", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .start)
        XCTAssertEqual(engine.startCount, 2)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testTransientInterruptedStartNeverBecomesFailed() {
        let engine = ProductCameraRunEngine()
        engine.intent.wantsCameraOpen = true
        engine.intent.isAppActive = true
        engine.intent.isConfigured = true
        engine.assumeStartSucceeds = false
        engine.intent.sessionIsInterrupted = true
        _ = engine.apply(.authorizationGranted)
        _ = engine.apply(.configureSucceeded)
        XCTAssertEqual(engine.performStart(), .invoked)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertTrue([.stopped, .interrupted].contains(engine.lifecycle.state))
        engine.assumeStartSucceeds = true
        engine.intent.sessionIsInterrupted = false
        engine.intent.isSessionInterrupted = false
        if engine.lifecycle.state == .interrupted {
            _ = engine.apply(.interruptionEnded)
        }
        XCTAssertEqual(engine.reconcile(reason: "did_become_active"), .start)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.apply(.captureRequested).to, .capturing)
        _ = engine.apply(.captureFinished)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testInterruptionEndWithAVFoundationAlreadyRunningAdoptsRunningWithoutStart() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        XCTAssertEqual(engine.startCount, 1)
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "will_resign_active"), .stop)
        engine.setInterrupted(true, reason: "picker", source: "AVCaptureSessionWasInterrupted")
        _ = engine.reconcile(reason: "interruption_begin")
        engine.setInterrupted(false, reason: "picker", source: "AVCaptureSessionInterruptionEnded")
        XCTAssertEqual(engine.reconcile(reason: "interruption_end"), .noop)
        engine.intent.sessionRunning = true
        engine.setAppActive(true)
        _ = engine.reconcile(reason: "did_become_active")
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.startCount, 1)
        XCTAssertTrue(
            ProductCameraSessionTruth.isConsistent(
                lifecycle: engine.lifecycle.state,
                actualRunning: engine.intent.sessionRunning
            )
        )
        XCTAssertFalse(engine.lifecycle.state == .stopped && engine.intent.sessionRunning)
    }

    func testBackgroundFromSynchronizedRunningPerformsOneStop() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "will_resign_active")
        engine.setInterrupted(true, reason: "picker", source: "AVCaptureSessionWasInterrupted")
        _ = engine.reconcile(reason: "interruption_begin")
        engine.setInterrupted(false, reason: "picker", source: "AVCaptureSessionInterruptionEnded")
        _ = engine.reconcile(reason: "interruption_end")
        engine.intent.sessionRunning = true
        engine.setAppActive(true)
        _ = engine.reconcile(reason: "did_become_active")
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.startCount, 1)
        let stopsBeforeBackground = engine.stopCount
        engine.setAppActive(false)
        XCTAssertEqual(engine.reconcile(reason: "background"), .stop)
        XCTAssertEqual(engine.stopCount, stopsBeforeBackground + 1)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        XCTAssertFalse(engine.intent.sessionRunning)
        XCTAssertTrue(
            ProductCameraSessionTruth.isConsistent(
                lifecycle: engine.lifecycle.state,
                actualRunning: engine.intent.sessionRunning
            )
        )
    }

    func testStoppedLifecycleIsNotLeftRunningAfterReconcile() {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.intent.sessionRunning = true
        _ = engine.apply(.interruptionBegan("picker"))
        XCTAssertEqual(engine.lifecycle.state, .interrupted)
        _ = engine.apply(.interruptionEnded)
        XCTAssertEqual(engine.lifecycle.state, .stopped)
        let begin = engine.apply(.interruptionEnded)
        XCTAssertTrue(begin.accepted)
        engine.setAppActive(true)
        engine.intent.isSessionInterrupted = false
        _ = engine.reconcile(reason: "interruption_end")
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertFalse(engine.lifecycle.state == .stopped && engine.intent.sessionRunning)
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertEqual(engine.startCount, 1)
    }

    private func backgroundedAfterInterrupt() -> ProductCameraRunEngine {
        let engine = ProductCameraRunEngine()
        engine.configureAndStart()
        engine.setAppActive(false)
        _ = engine.reconcile(reason: "background")
        engine.setInterrupted(true, reason: "background", source: "AVCaptureSessionWasInterrupted")
        _ = engine.reconcile(reason: "interruption_begin")
        return engine
    }
}
#endif
