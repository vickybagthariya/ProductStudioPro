#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraLifecycleTests: XCTestCase {

    func testAuthorizedOpenPathReachesRunning() {
        var life = ProductCameraLifecycle()
        XCTAssertEqual(life.apply(.authorizationGranted).to, .configuring)
        XCTAssertTrue(life.apply(.configureBegin).accepted)
        XCTAssertEqual(life.apply(.configureSucceeded).to, .ready)
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        XCTAssertEqual(life.apply(.startSucceeded).to, .running)
        XCTAssertTrue(life.canCapture)
    }

    func testPermissionDeniedFailsWithoutConfigure() {
        var life = ProductCameraLifecycle()
        XCTAssertEqual(life.apply(.requestAuthorization).to, .requestingAuthorization)
        let outcome = life.apply(.authorizationDenied("denied"))
        XCTAssertEqual(outcome.to, .failed)
        XCTAssertEqual(life.failureReason, "denied")
        XCTAssertFalse(life.apply(.captureRequested).accepted)
    }

    func testInvalidTransitionRejected() {
        var life = ProductCameraLifecycle()
        let outcome = life.apply(.captureRequested)
        XCTAssertFalse(outcome.accepted)
        XCTAssertEqual(outcome.from, .idle)
        XCTAssertEqual(outcome.to, .idle)
        XCTAssertEqual(outcome.note, "invalid_transition")
    }

    func testDuplicateStartIsIdempotent() {
        var life = running()
        let outcome = life.apply(.startRequested)
        XCTAssertTrue(outcome.accepted)
        XCTAssertEqual(outcome.to, .running)
        XCTAssertEqual(outcome.note, "start_idempotent")
    }

    func testDuplicateStopIsIdempotent() {
        var life = running()
        XCTAssertEqual(life.apply(.stopRequested).to, .stopping)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
        let again = life.apply(.stopRequested)
        XCTAssertTrue(again.accepted)
        XCTAssertEqual(again.to, .stopped)
        let close = life.apply(.closeRequested)
        XCTAssertTrue(close.accepted)
        XCTAssertEqual(close.to, .stopped)
    }

    func testDuplicateCloseFromIdle() {
        var life = ProductCameraLifecycle()
        XCTAssertEqual(life.apply(.closeRequested).to, .stopped)
        XCTAssertEqual(life.apply(.closeRequested).to, .stopped)
    }

    func testCaptureWhileNotRunningRejected() {
        var life = ProductCameraLifecycle()
        XCTAssertFalse(life.apply(.captureRequested).accepted)
        life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        XCTAssertFalse(life.apply(.captureRequested).accepted)
    }

    func testDoubleShutterRejected() {
        var life = running()
        XCTAssertEqual(life.apply(.captureRequested).to, .capturing)
        let second = life.apply(.captureRequested)
        XCTAssertFalse(second.accepted)
        XCTAssertEqual(second.note, "double_shutter")
        XCTAssertTrue(life.captureInFlight)
    }

    func testCloseDuringCaptureIsDeferredThenStops() {
        var life = running()
        XCTAssertEqual(life.apply(.captureRequested).to, .capturing)
        let close = life.apply(.closeRequested)
        XCTAssertTrue(close.accepted)
        XCTAssertTrue(close.closeDeferred)
        XCTAssertEqual(close.to, .capturing)
        XCTAssertTrue(life.closeRequested)
        let finished = life.apply(.captureFinished)
        XCTAssertEqual(finished.to, .stopping)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
    }

    func testRestartOnlyAfterStopped() {
        var life = running()
        XCTAssertFalse(life.apply(.resetForReopen).accepted)
        _ = life.apply(.stopRequested)
        _ = life.apply(.stopSucceeded)
        XCTAssertEqual(life.apply(.resetForReopen).to, .idle)
    }

    func testInterruptionClearsToStoppedNotStarting() {
        var life = running()
        XCTAssertEqual(life.apply(.interruptionBegan("videoInUse")).to, .interrupted)
        let ended = life.apply(.interruptionEnded)
        XCTAssertTrue(ended.accepted)
        XCTAssertEqual(ended.to, .stopped)
        XCTAssertEqual(ended.note, "interrupt_cleared")
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        XCTAssertEqual(life.apply(.startSucceeded).to, .running)
    }

    func testTransientStartFailureDoesNotFail() {
        var life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        let deferred = life.apply(.startDeferred)
        XCTAssertTrue(deferred.accepted)
        XCTAssertEqual(deferred.to, .stopped)
        XCTAssertEqual(deferred.note, "start_deferred")
        XCTAssertNotEqual(life.state, .failed)
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        XCTAssertEqual(life.apply(.startSucceeded).to, .running)
    }

    func testStartWhileStartingIsIdempotentNeverFailed() {
        var life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        let again = life.apply(.startRequested)
        XCTAssertTrue(again.accepted)
        XCTAssertEqual(again.to, .starting)
        XCTAssertEqual(again.note, "start_idempotent")
        XCTAssertNotEqual(life.state, .failed)
    }

    func testStopDoesNotSetCloseRequested() {
        var life = running()
        let stop = life.apply(.stopRequested)
        XCTAssertTrue(stop.accepted)
        XCTAssertEqual(stop.to, .stopping)
        XCTAssertFalse(life.closeRequested)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
        XCTAssertFalse(life.closeRequested)
    }

    func testStartAfterCloseIsRejected() {
        var life = running()
        _ = life.apply(.closeRequested)
        _ = life.apply(.stopSucceeded)
        let start = life.apply(.startRequested)
        XCTAssertFalse(start.accepted)
        XCTAssertEqual(start.note, "start_after_close")
        XCTAssertEqual(life.state, .stopped)
    }

    func testDuplicateInterruptionBeginWhileInterruptedIsIdempotent() {
        var life = running()
        XCTAssertEqual(life.apply(.interruptionBegan("videoInUse")).to, .interrupted)
        let again = life.apply(.interruptionBegan("videoInUse"))
        XCTAssertTrue(again.accepted)
        XCTAssertEqual(again.to, .interrupted)
        XCTAssertEqual(again.note, "interrupt_idempotent")
        XCTAssertNotEqual(life.state, .failed)
    }

    func testDuplicateInterruptionEndWhileClearedIsIdempotent() {
        var life = running()
        XCTAssertEqual(life.apply(.interruptionBegan("videoInUse")).to, .interrupted)
        XCTAssertEqual(life.apply(.interruptionEnded).to, .stopped)
        let again = life.apply(.interruptionEnded)
        XCTAssertTrue(again.accepted)
        XCTAssertEqual(again.to, .stopped)
        XCTAssertEqual(again.note, "interrupt_cleared_while_stopped")
        XCTAssertNotEqual(life.state, .failed)

        life = running()
        let whileRunning = life.apply(.interruptionEnded)
        XCTAssertTrue(whileRunning.accepted)
        XCTAssertEqual(whileRunning.to, .running)
        XCTAssertEqual(whileRunning.note, "interrupt_end_idempotent")
        XCTAssertNotEqual(life.state, .failed)
    }

    func testRuntimeErrorWhileInactiveDoesNotFail() {
        var life = running()
        XCTAssertEqual(life.apply(.stopRequested).to, .stopping)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
        let outcome = life.apply(.runtimeError("sessionNotRunning"))
        XCTAssertTrue(outcome.accepted)
        XCTAssertEqual(outcome.note, "runtime_error_while_inactive")
        XCTAssertEqual(life.state, .stopped)
        XCTAssertNotEqual(life.state, .failed)

        life = running()
        XCTAssertEqual(life.apply(.interruptionBegan("picker")).to, .interrupted)
        let interrupted = life.apply(.runtimeError("sessionNotRunning"))
        XCTAssertTrue(interrupted.accepted)
        XCTAssertEqual(life.state, .interrupted)
        XCTAssertNotEqual(life.state, .failed)
    }

    func testGenuineRuntimeErrorWhileRunningStillFails() {
        var life = running()
        let outcome = life.apply(.runtimeError("deviceDisconnected"))
        XCTAssertTrue(outcome.accepted)
        XCTAssertEqual(life.state, .failed)
        XCTAssertEqual(life.failureReason, "deviceDisconnected")
    }

    private func running() -> ProductCameraLifecycle {
        var life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        _ = life.apply(.startRequested)
        _ = life.apply(.startSucceeded)
        return life
    }
}
#endif
