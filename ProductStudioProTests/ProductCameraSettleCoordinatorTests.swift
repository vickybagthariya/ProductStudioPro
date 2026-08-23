#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraSettleCoordinatorTests: XCTestCase {

    func testNonAdjustingFirstSampleDoesNotComplete() {
        let (coordinator, time, outcomes) = makeCoordinator()
        coordinator.begin(trigger: "shutter", sample: { self.settled() }) { outcomes.value.append($0) }
        XCTAssertTrue(outcomes.value.isEmpty)
        coordinator.ingestForTesting(settled())
        XCTAssertTrue(outcomes.value.isEmpty)
        _ = time
    }

    func test149msDoesNotCompleteAnd150msDoes() {
        let (coordinator, time, outcomes) = makeCoordinator()
        coordinator.begin(trigger: "shutter", sample: { self.settled() }) { outcomes.value.append($0) }
        time.now = 0.149
        coordinator.ingestForTesting(settled())
        XCTAssertTrue(outcomes.value.isEmpty)
        time.now = 0.150
        coordinator.ingestForTesting(settled())
        XCTAssertEqual(outcomes.value.count, 1)
        XCTAssertEqual(outcomes.value[0].result, .settled)
        XCTAssertGreaterThanOrEqual(outcomes.value[0].stableMs, 150)
        XCTAssertGreaterThanOrEqual(outcomes.value[0].elapsedMs, 150)
    }

    func testAdjustmentAt100msResetsStableInterval() {
        let (coordinator, time, outcomes) = makeCoordinator()
        coordinator.begin(trigger: "shutter", sample: { self.settled() }) { outcomes.value.append($0) }
        time.now = 0.100
        coordinator.ingestForTesting(adjustingFocus())
        XCTAssertTrue(outcomes.value.isEmpty)
        time.now = 0.250
        coordinator.ingestForTesting(settled())
        XCTAssertTrue(outcomes.value.isEmpty)
        time.now = 0.400
        coordinator.ingestForTesting(settled())
        XCTAssertEqual(outcomes.value.count, 1)
        XCTAssertEqual(outcomes.value[0].result, .settled)
        XCTAssertGreaterThanOrEqual(outcomes.value[0].stableMs, 150)
    }

    func testSettledStableMsIsNeverBelow150() {
        let (coordinator, time, outcomes) = makeCoordinator()
        coordinator.begin(trigger: "tap", sample: { self.settled() }) { outcomes.value.append($0) }
        time.now = 0.150
        coordinator.ingestForTesting(settled())
        XCTAssertEqual(outcomes.value.first?.result, .settled)
        XCTAssertGreaterThanOrEqual(outcomes.value[0].stableMs, 150)
    }

    func testAlreadySettledStillWaits150msBeforeCapture() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = settled()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.149, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.001, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.lastCaptureSettle, .settled)
        XCTAssertGreaterThanOrEqual(engine.lastSettleOutcome?.stableMs ?? 0, 150)
    }

    func testAdjustingFocusThenStableFor150msCompletesAsSettled() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.050, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.149, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.002, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.lastCaptureSettle, .settled)
    }

    func testExposureStillAdjustingPreventsEarlyCompletion() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingExposure()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(0.200, snapshot: adjustingExposure())
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.001, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.150, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.lastCaptureSettle, .settled)
    }

    func testWhiteBalanceAdjustingDoesNotBlockStillCapture() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingWhiteBalance()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: adjustingWhiteBalance())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.lastCaptureSettle, .settled)
        XCTAssertEqual(engine.lastSettleOutcome?.wbReady, false)
        XCTAssertEqual(engine.lastSettleOutcome?.focusExposureReady, true)
    }

    func testTimeoutCompletesOnceAndPermitsCapture() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(1.200, snapshot: adjustingFocus())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.lastCaptureSettle, .timeout)
        engine.advanceAndIngest(0.100, snapshot: adjustingFocus())
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testCloseCancelsPendingSettle() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.close()
        engine.advanceAndIngest(0.200, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        XCTAssertTrue(engine.session.isClosed)
        XCTAssertFalse(engine.session.isSettling)
    }

    func testBackgroundDuringSettleDoesNotCaptureAfterSuspension() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.background()
        engine.advanceAndIngest(0.200, snapshot: settled())
        XCTAssertEqual(engine.captureCount, 0)
        XCTAssertFalse(engine.didCaptureAfterBackground)
        XCTAssertFalse(engine.session.isSettling)
    }

    func testSecondShutterWhileSettlingIsRejected() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        XCTAssertEqual(engine.shutter(), .beginSettle)
        XCTAssertEqual(engine.shutter(), .rejected("settling"))
        XCTAssertEqual(engine.lastRejectedReason, "settling")
        XCTAssertEqual(engine.captureCount, 0)
    }

    func testBackgroundDuringFocusOperation() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        XCTAssertTrue(engine.session.isSettling)
        engine.background()
        engine.advanceAndIngest(0.200, snapshot: settled())
        XCTAssertFalse(engine.session.isSettling)
        XCTAssertEqual(engine.captureCount, 0)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testBackgroundDuringCapturePreservesDelegateThenStops() {
        let engine = ProductCameraFocusEngine()
        engine.beginFakeCapture()
        XCTAssertEqual(engine.lifecycle.state, .capturing)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.background()
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.finishFakeCapture()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testForegroundRecoveryReturnsToRunningOnce() {
        let engine = ProductCameraFocusEngine()
        engine.background()
        XCTAssertNotEqual(engine.lifecycle.state, .running)
        engine.foreground()
        XCTAssertEqual(engine.lifecycle.state, .running)
        engine.foreground()
        XCTAssertEqual(engine.lifecycle.state, .running)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testLockWaitsForWhiteBalanceUpToTimeout() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingWhiteBalance()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        XCTAssertFalse(engine.session.isAEWBLocked)
        engine.advanceAndIngest(0.150, snapshot: adjustingWhiteBalance())
        XCTAssertFalse(engine.session.isAEWBLocked)
        engine.advanceAndIngest(1.050, snapshot: adjustingWhiteBalance())
        XCTAssertTrue(engine.session.isAEWBLocked)
        XCTAssertEqual(engine.lastLockEndResult, "wbTimeoutLockedCurrentGains")
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    private final class OutcomeBox {
        var value: [ProductCameraSettleOutcome] = []
    }

    private func makeCoordinator() -> (ProductCameraSettleCoordinator, ProductCameraTimeSource, OutcomeBox) {
        let time = ProductCameraTimeSource()
        let coordinator = ProductCameraSettleCoordinator(queue: nil, now: { time.now })
        return (coordinator, time, OutcomeBox())
    }

    private func settled() -> ProductCameraSettleSnapshot {
        ProductCameraSettleSnapshot(
            isAdjustingFocus: false,
            isAdjustingExposure: false,
            isAdjustingWhiteBalance: false,
            lensPosition: 0.42,
            iso: 64,
            exposureDurationSeconds: 0.01,
            exposureTargetOffset: 0,
            exposureBias: 0,
            focusMode: "continuousAutoFocus"
        )
    }

    private func adjustingFocus() -> ProductCameraSettleSnapshot {
        var snapshot = settled()
        snapshot.isAdjustingFocus = true
        return snapshot
    }

    private func adjustingExposure() -> ProductCameraSettleSnapshot {
        var snapshot = settled()
        snapshot.isAdjustingExposure = true
        return snapshot
    }

    private func adjustingWhiteBalance() -> ProductCameraSettleSnapshot {
        var snapshot = settled()
        snapshot.isAdjustingWhiteBalance = true
        return snapshot
    }
}
#endif
