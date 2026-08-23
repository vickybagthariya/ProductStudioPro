#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraAdaptiveBracketLifecycleTests: XCTestCase {
    override func tearDown() {
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    func testCloseAtEverySequenceStage() {
        let stages: [(String, (ProductCameraAdaptiveBracketEngine) -> Void)] = [
            ("findingFocus", { _ in }),
            ("lockingBaseline", { $0.settleNow(lens: 0.42) }),
            ("settlingBaseline", {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
            }),
            ("lockingExposure", {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
            }),
            ("capturing", {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
                $0.settleNow(lens: 0.42)
            })
        ]
        for (name, drive) in stages {
            let engine = ProductCameraAdaptiveBracketEngine()
            engine.device.snapshot.lensPosition = 0.42
            XCTAssertTrue(engine.beginAdaptive(), name)
            drive(engine)
            engine.close()
            if engine.activePhotoDelegates > 0 {
                engine.finishPhoto()
            }
            XCTAssertEqual(engine.finishCount, 1, name)
            XCTAssertTrue(engine.coordinator.didComplete, name)
            XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(engine.coordinator.sequenceID).path), name)
        }
    }

    func testBackgroundAtEverySequenceStage() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.background()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.cancelReason, "background")
        XCTAssertFalse(engine.didCaptureAfterCancel)
    }

    func testInterruptionDuringFocusMove() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        XCTAssertEqual(engine.coordinator.stage, .lockingBaseline)
        engine.interrupt()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.cancelReason, "interruption")
    }

    func testInterruptionDuringPhotoDelegate() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.interrupt()
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.finishPhoto()
        XCTAssertEqual(engine.activePhotoDelegates, 0)
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertFalse(engine.coordinator.isActive)
        XCTAssertEqual(engine.coordinator.restoreState, .pending)
        XCTAssertFalse(engine.didCaptureAfterCancel)
        engine.foreground()
        XCTAssertEqual(engine.coordinator.restoreState, .restored)
        XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus")
        XCTAssertEqual(engine.device.exposureMode, "continuousAutoExposure")
        XCTAssertEqual(engine.device.whiteBalanceMode, "continuousAutoWhiteBalance")
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        XCTAssertEqual(engine.coordinator.lastRestoreReason, .resume)
    }

    func testMemoryWarningRetainsBaseline() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 1)
        engine.memoryWarning()
        if engine.activePhotoDelegates > 0 {
            engine.finishPhoto()
        }
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.cancelReason, "memoryWarning")
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: ProductCameraAdaptiveBracketStore.sequenceURL(engine.coordinator.sequenceID)
                    .appendingPathComponent("baseline.jpg").path
            )
        )
    }

    func testNoStaleCaptureCallbackAdvancesSequence() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.close()
        engine.finishPhoto()
        XCTAssertEqual(engine.coordinator.frames.count, 0)
        XCTAssertEqual(engine.finishCount, 1)
    }

    func testIncompleteFilesCleanedOnClose() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        engine.finishPhoto()
        let id = engine.coordinator.sequenceID
        engine.close()
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(id).path))
    }

    func testShareZipIncludesAdaptiveBracket() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        ProductCameraFocusPlaneStore.deleteAll()
        let payload = Data("auto-ref".utf8)
        _ = try ProductCameraFocusPlaneStore.append(
            data: payload,
            diagnostics: ProductCameraCaptureDiagnostics(
                captureMode: .auto,
                requestedLensPosition: nil,
                actualLensPosition: 0.4,
                settleResult: .settled,
                settleElapsedMs: 150,
                settleStableMs: 150,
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
                encodedPixelWidth: 64,
                encodedPixelHeight: 48,
                encodedByteSize: payload.count,
                sha256: ProductCameraFocusHash.sha256Hex(payload)
            ),
            photo: ProductEncodedPhoto(
                id: UUID(),
                data: payload,
                pixelWidth: 64,
                pixelHeight: 48,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
        )
        let zip = try ProductCameraFocusPlaneStore.makeShareZip()
        let extracted = try ProductCameraStoredZip.extract(zip.url)
        XCTAssertNotNil(extracted["adaptive-bracket/baseline.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/bracket-analysis.json"])
    }

    @MainActor
    func testAdaptiveModeDoesNotChangeChecklist() {
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.checklistCapturedCount, 0)
        XCTAssertFalse(model.capturedModes.contains(.adaptive))
        XCTAssertEqual(model.compactFocusModeTitle, "Auto")
        var controls = ProductCameraLabControls.idle
        controls.captureMode = .adaptive
        controls.labFocusMode = .adaptive
        model.captureServiceDidUpdateControls(controls)
        XCTAssertEqual(model.compactFocusModeTitle, "Adaptive")
        XCTAssertEqual(model.checklistCapturedCount, 0)
    }

    func testCancellationAtEveryStageRestoresOrDefersOnce() {
        let stages: [(String, ProductCameraAdaptiveBracketStage, (ProductCameraAdaptiveBracketEngine) -> Void)] = [
            ("findingFocus", .findingFocus, { _ in }),
            ("lockingBaseline", .lockingBaseline, { $0.settleNow(lens: 0.42) }),
            ("settlingBaseline", .settlingBaseline, {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
            }),
            ("lockingExposure", .capturing, {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
            }),
            ("capturing", .capturing, {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
                $0.settleNow(lens: 0.42)
            }),
            ("analyzing", .analyzing, {
                $0.cancelOnStage = .analyzing
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
                $0.settleNow(lens: 0.42)
                $0.finishPhoto()
            }),
            ("movingFocus", .movingFocus, {
                $0.settleNow(lens: 0.42)
                $0.fireFocus(actual: 0.42)
                $0.settleNow(lens: 0.42)
                $0.settleNow(lens: 0.42)
                $0.finishPhoto()
            })
        ]
        for (name, expected, drive) in stages {
            let engine = ProductCameraAdaptiveBracketEngine()
            engine.device.snapshot.lensPosition = 0.42
            XCTAssertTrue(engine.beginAdaptive(), name)
            drive(engine)
            if expected != .analyzing {
                XCTAssertEqual(engine.coordinator.stage, expected, name)
                engine.sessionQueue.sync {
                    engine.coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.close.rawValue, retainWritten: false)
                }
            }
            if engine.activePhotoDelegates > 0 {
                XCTAssertEqual(engine.coordinator.restoreContinuousCount, 0, name)
                engine.finishPhoto()
            }
            XCTAssertEqual(engine.finishCount, 1, name)
            XCTAssertTrue(engine.coordinator.didComplete, name)
            XCTAssertFalse(engine.didCaptureAfterCancel, name)
            XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1, name)
            XCTAssertEqual(engine.coordinator.restoreState, .restored, name)
            XCTAssertEqual(engine.device.focusMode, "continuousAutoFocus", name)
            XCTAssertEqual(engine.device.exposureMode, "continuousAutoExposure", name)
            XCTAssertEqual(engine.device.whiteBalanceMode, "continuousAutoWhiteBalance", name)
            engine.sessionQueue.sync {
                engine.coordinator.cancel(reason: "repeat")
            }
            XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1, name)
        }
    }

    func testBackgroundAndMemoryWarningRestoreContinuousModes() {
        let background = ProductCameraAdaptiveBracketEngine()
        background.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(background.beginAdaptive())
        background.background()
        XCTAssertEqual(background.finishCount, 1)
        XCTAssertFalse(background.didCaptureAfterCancel)
        XCTAssertEqual(background.device.focusMode, "continuousAutoFocus")
        XCTAssertEqual(background.device.exposureMode, "continuousAutoExposure")
        XCTAssertEqual(background.device.whiteBalanceMode, "continuousAutoWhiteBalance")
        XCTAssertEqual(background.coordinator.restoreContinuousCount, 1)

        let memory = ProductCameraAdaptiveBracketEngine()
        memory.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(memory.beginAdaptive())
        memory.settleNow(lens: 0.42)
        memory.fireFocus(actual: 0.42)
        memory.settleNow(lens: 0.42)
        memory.settleNow(lens: 0.42)
        memory.finishPhoto()
        memory.memoryWarning()
        if memory.activePhotoDelegates > 0 {
            memory.finishPhoto()
        }
        XCTAssertEqual(memory.coordinator.cancelReason, "memoryWarning")
        XCTAssertEqual(memory.device.focusMode, "continuousAutoFocus")
        XCTAssertEqual(memory.device.exposureMode, "continuousAutoExposure")
        XCTAssertEqual(memory.device.whiteBalanceMode, "continuousAutoWhiteBalance")
        XCTAssertEqual(memory.coordinator.restoreContinuousCount, 1)
        XCTAssertFalse(memory.didCaptureAfterCancel)
    }

    func testCloseInvalidatesDeviceAndSkipsUnsafeRestoreAfterPhoto() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.settleNow(lens: 0.42)
        engine.fireFocus(actual: 0.42)
        engine.settleNow(lens: 0.42)
        engine.settleNow(lens: 0.42)
        XCTAssertEqual(engine.activePhotoDelegates, 1)
        engine.close()
        XCTAssertEqual(engine.finishCount, 0)
        engine.finishPhoto()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertFalse(engine.didCaptureAfterCancel)
        XCTAssertTrue(engine.device.isInvalidated)
        XCTAssertEqual(engine.coordinator.restoreState, .skipped)
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 0)
    }

    func testCloseBeforeLensLockRestoresThenInvalidates() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.device.snapshot.lensPosition = 0.42
        XCTAssertTrue(engine.beginAdaptive())
        engine.close()
        XCTAssertEqual(engine.finishCount, 1)
        XCTAssertEqual(engine.coordinator.restoreState, .restored)
        XCTAssertEqual(engine.coordinator.restoreContinuousCount, 1)
        XCTAssertTrue(engine.device.isInvalidated)
        XCTAssertFalse(engine.didCaptureAfterCancel)
    }
}
#endif
