#if DEBUG
import AVFoundation
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraFocusTests: XCTestCase {

    func testTapPointConvertsAndClamps() {
        let inside = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: 0.25, y: 0.75))
        XCTAssertTrue(inside.isFinite)
        XCTAssertEqual(inside.point.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(inside.point.y, 0.75, accuracy: 0.0001)

        let clamped = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: -0.4, y: 1.8))
        XCTAssertTrue(clamped.isFinite)
        XCTAssertEqual(clamped.point.x, 0)
        XCTAssertEqual(clamped.point.y, 1)

        let invalid = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: CGFloat.nan, y: CGFloat.infinity))
        XCTAssertFalse(invalid.isFinite)
    }

    func testUnsupportedFocusPointDoesNotFailSession() {
        let engine = ProductCameraFocusEngine()
        engine.device.capabilities.focusPointOfInterestSupported = false
        engine.session.configure(capabilities: engine.device.capabilities)
        let plan = engine.tap(devicePoint: CGPoint(x: 0.3, y: 0.4))
        XCTAssertTrue(plan.accepted)
        XCTAssertFalse(plan.setFocusPoint)
        XCTAssertNil(engine.device.focusPoint)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testUnsupportedExposurePointDoesNotFailSession() {
        let engine = ProductCameraFocusEngine()
        engine.device.capabilities.exposurePointOfInterestSupported = false
        engine.session.configure(capabilities: engine.device.capabilities)
        let plan = engine.tap(devicePoint: CGPoint(x: 0.2, y: 0.8))
        XCTAssertTrue(plan.accepted)
        XCTAssertFalse(plan.setExposurePoint)
        XCTAssertNil(engine.device.exposurePoint)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testNewFocusRequestInvalidatesStaleCompletion() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingFocus()
        _ = engine.tap(devicePoint: CGPoint(x: 0.2, y: 0.2))
        let firstToken = engine.session.manualTokenForTesting
        _ = firstToken
        _ = engine.tap(devicePoint: CGPoint(x: 0.8, y: 0.8))
        engine.ingestSettle(settled(lens: 0.4))
        XCTAssertEqual(engine.device.focusPoint, CGPoint(x: 0.8, y: 0.8))
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.4))
        XCTAssertEqual(engine.device.focusPoint, CGPoint(x: 0.8, y: 0.8))
        XCTAssertEqual(engine.device.focusMode, "autoFocus")
        XCTAssertTrue(engine.session.isTapArmed)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testCustomSliderSnapsToManualPresetsClassifiesCaptureMode() {
        XCTAssertEqual(ProductCameraFocusMath.manualCaptureMode(position: 0.155, label: "custom"), .nearerManualPlane)
        XCTAssertEqual(ProductCameraFocusMath.manualCaptureMode(position: 0.501, label: "custom"), .middleManualPlane)
        XCTAssertEqual(ProductCameraFocusMath.manualCaptureMode(position: 0.849, label: "custom"), .fartherManualPlane)
        XCTAssertEqual(ProductCameraFocusMath.resolvedManualLabel(position: 0.153, label: "custom"), "nearerManualPlane")
        let engine = ProductCameraFocusEngine()
        if case .apply(_, let label) = engine.requestManual(position: 0.155, label: "custom") {
            XCTAssertEqual(label, "nearerManualPlane")
        } else {
            XCTFail("expected apply")
        }
        engine.fireManual(actual: 0.155)
        XCTAssertEqual(engine.session.captureMode, .nearerManualPlane)
    }

    func testDisplayedManualLabelsMapToLensPositionsAndSavedRoles() {
        XCTAssertEqual(ProductCameraManualFocusPreset.nearerManualPlane.lensPosition, 0.15, accuracy: 0.0001)
        XCTAssertEqual(ProductCameraManualFocusPreset.middleManualPlane.lensPosition, 0.50, accuracy: 0.0001)
        XCTAssertEqual(ProductCameraManualFocusPreset.fartherManualPlane.lensPosition, 0.85, accuracy: 0.0001)
        XCTAssertEqual(ProductCameraManualFocusPreset.nearerManualPlane.segmentedTitle, "Near")
        XCTAssertEqual(ProductCameraManualFocusPreset.middleManualPlane.segmentedTitle, "Mid")
        XCTAssertEqual(ProductCameraManualFocusPreset.fartherManualPlane.segmentedTitle, "Far")
        XCTAssertEqual(ProductCameraCaptureMode.nearerManualPlane.planeItemLabel, "Near")
        XCTAssertEqual(ProductCameraCaptureMode.middleManualPlane.planeItemLabel, "Middle")
        XCTAssertEqual(ProductCameraCaptureMode.fartherManualPlane.planeItemLabel, "Far")
        XCTAssertEqual(ProductCameraCaptureMode.nearerManualPlane.shareChecklistKey, "near")
        XCTAssertEqual(ProductCameraCaptureMode.middleManualPlane.shareChecklistKey, "middle")
        XCTAssertEqual(ProductCameraCaptureMode.fartherManualPlane.shareChecklistKey, "far")

        let mappings: [(title: String, label: String, position: Float, mode: ProductCameraCaptureMode)] = [
            ("Near", "near", 0.15, .nearerManualPlane),
            ("Mid", "mid", 0.50, .middleManualPlane),
            ("Far", "far", 0.85, .fartherManualPlane)
        ]
        for mapping in mappings {
            XCTAssertEqual(
                ProductCameraFocusMath.manualCaptureMode(position: mapping.position, label: mapping.label),
                mapping.mode
            )
            XCTAssertEqual(
                ProductCameraFocusMath.resolvedManualLabel(position: mapping.position, label: mapping.label),
                mapping.mode.rawValue
            )
            let engine = ProductCameraFocusEngine()
            if case .apply(let requested, let resolved) = engine.requestManual(
                position: mapping.position,
                label: mapping.label
            ) {
                XCTAssertEqual(requested, mapping.position, accuracy: 0.0001)
                XCTAssertEqual(resolved, mapping.mode.rawValue)
            } else {
                XCTFail("expected apply for \(mapping.title)")
            }
            engine.fireManual(actual: mapping.position)
            XCTAssertEqual(engine.session.captureMode, mapping.mode)
            XCTAssertEqual(engine.session.lastManualLabel, mapping.mode.rawValue)

            var controls = ProductCameraLabControls.idle
            controls.captureMode = mapping.mode
            let status = controls.focusStatusLine(actualLens: mapping.position)
            XCTAssertTrue(status.contains("Manual \(mapping.title == "Mid" ? "Middle" : mapping.title)"), status)
            XCTAssertTrue(status.contains(ProductCameraFocusMath.formatLens(mapping.position)), status)

            let item = ProductCameraFocusPlaneItem(
                id: UUID(),
                captureMode: mapping.mode,
                actualLensPosition: mapping.position,
                thumbnail: nil
            )
            XCTAssertEqual(item.label, mapping.title == "Mid" ? "Middle" : mapping.title)
        }
    }

    @MainActor
    func testDiagnosticModeSelectionUsesCorrectLensPositions() {
        let model = ProductCameraFoundationModel()
        model.selectDiagnosticMode(.nearerManualPlane)
        XCTAssertEqual(model.manualSliderPosition, 0.15, accuracy: 0.0001)
        model.selectDiagnosticMode(.middleManualPlane)
        XCTAssertEqual(model.manualSliderPosition, 0.50, accuracy: 0.0001)
        model.selectDiagnosticMode(.fartherManualPlane)
        XCTAssertEqual(model.manualSliderPosition, 0.85, accuracy: 0.0001)
    }

    func testReversedLiveFarNearLabelsYieldToPhysicalLensPosition() {
        XCTAssertEqual(
            ProductCameraFocusMath.manualCaptureMode(position: 0.15, label: "far"),
            .nearerManualPlane
        )
        XCTAssertEqual(
            ProductCameraFocusMath.manualCaptureMode(position: 0.85, label: "near"),
            .fartherManualPlane
        )
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.15, label: "far")
        engine.fireManual(actual: 0.15)
        XCTAssertEqual(engine.session.captureMode, .nearerManualPlane)
    }

    func testSelectingTapModeDoesNotRequireViewfinderTap() {
        let engine = ProductCameraFocusEngine()
        XCTAssertTrue(engine.selectTapMode())
        XCTAssertEqual(engine.session.labFocusMode, .tap)
        XCTAssertEqual(engine.session.captureMode, .tap)
        engine.subjectAreaChanged()
        XCTAssertEqual(engine.session.captureMode, .tap)
        XCTAssertEqual(engine.session.labFocusMode, .tap)
    }

    func testAutoModeRestoresContinuousAF() {
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.85, label: "fartherManualPlane")
        engine.fireManual(actual: 0.84)
        XCTAssertEqual(engine.session.labFocusMode, .manual)
        XCTAssertTrue(engine.restoreAuto())
        XCTAssertEqual(engine.session.labFocusMode, .auto)
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus")
    }

    func testManualPositionClampsToUnitRange() {
        XCTAssertEqual(ProductCameraFocusMath.clampLensPosition(-0.2), 0)
        XCTAssertEqual(ProductCameraFocusMath.clampLensPosition(1.4), 1)
        XCTAssertEqual(ProductCameraFocusMath.clampLensPosition(.nan), 0)
        let engine = ProductCameraFocusEngine()
        if case .apply(let position, _) = engine.requestManual(position: 1.7, label: "near") {
            XCTAssertEqual(position, 1)
        } else {
            XCTFail("expected clamped apply")
        }
    }

    func testManualCompletionReportsRequestedAndActual() {
        let engine = ProductCameraFocusEngine()
        if case .apply(let requested, let label) = engine.requestManual(position: 0.85, label: "far") {
            XCTAssertEqual(requested, 0.85, accuracy: 0.0001)
            XCTAssertEqual(label, "fartherManualPlane")
        } else {
            XCTFail("expected apply")
        }
        engine.fireManual(actual: 0.83)
        XCTAssertEqual(engine.session.lastRequestedLensPosition ?? -1, 0.85, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastActualLensPosition ?? -1, 0.83, accuracy: 0.0001)
        XCTAssertEqual(engine.session.lastManualResult, .completed)
        XCTAssertFalse(engine.session.isManualPending)
    }

    func testNewManualRequestSupersedesOldRequest() {
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.15, label: "near")
        _ = engine.requestManual(position: 0.85, label: "far")
        engine.fireOldestManual(actual: 0.16)
        XCTAssertTrue(engine.session.isManualPending)
        XCTAssertEqual(engine.session.lastRequestedLensPosition ?? 0, 0.85, accuracy: 0.0001)
        engine.fireManual(actual: 0.84)
        XCTAssertFalse(engine.session.isManualPending)
        XCTAssertEqual(engine.session.lastActualLensPosition ?? 0, 0.84, accuracy: 0.0001)
    }

    func testManualTimeoutDoesNotEnterFailed() {
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.5, label: "middle")
        engine.expireManual()
        XCTAssertEqual(engine.session.lastManualResult, .timeout)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
        XCTAssertEqual(engine.lifecycle.state, .running)
    }

    func testUnsupportedLockedFocusReturnsUnavailable() {
        let engine = ProductCameraFocusEngine()
        var caps = ProductCameraDeviceCapabilities.typical
        caps.lockingFocusWithCustomLensPositionSupported = false
        engine.session.configure(capabilities: caps)
        XCTAssertEqual(engine.requestManual(position: 0.5, label: "middle"), .unavailable)
        XCTAssertFalse(engine.session.isManualPending)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testLockOccursOnlyAfterSettleOrTimeout() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingExposure()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        XCTAssertFalse(engine.session.isAEWBLocked)
        XCTAssertNil(engine.session.lastLockSnapshot)
        engine.advanceAndIngest(1.2, snapshot: adjustingExposure())
        XCTAssertTrue(engine.session.isAEWBLocked)
        XCTAssertNotNil(engine.session.lastLockSnapshot)
    }

    func testWhiteBalanceGainsAreClamped() throws {
        let raw = AVCaptureDevice.WhiteBalanceGains(redGain: 0.2, greenGain: 9, blueGain: 2)
        let clamped = ProductCameraFocusMath.clampWhiteBalanceGains(raw, maxGain: 4)
        XCTAssertEqual(clamped.redGain, 1)
        XCTAssertEqual(clamped.greenGain, 4)
        XCTAssertEqual(clamped.blueGain, 2)
        let engine = ProductCameraFocusEngine()
        engine.device.lockedGains = raw
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        let snapshot = try XCTUnwrap(engine.session.lastLockSnapshot)
        XCTAssertEqual(snapshot.whiteBalanceGains.redGain, 1)
        XCTAssertEqual(snapshot.whiteBalanceGains.greenGain, 4)
        XCTAssertLessThanOrEqual(snapshot.whiteBalanceGains.blueGain, 4)
    }

    func testUnlockRestoresContinuousModes() {
        let engine = ProductCameraFocusEngine()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        XCTAssertTrue(engine.session.isAEWBLocked)
        engine.requestUnlock()
        XCTAssertFalse(engine.session.isAEWBLocked)
        XCTAssertEqual(engine.device.exposureMode, "continuousAutoExposure")
        XCTAssertEqual(engine.device.whiteBalanceMode, "continuousAutoWhiteBalance")
    }

    func testTapWhileLockedDoesNotChangeExposure() {
        let engine = ProductCameraFocusEngine()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        XCTAssertTrue(engine.session.isAEWBLocked)
        engine.device.exposurePoint = CGPoint(x: 0.5, y: 0.5)
        let plan = engine.tap(devicePoint: CGPoint(x: 0.2, y: 0.8))
        XCTAssertTrue(plan.accepted)
        XCTAssertFalse(plan.setExposurePoint)
        XCTAssertNil(plan.exposureMode)
        XCTAssertEqual(engine.device.exposureMode, "locked")
        XCTAssertEqual(engine.device.whiteBalanceMode, "locked")
        XCTAssertEqual(engine.device.exposurePoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(engine.session.captureMode, .tap)
    }

    func testSubjectAreaChangeWhileLockedDoesNotUnlockAEWB() {
        let engine = ProductCameraFocusEngine()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        let lockedPoint = CGPoint(x: 0.3, y: 0.3)
        engine.device.exposurePoint = lockedPoint
        engine.subjectAreaChanged()
        XCTAssertTrue(engine.session.isAEWBLocked)
        XCTAssertEqual(engine.device.exposureMode, "locked")
        XCTAssertEqual(engine.device.whiteBalanceMode, "locked")
        XCTAssertEqual(engine.device.exposurePoint, lockedPoint)
    }

    func testCloseInvalidatesPendingLock() {
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = adjustingExposure()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.close()
        engine.advanceAndIngest(0.2, snapshot: settled())
        XCTAssertFalse(engine.session.isAEWBLocked)
        XCTAssertTrue(engine.session.isClosed)
        XCTAssertNil(engine.session.lastLockSnapshot)
    }

    func testExposureBiasClampsToSupportedRange() {
        let engine = ProductCameraFocusEngine()
        XCTAssertEqual(engine.setBias(12), 8)
        XCTAssertEqual(engine.setBias(-20), -8)
        XCTAssertEqual(engine.session.exposureBias, -8)
        XCTAssertEqual(
            ProductCameraFocusMath.displayBiasRange(deviceMin: -8, deviceMax: 8),
            -2...2
        )
    }

    func testCloseDuringManualFocusCompletion() {
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.5, label: "middle")
        engine.close()
        engine.fireManual(actual: 0.49)
        XCTAssertTrue(engine.session.isClosed)
        XCTAssertFalse(engine.session.isManualPending)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testServiceFixtureDeinitsWithNoObserversOrDelegates() {
        let engine = ProductCameraFocusEngine()
        engine.beginFakeCapture()
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        XCTAssertTrue(engine.session.subjectAreaObserverInstalled)
        engine.finishFakeCapture()
        engine.close()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        XCTAssertFalse(engine.session.subjectAreaObserverInstalled)
    }

    func testNoDeviceMutationRunsOutsideSessionQueue() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.6))
        _ = engine.setBias(0.5)
        _ = engine.requestManual(position: 0.3, label: "custom")
        engine.fireManual(actual: 0.3)
        XCTAssertTrue(engine.mutationsStayOnSessionQueue)
        XCTAssertFalse(engine.device.mutationQueueCategories.isEmpty)
    }

    func testNearerManualPlaneSurvivesShutter() {
        let engine = ProductCameraFocusEngine()
        _ = engine.requestManual(position: 0.15, label: "near")
        engine.fireManual(actual: 0.15)
        XCTAssertEqual(engine.session.captureMode, .nearerManualPlane)
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.15))
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.session.captureMode, .nearerManualPlane)
    }

    func testLockInvariantFailureBlocksCaptureWithoutFailing() {
        let engine = ProductCameraFocusEngine()
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        engine.device.exposureMode = "continuousAutoExposure"
        _ = engine.shutter()
        engine.advanceAndIngest(0.150, snapshot: settled())
        XCTAssertTrue(engine.lastLockInvariantFailed)
        XCTAssertEqual(engine.captureCount, 0)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testExposureBiasIgnoredWhileLocked() {
        let engine = ProductCameraFocusEngine()
        _ = engine.setBias(0.5)
        XCTAssertEqual(engine.requestLock(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled())
        XCTAssertEqual(engine.setBias(-1.0), engine.session.exposureBias)
        XCTAssertEqual(engine.device.appliedBias, 0.5)
    }

    func testTapFocusHeldUntilCaptureThenRestoresContinuousAF() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        XCTAssertEqual(engine.device.focusMode, "autoFocus")
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        XCTAssertTrue(engine.session.isTapArmed)
        XCTAssertEqual(engine.device.focusMode, "autoFocus")
        XCTAssertEqual(engine.session.tapReadyLensPosition ?? -1, 0.314, accuracy: 0.0001)
        if case .captureNow = engine.shutter() {
            XCTAssertTrue(engine.lastSettleReused)
        } else {
            XCTFail("expected reused tap settle")
        }
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus")
        XCTAssertTrue(engine.didRestoreContinuousAfterCapture)
        XCTAssertFalse(engine.session.isTapArmed)
        XCTAssertNotEqual(engine.lastConsumedTapGeneration, 0)
        XCTAssertNotEqual(engine.lifecycle.state, .failed)
    }

    func testSubjectAreaChangeCannotOverrideArmedTap() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.3, y: 0.4))
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        XCTAssertTrue(engine.session.isTapArmed)
        engine.subjectAreaChanged()
        XCTAssertTrue(engine.session.isTapArmed)
        XCTAssertEqual(engine.session.captureMode, .tap)
        XCTAssertEqual(engine.device.focusMode, "autoFocus")
    }

    func testTapGenerationConsumedExactlyOnce() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        let generation = engine.session.tapGeneration
        _ = engine.shutter()
        XCTAssertEqual(engine.lastConsumedTapGeneration, generation)
        XCTAssertFalse(engine.session.isTapArmed)
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        XCTAssertEqual(engine.captureCount, 2)
    }

    func testLensMovementInvalidatesTapReadiness() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        XCTAssertTrue(engine.session.isTapArmed)
        var moved = settled(lens: 0.314 + 0.05)
        engine.device.snapshot = moved
        XCTAssertEqual(engine.shutter(), .beginSettle)
        XCTAssertFalse(engine.session.isTapArmed)
        XCTAssertEqual(engine.captureCount, 0)
        engine.advanceAndIngest(0.150, snapshot: moved)
        XCTAssertEqual(engine.captureCount, 1)
    }

    func testTapReadinessReusedAtShutterWithoutSecondWait() {
        let engine = ProductCameraFocusEngine()
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.314))
        XCTAssertTrue(engine.session.isTapArmed)
        if case .captureNow = engine.shutter() {
            XCTAssertTrue(engine.lastSettleReused)
        } else {
            XCTFail("expected captureNow")
        }
        XCTAssertEqual(engine.captureCount, 1)
        XCTAssertEqual(engine.session.lastTapLensDelta, 0, accuracy: 0.0001)
    }

    func testAdaptivePreviewTapKeepsAdaptiveSelected() {
        let engine = ProductCameraFocusEngine()
        XCTAssertTrue(engine.selectAdaptiveMode())
        XCTAssertEqual(engine.session.captureMode, .adaptive)
        XCTAssertEqual(engine.session.labFocusMode, .adaptive)
        let plan = engine.tap(devicePoint: CGPoint(x: 0.32, y: 0.44), previewPoint: CGPoint(x: 0.31, y: 0.43))
        XCTAssertTrue(plan.accepted)
        XCTAssertEqual(engine.session.captureMode, .adaptive)
        XCTAssertEqual(engine.session.labFocusMode, .adaptive)
        let target = try! XCTUnwrap(engine.session.peekAdaptiveSubjectTarget())
        XCTAssertEqual(target.devicePoint.x, 0.32, accuracy: 0.0001)
        XCTAssertEqual(target.previewPoint.x, 0.31, accuracy: 0.0001)
        XCTAssertEqual(engine.session.settlePurpose, .adaptiveTarget)
        XCTAssertNotEqual(engine.session.captureMode, .tap)
    }

    func testTapModeRemainsIndependentOfAdaptiveTarget() {
        let engine = ProductCameraFocusEngine()
        XCTAssertTrue(engine.selectAdaptiveMode())
        _ = engine.tap(devicePoint: CGPoint(x: 0.4, y: 0.5))
        XCTAssertEqual(engine.session.captureMode, .adaptive)
        XCTAssertNotNil(engine.session.peekAdaptiveSubjectTarget())
        XCTAssertTrue(engine.selectTapMode())
        XCTAssertEqual(engine.session.captureMode, .tap)
        XCTAssertEqual(engine.session.labFocusMode, .tap)
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
        _ = engine.tap(devicePoint: CGPoint(x: 0.2, y: 0.8))
        XCTAssertEqual(engine.session.captureMode, .tap)
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
    }

    func testAdaptiveTargetSurvivesBiasAndIsConsumedOnce() {
        let engine = ProductCameraFocusEngine()
        XCTAssertTrue(engine.selectAdaptiveMode())
        _ = engine.tap(devicePoint: CGPoint(x: 0.41, y: 0.52))
        let generation = engine.session.peekAdaptiveSubjectTarget()?.generation
        _ = engine.setBias(-0.5)
        XCTAssertEqual(engine.session.peekAdaptiveSubjectTarget()?.generation, generation)
        XCTAssertEqual(engine.session.captureMode, .adaptive)
        engine.session.consumeAdaptiveSubjectTarget(reason: "completed", sequenceID: UUID())
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
        engine.session.consumeAdaptiveSubjectTarget(reason: "completed", sequenceID: UUID())
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
    }

    func testAdaptiveTargetClearedOnModeChangeAndClose() {
        let engine = ProductCameraFocusEngine()
        XCTAssertTrue(engine.selectAdaptiveMode())
        _ = engine.tap(devicePoint: CGPoint(x: 0.3, y: 0.3))
        XCTAssertNotNil(engine.session.peekAdaptiveSubjectTarget())
        XCTAssertTrue(engine.restoreAuto())
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
        XCTAssertTrue(engine.selectAdaptiveMode())
        _ = engine.tap(devicePoint: CGPoint(x: 0.6, y: 0.6))
        engine.session.handleClose()
        XCTAssertNil(engine.session.peekAdaptiveSubjectTarget())
    }

    @MainActor
    func testAdaptiveTargetSetStatusLabel() {
        let model = ProductCameraFoundationModel()
        var controls = ProductCameraLabControls.idle
        controls.captureMode = .adaptive
        controls.hasAdaptiveTarget = true
        model.captureServiceDidUpdateControls(controls)
        XCTAssertEqual(model.compactStatusLabel, "Adaptive target set")
    }

    func testProductionCameraRemainsSystemPicker() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
    }

    func testFocusPlaneStoreRollsAtSixAndCleansUp() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        for index in 0..<7 {
            let photo = ProductEncodedPhoto(
                id: UUID(),
                data: Data("plane-\(index)".utf8),
                pixelWidth: 64,
                pixelHeight: 48,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
            _ = try ProductCameraFocusPlaneStore.append(
                data: photo.data,
                diagnostics: makeDiagnostics(mode: .auto, actualLens: 0.2),
                photo: photo
            )
        }
        let records = ProductCameraFocusPlaneStore.currentRecords()
        XCTAssertEqual(records.count, 6)
        ProductCameraFocusPlaneStore.deleteAll()
        XCTAssertTrue(ProductCameraFocusPlaneStore.currentRecords().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraFocusPlaneStore.directoryURL.path))
    }

    func testShareZipPreservesExactEncodedHashes() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        XCTAssertTrue(ProductCameraFocusPlaneStore.shareFileURLs().isEmpty)
        var sourceHashes: [String: String] = [:]
        for (index, mode) in [ProductCameraCaptureMode.auto, .tap, .nearerManualPlane, .middleManualPlane, .fartherManualPlane].enumerated() {
            let payload = Data("exact-original-\(index)-\(mode.rawValue)".utf8)
            let photo = ProductEncodedPhoto(
                id: UUID(),
                data: payload,
                pixelWidth: 4032,
                pixelHeight: 3024,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
            _ = try ProductCameraFocusPlaneStore.append(
                data: payload,
                diagnostics: makeDiagnostics(mode: mode, actualLens: 0.15 + Float(index) * 0.2, aeLocked: index >= 2),
                photo: photo
            )
            sourceHashes[photo.id.uuidString + ".jpg"] = ProductCameraFocusHash.sha256Hex(payload)
        }
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        let zipURL = result.url
        XCTAssertEqual(zipURL.lastPathComponent, ProductCameraFocusPlaneStore.shareZipFileName)
        XCTAssertEqual(ProductCameraFocusPlaneStore.shareFileURLs().map(\.lastPathComponent), [ProductCameraFocusPlaneStore.shareZipFileName])
        let extracted = try ProductCameraStoredZip.extract(zipURL)
        XCTAssertNotNil(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        for (name, hash) in sourceHashes {
            let copied = try XCTUnwrap(extracted[name])
            XCTAssertEqual(ProductCameraFocusHash.sha256Hex(copied), hash)
            XCTAssertEqual(copied, try Data(contentsOf: ProductCameraFocusPlaneStore.directoryURL.appendingPathComponent(name)))
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            ProductCameraFocusPlaneShareManifest.self,
            from: try XCTUnwrap(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        )
        XCTAssertEqual(manifest.itemCount, 5)
        XCTAssertEqual(manifest.schemaVersion, ProductCameraFocusPlaneShareManifest.currentSchemaVersion)
        XCTAssertNil(manifest.legacyChecklistSemantics)
        XCTAssertEqual(manifest.checklist["far"], true)
        XCTAssertEqual(manifest.checklist["middle"], true)
        XCTAssertEqual(manifest.checklist["near"], true)
        XCTAssertEqual(
            manifest.items.map(\.captureMode),
            [
                ProductCameraCaptureMode.auto.rawValue,
                ProductCameraCaptureMode.tap.rawValue,
                ProductCameraCaptureMode.nearerManualPlane.rawValue,
                ProductCameraCaptureMode.middleManualPlane.rawValue,
                ProductCameraCaptureMode.fartherManualPlane.rawValue
            ]
        )
        XCTAssertTrue(ProductCameraFocusPlaneStore.isFocusComparisonComplete())
    }

    func testPartialTestSetCanBeSharedAfterConfirmation() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendShareFixture(mode: .tap, payload: "tap-only")
        XCTAssertFalse(ProductCameraFocusPlaneStore.isFocusComparisonComplete())
        XCTAssertEqual(ProductCameraFocusPlaneStore.checklistCapturedCount(), 1)
        XCTAssertTrue(ProductCameraFocusPlaneStore.missingChecklistNames().contains("Far"))
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        XCTAssertTrue(result.hashesVerified)
        XCTAssertGreaterThan(result.fileCount, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        XCTAssertFalse(ProductCameraFocusPlaneStore.currentRecords().isEmpty)
    }

    @MainActor
    func testShareNeverSilentlyNoops() {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.shareButtonTitle, "No test captures available")
        if case .empty = model.requestShare() {
            XCTAssertEqual(model.lastShareError, "No test captures available.")
        } else {
            XCTFail("empty share must surface an error")
        }
    }

    @MainActor
    func testShareErrorsAreVisibleAndLogged() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendShareFixture(mode: .tap, payload: "partial")
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.shareButtonTitle, "Save Partial Test Set (1/5)")
        if case .needsConfirmation(let missing, let count) = model.requestShare() {
            XCTAssertEqual(count, 1)
            XCTAssertTrue(missing.contains("Far"))
            if case .ready(let urls) = model.confirmPartialShare() {
                XCTAssertEqual(urls.first?.pathExtension.lowercased(), "zip")
                XCTAssertTrue(FileManager.default.fileExists(atPath: urls[0].path))
                model.finishShareTestSet(activity: "com.apple.UIKit.activity.CopyToPasteboard", completed: true, error: "none")
                XCTAssertFalse(model.isSharing)
                XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraFocusPlaneStore.directoryURL.path))
            } else {
                XCTFail("confirm should build a zip")
            }
        } else {
            XCTFail("partial share must confirm")
        }
    }

    func testTemporaryFilesSurviveUntilShareCompletion() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendShareFixture(mode: .auto, payload: "keep-me")
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        XCTAssertTrue(FileManager.default.fileExists(atPath: result.url.path))
        let source = try XCTUnwrap(ProductCameraFocusPlaneStore.currentRecords().first)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: ProductCameraFocusPlaneStore.directoryURL.appendingPathComponent(source.fileName).path
            )
        )
    }

    func testCloseFocusHeuristicIsLabeledAndDoesNotBlock() {
        XCTAssertTrue(ProductCameraFocusMath.possibleNearLimit(lensPosition: 0.98, isAdjustingFocus: true))
        XCTAssertFalse(ProductCameraFocusMath.possibleNearLimit(lensPosition: 0.4, isAdjustingFocus: true))
        let engine = ProductCameraFocusEngine()
        engine.device.snapshot = settled(lens: 0.98)
        XCTAssertEqual(engine.shutter(), .beginSettle)
        engine.advanceAndIngest(0.150, snapshot: settled(lens: 0.98))
        XCTAssertEqual(engine.captureCount, 1)
    }

    func testLegacyManualFarJSONDecodesAsMislabeledNearerFocus() throws {
        let record = try decodeLegacyFocusRecord(
            captureMode: "manualFar",
            requested: 0.15,
            actual: 0.148
        )
        XCTAssertEqual(record.captureMode, ProductCameraCaptureMode.nearerManualPlane.rawValue)
        XCTAssertEqual(record.legacyCaptureMode, "manualFar")
        XCTAssertEqual(
            record.legacyFocusSemantics,
            ProductCameraLegacyFocusSemantics.mislabeledNearerFocus.rawValue
        )
        XCTAssertEqual(record.requestedLensPosition ?? -1, 0.15, accuracy: 0.0001)
        XCTAssertEqual(ProductCameraCaptureMode.fromStored(record.captureMode), .nearerManualPlane)
        XCTAssertEqual(ProductCameraFocusPlaneItem(
            id: record.captureID,
            captureMode: .nearerManualPlane,
            actualLensPosition: record.actualLensPosition,
            thumbnail: nil
        ).label, "Near")
    }

    func testLegacyManualNearJSONDecodesAsMislabeledFartherFocus() throws {
        let record = try decodeLegacyFocusRecord(
            captureMode: "manualNear",
            requested: 0.85,
            actual: 0.847
        )
        XCTAssertEqual(record.captureMode, ProductCameraCaptureMode.fartherManualPlane.rawValue)
        XCTAssertEqual(record.legacyCaptureMode, "manualNear")
        XCTAssertEqual(
            record.legacyFocusSemantics,
            ProductCameraLegacyFocusSemantics.mislabeledFartherFocus.rawValue
        )
        XCTAssertEqual(record.requestedLensPosition ?? -1, 0.85, accuracy: 0.0001)
        XCTAssertEqual(ProductCameraCaptureMode.fromStored(record.captureMode), .fartherManualPlane)
        XCTAssertEqual(ProductCameraFocusPlaneItem(
            id: record.captureID,
            captureMode: .fartherManualPlane,
            actualLensPosition: record.actualLensPosition,
            thumbnail: nil
        ).label, "Far")
    }

    func testLegacyTestSetJSONRemapsChecklistWithoutDroppingLegacySemantics() throws {
        let farJSON = legacyFocusRecordJSON(
            captureMode: "manualFar",
            requested: 0.15,
            actual: 0.15,
            fileName: "far.jpg"
        )
        let nearJSON = legacyFocusRecordJSON(
            captureMode: "manualNear",
            requested: 0.85,
            actual: 0.85,
            fileName: "near.jpg"
        )
        let payload = Data("""
        {
          "generatedAt": "2026-01-01T00:00:00Z",
          "itemCount": 2,
          "checklist": { "auto": false, "tap": false, "far": true, "middle": false, "near": true },
          "items": [\(farJSON), \(nearJSON)]
        }
        """.utf8)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(ProductCameraFocusPlaneShareManifest.self, from: payload)
        XCTAssertEqual(manifest.schemaVersion, ProductCameraFocusPlaneShareManifest.currentSchemaVersion)
        XCTAssertEqual(
            manifest.legacyChecklistSemantics,
            ProductCameraFocusPlaneShareManifest.legacyReversedChecklistKey
        )
        XCTAssertEqual(manifest.checklist["near"], true)
        XCTAssertEqual(manifest.checklist["far"], true)
        XCTAssertEqual(manifest.checklist["middle"], false)
        XCTAssertEqual(manifest.items[0].captureMode, ProductCameraCaptureMode.nearerManualPlane.rawValue)
        XCTAssertEqual(manifest.items[0].legacyCaptureMode, "manualFar")
        XCTAssertEqual(
            manifest.items[0].legacyFocusSemantics,
            ProductCameraLegacyFocusSemantics.mislabeledNearerFocus.rawValue
        )
        XCTAssertEqual(manifest.items[1].captureMode, ProductCameraCaptureMode.fartherManualPlane.rawValue)
        XCTAssertEqual(manifest.items[1].legacyCaptureMode, "manualNear")
        XCTAssertEqual(
            manifest.items[1].legacyFocusSemantics,
            ProductCameraLegacyFocusSemantics.mislabeledFartherFocus.rawValue
        )
    }

    func testNewManualCapturesDoNotWriteLegacySemantics() throws {
        ProductCameraFocusPlaneStore.deleteAll()
        defer { ProductCameraFocusPlaneStore.deleteAll() }
        try appendShareFixture(mode: .nearerManualPlane, payload: "new-near")
        try appendShareFixture(mode: .fartherManualPlane, payload: "new-far")
        let records = ProductCameraFocusPlaneStore.currentRecords()
        XCTAssertEqual(records.map(\.captureMode), [
            ProductCameraCaptureMode.nearerManualPlane.rawValue,
            ProductCameraCaptureMode.fartherManualPlane.rawValue
        ])
        XCTAssertTrue(records.allSatisfy { $0.legacyCaptureMode == nil })
        XCTAssertTrue(records.allSatisfy { $0.legacyFocusSemantics == nil })
        let encoded = try JSONEncoder().encode(records[0])
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["legacyCaptureMode"])
        XCTAssertNil(object["legacyFocusSemantics"])
        XCTAssertEqual(object["captureMode"] as? String, ProductCameraCaptureMode.nearerManualPlane.rawValue)
    }

    private func appendShareFixture(mode: ProductCameraCaptureMode, payload: String) throws {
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
            diagnostics: makeDiagnostics(mode: mode, actualLens: 0.3),
            photo: photo
        )
    }

    private func makeDiagnostics(
        mode: ProductCameraCaptureMode,
        actualLens: Float,
        aeLocked: Bool = false
    ) -> ProductCameraCaptureDiagnostics {
        ProductCameraCaptureDiagnostics(
            captureMode: mode,
            requestedLensPosition: mode == .auto || mode == .tap ? nil : actualLens,
            actualLensPosition: actualLens,
            settleResult: .settled,
            settleElapsedMs: 160,
            settleStableMs: 150,
            aeLockRequested: aeLocked,
            actualExposureMode: aeLocked ? "locked" : "continuousAutoExposure",
            actualWhiteBalanceMode: aeLocked ? "locked" : "continuousAutoWhiteBalance",
            iso: 64,
            exposureDurationSeconds: 0.01,
            whiteBalanceRed: 1.2,
            whiteBalanceGreen: 1.0,
            whiteBalanceBlue: 1.1,
            exposureBias: 0,
            focusMode: mode == .auto || mode == .tap ? "continuousAutoFocus" : "locked",
            encodedPixelWidth: 4032,
            encodedPixelHeight: 3024,
            encodedByteSize: 0,
            sha256: ""
        )
    }

    private func settled(lens: Float = 0.42) -> ProductCameraSettleSnapshot {
        ProductCameraSettleSnapshot(
            isAdjustingFocus: false,
            isAdjustingExposure: false,
            isAdjustingWhiteBalance: false,
            lensPosition: lens,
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

    private func decodeLegacyFocusRecord(
        captureMode: String,
        requested: Float,
        actual: Float
    ) throws -> ProductCameraFocusPlaneRecord {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(
            ProductCameraFocusPlaneRecord.self,
            from: Data(legacyFocusRecordJSON(
                captureMode: captureMode,
                requested: requested,
                actual: actual,
                fileName: "legacy.jpg"
            ).utf8)
        )
    }

    private func legacyFocusRecordJSON(
        captureMode: String,
        requested: Float,
        actual: Float,
        fileName: String
    ) -> String {
        """
        {
          "captureID": "00000000-0000-0000-0000-000000000001",
          "timestamp": "2026-01-01T00:00:00Z",
          "pixelWidth": 4032,
          "pixelHeight": 3024,
          "captureMode": "\(captureMode)",
          "requestedLensPosition": \(requested),
          "actualLensPosition": \(actual),
          "settleResult": "settled",
          "settleElapsedMs": 160,
          "settleStableMs": 150,
          "aeLockRequested": false,
          "actualExposureMode": "locked",
          "actualWhiteBalanceMode": "locked",
          "iso": 64,
          "exposureDurationSeconds": 0.01,
          "whiteBalanceRed": 1.2,
          "whiteBalanceGreen": 1.0,
          "whiteBalanceBlue": 1.1,
          "exposureBias": 0,
          "encodedByteSize": 12,
          "sha256": "abc",
          "fileName": "\(fileName)"
        }
        """
    }
}
#endif
