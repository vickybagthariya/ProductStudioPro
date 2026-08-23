#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraAdaptiveBracketCoordinatorTests: XCTestCase {
    override func tearDown() {
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testOnePhotoDelegateAtATimeAndUniqueSettings() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.finishPhoto()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        engine.fireFocus(actual: 0.36)
        engine.settleNow(lens: 0.36)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.finishPhoto()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        engine.fireFocus(actual: 0.48)
        engine.settleNow(lens: 0.48)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.finishPhoto()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        XCTAssertEqual(Set(engine.photoSettingsGenerations).count, engine.photoSettingsGenerations.count)
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.restoreContinuousCount, 1)
        XCTAssertFalse(engine.session.isAdaptiveSequenceActive)
    }

    func testWaitsForFocusAndCaptureBeforeAdvancing() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.40
        XCTAssertTrue(engine.beginAdaptive())
        XCTAssertEqual(engine.coordinator.stage, .findingFocus)
        XCTAssertEqual(engine.coordinator.frames.count, 0)
        engine.settleNow(lens: 0.40)
        XCTAssertEqual(engine.coordinator.stage, .lockingBaseline)
        engine.fireFocus(actual: 0.40)
        XCTAssertEqual(engine.coordinator.stage, .settlingBaseline)
        engine.settleNow(lens: 0.40)
        XCTAssertEqual(engine.coordinator.stage, .capturing)
        XCTAssertEqual(engine.coordinator.frames.count, 0)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 1)
    }

    func testSecondShutterRejectedAndCompletionOnce() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        if case .rejected(let reason) = engine.shutterWhileActive() {
            XCTAssertEqual(reason, "sequence_active")
        } else {
            XCTFail("second shutter must be rejected")
        }
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.36)
        engine.settleNow(lens: 0.36)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.48)
        engine.settleNow(lens: 0.48)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.completionCount, 1)
        engine.coordinator.cancel(reason: "repeat")
        XCTAssertEqual(engine.coordinator.completionCount, 1)
    }

    func testRestoresContinuousDeviceModes() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        Self.assertRestoredAcceptedStillModes(engine)
        XCTAssertFalse(engine.session.isAEWBLocked)
        XCTAssertEqual(engine.device.didRestoreAcceptedStillModes, true)
    }

    func testFiveFrameSequenceRestoresContinuousDeviceModes() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runFiveFrameSequence()
        XCTAssertEqual(engine.coordinator.frames.count, 5)
        Self.assertRestoredAcceptedStillModes(engine)
    }

    func testExposureLockFailureCapturesBaselineOnly() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.lockExposureSucceeds = false
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 1)
        XCTAssertEqual(engine.coordinator.frames.first?.role, .baseline)
        XCTAssertEqual(engine.coordinator.fallbackReason, "exposureLockUnavailable")
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.lastRestoreReason, .fallback)
        Self.assertRestoredAcceptedStillModes(engine)
    }

    func testTapReadyUsesLockedBaselineThenConsumesArm() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.33
        XCTAssertTrue(engine.beginAdaptive(tapArmed: true, tapLens: 0.33, point: CGPoint(x: 0.4, y: 0.45)))
        XCTAssertFalse(engine.session.isTapArmed)
        XCTAssertNil(engine.session.tapReadyLensPosition)
        XCTAssertEqual(engine.coordinator.stage, .lockingBaseline)
        engine.fireFocus(actual: 0.33)
        engine.settleNow(lens: 0.33)
        engine.settleNow(lens: 0.33)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.plan.baseline, Float(0.33), accuracy: 0.0001)
        engine.fireFocus(actual: 0.27)
        engine.settleNow(lens: 0.27)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.39)
        engine.settleNow(lens: 0.39)
        engine.finishPhoto()
        XCTAssertFalse(engine.session.isTapArmed)
        XCTAssertGreaterThan(engine.session.lastConsumedTapGeneration, 0)
        Self.assertRestoredAcceptedStillModes(engine)
    }

    func testRestoreOccursOnce() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        engine.coordinator.resumeDeferredRestoreIfNeeded()
        engine.foreground()
        engine.selectAuto()
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        XCTAssertEqual(engine.coordinator.restoreState, .restored)
    }

    func testAutoCaptureAfterAdaptiveUsesContinuousAF() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        Self.assertRestoredAcceptedStillModes(engine)
        engine.selectAuto()
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus")
        XCTAssertNil(engine.device.lastLockedLensPosition)
        let decision = engine.shutterAfterAdaptive()
        switch decision {
        case .beginSettle, .captureNow:
            break
        default:
            XCTFail("Auto shutter after Adaptive must settle/capture, not Adaptive or reject: \(decision)")
        }
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus")
        XCTAssertEqual(engine.session.labFocusMode, .auto)
        XCTAssertNotEqual(engine.session.captureMode, .adaptive)
    }

    func testSecondAdaptiveMeasuresNewBaseline() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        XCTAssertEqual(engine.coordinator.plan.baseline, Float(0.42), accuracy: 0.0001)
        XCTAssertNil(engine.device.lastLockedLensPosition)
        engine.device.snapshot.lensPosition = 0.55
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.55)
        XCTAssertEqual(engine.device.lastLockedLensPosition ?? -1, Float(0.55), accuracy: 0.0001)
        XCTAssertNotEqual(engine.device.lastLockedLensPosition ?? 0, Float(0.48), accuracy: 0.0001)
    }

    func testAnalysisFailureRestoresContinuousDeviceModes() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        engine.failPhoto()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.lastRestoreReason, .fallback)
        Self.assertRestoredAcceptedStillModes(engine)
    }

    func testProxyComparisonKeepsCompactTileMapsNotDecodedRasters() {
        let jpeg = ProductCameraBracketFixture.sharpJPEG(width: 160, height: 120)
        let metrics = ProductCameraBracketAnalyzer.analyzeEncodedJPEG(jpeg, tapPoint: nil)
        XCTAssertNotNil(metrics)
        XCTAssertEqual(metrics?.tileGrid, 8)
        XCTAssertEqual(metrics?.tileMap.count, 64)
        XCTAssertLessThanOrEqual(metrics?.proxyWidth ?? 0, 1024)
        XCTAssertLessThanOrEqual(metrics?.proxyHeight ?? 0, 1024)
    }

    func testZeroBaselineDuplicateChainDiscoversFartherPlanesThenFallsBack() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0
        engine.coordinator.analysisPolicy.maxTranslationPx = 1000
        engine.coordinator.analysisPolicy.maxRotationDegrees = 180
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0)
        engine.fireFocus(actual: 0)
        engine.settleNow(lens: 0)
        engine.settleNow(lens: 0)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.06)
        engine.settleNow(lens: 0.06)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.12)
        engine.settleNow(lens: 0.12)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.18)
        engine.settleNow(lens: 0.18)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 4)
        let requested = engine.coordinator.frames.map(\.requestedLensPosition)
        XCTAssertEqual(requested[0], Float(0), accuracy: 0.0001)
        XCTAssertEqual(requested[1], Float(0.06), accuracy: 0.0001)
        XCTAssertEqual(requested[2], Float(0.12), accuracy: 0.0001)
        XCTAssertEqual(requested[3], Float(0.18), accuracy: 0.0001)
        XCTAssertEqual(engine.coordinator.frames[1].role, .fartherFocusPlane)
        XCTAssertEqual(engine.coordinator.frames[2].role, .optionalFartherFocusPlane)
        XCTAssertFalse(engine.coordinator.frames.contains(where: { $0.requestedLensPosition >= 0.80 }))
        let url = ProductCameraAdaptiveBracketStore.sequenceURL(engine.coordinator.sequenceID)
            .appendingPathComponent(ProductCameraAdaptiveBracketStore.analysisFileName)
        let document = try JSONDecoder().decode(
            ProductCameraBracketAnalysisDocument.self,
            from: try Data(contentsOf: url)
        )
        XCTAssertEqual(document.schemaVersion, 3)
        XCTAssertEqual(document.planningPolicyVersion, 2)
        XCTAssertEqual(
            document.frames.first(where: { $0.captureID == document.bestSingleCaptureID })?.role,
            .baseline
        )
        Self.assertRestoredAcceptedStillModes(engine)
    }

    func testBoundaryDiscoveryStopsWhenSecondProbeGloballyDefocused() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0
        engine.coordinator.analysisPolicy.maxTranslationPx = 1000
        engine.coordinator.analysisPolicy.maxRotationDegrees = 180
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0)
        engine.fireFocus(actual: 0)
        engine.settleNow(lens: 0)
        engine.settleNow(lens: 0)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.06)
        engine.settleNow(lens: 0.06)
        engine.finishPhoto()
        engine.nextPhotoData = ProductCameraBracketFixture.blurredJPEG()
        engine.fireFocus(actual: 0.12)
        engine.settleNow(lens: 0.12)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 3)
        XCTAssertEqual(engine.coordinator.frames.last?.classification, .globallyDefocused)
        XCTAssertEqual(
            engine.coordinator.frames.first(where: { $0.role == .baseline })?.classification,
            .baseline
        )
        XCTAssertEqual(engine.finishCount, 1)
    }

    func testBoundaryDiscoveryStopsWhenAchievedPositionIsNotDistinct() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0
        engine.coordinator.analysisPolicy.maxTranslationPx = 1000
        engine.coordinator.analysisPolicy.maxRotationDegrees = 180
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0)
        engine.fireFocus(actual: 0)
        engine.settleNow(lens: 0)
        engine.settleNow(lens: 0)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.06)
        engine.settleNow(lens: 0.06)
        engine.finishPhoto()
        engine.fireFocus(actual: 0.06)
        engine.settleNow(lens: 0.06)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 3)
        XCTAssertEqual(engine.coordinator.frames.last?.requestedLensPosition ?? -1, Float(0.12), accuracy: 0.0001)
        XCTAssertEqual(engine.coordinator.frames.last?.actualLensPosition ?? -1, Float(0.06), accuracy: 0.0001)
        XCTAssertEqual(engine.finishCount, 1)
    }

    func testPeakMemoryInJSONMatchesTrackedMaximum() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        var samples: [Double] = [
            200, 205, 208, 210, 212, 215, 218, 222.2, 219, 216, 214, 213, 212.8, 212.4, 212.1, 211.5, 211, 210.5
        ]
        engine.coordinator.testingObservedResident = {
            if samples.isEmpty { return 210 }
            return samples.removeFirst()
        }
        engine.runThreeFrameSequence()
        XCTAssertEqual(engine.coordinator.peakResidentMB, 222.2, accuracy: 0.05)
        let url = ProductCameraAdaptiveBracketStore.sequenceURL(engine.coordinator.sequenceID)
            .appendingPathComponent(ProductCameraAdaptiveBracketStore.analysisFileName)
        let document = try JSONDecoder().decode(
            ProductCameraBracketAnalysisDocument.self,
            from: try Data(contentsOf: url)
        )
        XCTAssertEqual(document.peakResidentMB, engine.coordinator.peakResidentMB, accuracy: 0.0001)
        XCTAssertEqual(document.beginResidentMB, engine.coordinator.beginResidentMB, accuracy: 0.0001)
        XCTAssertEqual(document.endingResidentMB, engine.coordinator.endingResidentMB, accuracy: 0.0001)
        XCTAssertEqual(document.preCleanupResidentMB, engine.coordinator.preCleanupResidentMB, accuracy: 0.0001)
        XCTAssertEqual(document.postCleanupResidentMB, engine.coordinator.postCleanupResidentMB, accuracy: 0.0001)
        XCTAssertEqual(
            document.residentDeltaFromBeginMB,
            document.peakResidentMB - document.beginResidentMB,
            accuracy: 0.0001
        )
        XCTAssertGreaterThanOrEqual(document.peakResidentMB, document.beginResidentMB)
    }

    private static func assertRestoredAcceptedStillModes(
        _ engine: ProductCameraAdaptiveBracketEngine,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus", file: file, line: line)
        XCTAssertEqual(engine.device.exposureMode, "continuousAutoExposure", file: file, line: line)
        XCTAssertEqual(engine.device.whiteBalanceMode, "continuousAutoWhiteBalance", file: file, line: line)
        XCTAssertTrue(engine.device.subjectAreaMonitoring, file: file, line: line)
        XCTAssertEqual(engine.device.focusPoint?.x, 0.5, file: file, line: line)
        XCTAssertEqual(engine.device.focusPoint?.y, 0.5, file: file, line: line)
        XCTAssertEqual(engine.device.exposurePoint?.x, 0.5, file: file, line: line)
        XCTAssertEqual(engine.device.exposurePoint?.y, 0.5, file: file, line: line)
        XCTAssertNil(engine.device.lastLockedLensPosition, file: file, line: line)
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1, file: file, line: line)
        XCTAssertEqual(engine.restoreContinuousCount, 1, file: file, line: line)
        XCTAssertEqual(engine.coordinator.restoreState, .restored, file: file, line: line)
        XCTAssertFalse(engine.session.isTapArmed, file: file, line: line)
        XCTAssertTrue(engine.device.didRestoreAcceptedStillModes, file: file, line: line)
    }
}
#endif
