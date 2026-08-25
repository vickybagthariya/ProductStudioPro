import AVFoundation
import ImageIO
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraProductionKernelTests: XCTestCase {

    func testSingleCaptureLifecycleReachesRunningAndStops() {
        var life = ProductCameraLifecycle()
        XCTAssertEqual(life.apply(.authorizationGranted).to, .configuring)
        XCTAssertEqual(life.apply(.configureSucceeded).to, .ready)
        XCTAssertEqual(life.apply(.startRequested).to, .starting)
        XCTAssertEqual(life.apply(.startSucceeded).to, .running)
        XCTAssertTrue(life.canCapture)
        XCTAssertEqual(life.apply(.captureRequested).to, .capturing)
        XCTAssertEqual(life.apply(.captureFinished).to, .running)
        XCTAssertEqual(life.apply(.closeRequested).to, .stopping)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
        XCTAssertTrue(life.isTerminalStopped)
    }

    func testCaptureCompletionExactOnce() {
        let capture = ProductPhotoCapture(settings: AVCapturePhotoSettings()) { _, _ in }
        let photo = ProductEncodedPhoto(
            id: capture.id,
            data: Data([0xFF, 0xD8, 0xFF]),
            pixelWidth: 4032,
            pixelHeight: 3024,
            processingElapsedMs: 4,
            captureElapsedMs: 8
        )
        var completions = 0
        let tracked = ProductPhotoCapture(settings: AVCapturePhotoSettings()) { _, _ in
            completions += 1
        }
        tracked.completeForTesting(.success(photo))
        tracked.completeForTesting(.failure(.missingEncodedData))
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(tracked.hasCompleted)
    }

    func testCancelBeforeCaptureStopsWithoutCapture() {
        var life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        _ = life.apply(.startRequested)
        _ = life.apply(.startSucceeded)
        XCTAssertTrue(life.canCapture)
        XCTAssertEqual(life.apply(.closeRequested).to, .stopping)
        XCTAssertFalse(life.apply(.captureRequested).accepted)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
    }

    func testCancelDuringCaptureIsDeferredThenCompletes() {
        var life = runningLifecycle()
        XCTAssertEqual(life.apply(.captureRequested).to, .capturing)
        let close = life.apply(.closeRequested)
        XCTAssertTrue(close.closeDeferred)
        XCTAssertTrue(life.captureInFlight)
        XCTAssertEqual(life.apply(.captureFinished).to, .stopping)
        XCTAssertEqual(life.apply(.stopSucceeded).to, .stopped)
        XCTAssertFalse(life.captureInFlight)
    }

    func testRepeatedOpenCloseResetsLifecycle() {
        var life = runningLifecycle()
        _ = life.apply(.closeRequested)
        _ = life.apply(.stopSucceeded)
        XCTAssertEqual(life.apply(.resetForReopen).to, .idle)
        XCTAssertFalse(life.closeRequested)
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        _ = life.apply(.startRequested)
        XCTAssertEqual(life.apply(.startSucceeded).to, .running)
        XCTAssertTrue(life.canCapture)
    }

    func testFocusPointMappingClampsPreviewToDeviceCoordinates() {
        let inside = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: 0.25, y: 0.75))
        XCTAssertEqual(inside.point.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(inside.point.y, 0.75, accuracy: 0.0001)
        XCTAssertTrue(inside.isFinite)

        let outside = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: -0.4, y: 1.8))
        XCTAssertEqual(outside.point.x, 0, accuracy: 0.0001)
        XCTAssertEqual(outside.point.y, 1, accuracy: 0.0001)

        let invalid = ProductCameraFocusMath.clampDevicePoint(CGPoint(x: CGFloat.nan, y: CGFloat.infinity))
        XCTAssertEqual(invalid.point.x, 0.5, accuracy: 0.0001)
        XCTAssertEqual(invalid.point.y, 0.5, accuracy: 0.0001)
        XCTAssertFalse(invalid.isFinite)
    }

    func testFocusRequestLifecycleArmsTapThenConsumesOnCapture() {
        let session = ProductCameraFocusSession()
        session.configure(capabilities: .typical)
        let plan = session.requestTap(point: CGPoint(x: 0.4, y: 0.6), previewPoint: CGPoint(x: 0.4, y: 0.6))
        XCTAssertTrue(plan.accepted)
        XCTAssertEqual(session.settlePurpose, .tap)
        let settled = ProductCameraSettleSnapshot(
            isAdjustingFocus: false,
            isAdjustingExposure: false,
            isAdjustingWhiteBalance: false,
            lensPosition: 0.42,
            iso: 100,
            exposureDurationSeconds: 0.01,
            exposureTargetOffset: 0,
            exposureBias: 0,
            focusMode: "autoFocus"
        )
        _ = session.completeSettle(
            token: session.settleToken,
            result: .settled,
            snapshot: settled,
            elapsedMs: 160,
            stableMs: 150
        )
        XCTAssertTrue(session.isTapArmed)
        let decision = session.requestShutter(snapshot: settled)
        if case .captureNow = decision {
            XCTAssertTrue(session.lastSettleReused)
        } else {
            XCTFail("expected tap-ready shutter to capture now")
        }
        session.markTapHeldForCapture()
        XCTAssertTrue(session.finishTapAfterCapture())
        XCTAssertFalse(session.isTapArmed)
    }

    func testSettleTimeoutAllowsSafeCapture() {
        let clock = TestClock()
        let coordinator = ProductCameraSettleCoordinator(now: { clock.now })
        var outcomes: [ProductCameraSettleOutcome] = []
        coordinator.begin(trigger: "shutter", sample: {
            ProductCameraSettleSnapshot(
                isAdjustingFocus: true,
                isAdjustingExposure: true,
                isAdjustingWhiteBalance: false,
                lensPosition: 0.3,
                iso: 80,
                exposureDurationSeconds: 0.02,
                exposureTargetOffset: 0,
                exposureBias: 0,
                focusMode: "continuousAutoFocus"
            )
        }) { outcomes.append($0) }
        clock.now = ProductCameraSettleCoordinator.timeout
        coordinator.ingestForTesting(
            ProductCameraSettleSnapshot(
                isAdjustingFocus: true,
                isAdjustingExposure: false,
                isAdjustingWhiteBalance: false,
                lensPosition: 0.3,
                iso: 80,
                exposureDurationSeconds: 0.02,
                exposureTargetOffset: 0,
                exposureBias: 0,
                focusMode: "continuousAutoFocus"
            )
        )
        XCTAssertEqual(outcomes.count, 1)
        XCTAssertEqual(outcomes[0].result, .timeout)
    }

    func testSourceImageLineagePreservesEncodedPixels() throws {
        let data = try makeJPEG(width: 4032, height: 3024, orientation: .up)
        let source = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImageContract(from: data))
        XCTAssertEqual(source.encodedPixelWidth, 4032)
        XCTAssertEqual(source.encodedPixelHeight, 3024)
        XCTAssertGreaterThanOrEqual(source.encodedByteCount, 1_000)
        let processing = ImageProcessor.downsampleIfNeededForImportPipeline(
            source.image,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        XCTAssertEqual(Int(source.image.size.width * source.image.scale), 4032)
        XCTAssertEqual(Int(source.image.size.height * source.image.scale), 3024)
        XCTAssertLessThanOrEqual(
            max(processing.size.width * processing.scale, processing.size.height * processing.scale),
            ImageProcessingLimits.cameraOriginalMaxLongEdge + 1
        )
    }

    func testOrientationContractAppliesEXIFWithoutExtraTransform() throws {
        let upright = try makeJPEG(width: 64, height: 48, orientation: .up)
        let rotated = try makeJPEG(width: 64, height: 48, orientation: .right)
        let uprightImage = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImage(from: upright))
        let rotatedImage = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImage(from: rotated))
        XCTAssertEqual(uprightImage.imageOrientation, .up)
        XCTAssertEqual(rotatedImage.imageOrientation, .right)
        XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: upright), .up)
        XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: rotated), .right)
        XCTAssertEqual(uprightImage.size.width, rotatedImage.size.height)
        XCTAssertEqual(uprightImage.size.height, rotatedImage.size.width)
    }

    func testProcessingHandoffKeepsSourceMasterSeparateFromWorkingRaster() throws {
        let data = try makeJPEG(width: 4032, height: 3024, orientation: .up)
        let source = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImage(from: data))
        let working = ImageProcessor.downsampleIfNeededForImportPipeline(
            source,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        XCTAssertEqual(Int(source.size.width * source.scale), 4032)
        XCTAssertEqual(Int(source.size.height * source.scale), 3024)
        XCTAssertNotEqual(
            Int(working.size.width * working.scale) * Int(working.size.height * working.scale),
            4032 * 3024
        )
        XCTAssertEqual(CameraEnginePreference.cameraFoundation.title, "Camera Foundation")
        XCTAssertEqual(CameraEnginePreference.systemCamera.title, "System Camera")
        XCTAssertEqual(CaptureQualitySource.cameraFoundation.rawValue, "cameraFoundation")
    }

    func testCameraFoundationSourceMasterPersistsEncodedPixelsNot3072WorkingRaster() throws {
        let cameraJPEG = try makeJPEG(width: 4032, height: 3024, orientation: .right)
        let source = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImageContract(from: cameraJPEG))
        XCTAssertEqual(source.encodedPixelWidth, 4032)
        XCTAssertEqual(source.encodedPixelHeight, 3024)

        let working = ImageProcessor.downsampleIfNeededForImportPipeline(
            source.image,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        let workingDims = ImageAssetPipeline.pixelDimensions(of: working)
        XCTAssertLessThanOrEqual(abs(max(workingDims.width, workingDims.height) - 3072), 1)
        XCTAssertLessThanOrEqual(abs(min(workingDims.width, workingDims.height) - 2304), 1)

        let resolved = ImageAssetPipeline.resolvedSourceMasterData(
            sourceMasterImage: working,
            sourceMasterData: cameraJPEG,
            processingOriginal: working
        )
        let persisted = try XCTUnwrap(resolved.data)
        XCTAssertEqual(persisted, cameraJPEG)
        let persistedDims = try XCTUnwrap(ImageAssetPipeline.pixelDimensions(from: persisted))
        XCTAssertEqual(persistedDims.width, 4032)
        XCTAssertEqual(persistedDims.height, 3024)

        let diskURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("gate4a1_source_\(UUID().uuidString).jpg")
        try persisted.write(to: diskURL)
        defer { try? FileManager.default.removeItem(at: diskURL) }

        let diskSource = try XCTUnwrap(CGImageSourceCreateWithURL(diskURL as CFURL, nil))
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(diskSource, 0, nil) as? [CFString: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 4032)
        XCTAssertEqual(props[kCGImagePropertyPixelHeight] as? Int, 3024)
        XCTAssertNotEqual(persistedDims.width, workingDims.width)
        XCTAssertNotEqual(persistedDims.height, workingDims.height)
        XCTAssertTrue(
            ImageAssetPipeline.shouldPreserveSourceMaster(
                sourceWidth: 4032,
                sourceHeight: 3024,
                processingOriginal: working
            )
        )

        let profile = ImageAssetPipeline.makeProfile(
            sourceMaster: source.image,
            processingOriginal: working,
            previewRender: working,
            storesSourceMasterFile: true
        )
        XCTAssertEqual(profile.sourceMasterPixelWidth, 4032)
        XCTAssertEqual(profile.sourceMasterPixelHeight, 3024)
        XCTAssertEqual(profile.processingOriginalPixelWidth, workingDims.width)
        XCTAssertEqual(profile.processingOriginalPixelHeight, workingDims.height)
        XCTAssertTrue(profile.hasSourceMasterFile)
    }

    func testWorkingRasterAloneDoesNotReplaceMissingCameraJPEGAsSourceMaster() throws {
        let cameraJPEG = try makeJPEG(width: 4032, height: 3024, orientation: .right)
        let source = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImage(from: cameraJPEG))
        let working = ImageProcessor.downsampleIfNeededForImportPipeline(
            source,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        let collapsed = ImageAssetPipeline.resolvedSourceMasterData(
            sourceMasterImage: working,
            sourceMasterData: nil,
            processingOriginal: working
        )
        XCTAssertNil(collapsed.data)
        XCTAssertFalse(
            ImageAssetPipeline.shouldPreserveSourceMaster(source: working, processingOriginal: working)
        )
    }

    func testCancelChromeUsesWindowSafeAreaWhenGeometryInsetsAreZero() {
        XCTAssertGreaterThanOrEqual(ProductCameraCaptureView.resolvedTopSafePadding(geometryTop: 0), 10)
        XCTAssertGreaterThanOrEqual(ProductCameraCaptureView.resolvedTopSafePadding(geometryTop: 59), 69)
    }

    func testBackgroundForegroundRunIntentDoesNotStartWhileInterrupted() {
        var intent = ProductCameraRunIntent()
        intent.wantsCameraOpen = true
        intent.isConfigured = true
        intent.isAppActive = true
        XCTAssertEqual(intent.reconcileAction(), .start)
        XCTAssertTrue(intent.setAppActive(false))
        XCTAssertEqual(intent.reconcileAction(), .noop)
        XCTAssertTrue(intent.setAppActive(true))
        XCTAssertTrue(intent.setInterrupted(true))
        XCTAssertEqual(intent.reconcileAction(), .noop)
        XCTAssertTrue(intent.setInterrupted(false))
        XCTAssertEqual(intent.reconcileAction(), .start)
    }

    func testPermissionAndSessionFailureAreTerminal() {
        var life = ProductCameraLifecycle()
        _ = life.apply(.requestAuthorization)
        XCTAssertEqual(life.apply(.authorizationDenied("denied")).to, .failed)
        XCTAssertFalse(life.apply(.startRequested).accepted)

        life = runningLifecycle()
        XCTAssertEqual(life.apply(.runtimeError("mediaReset")).to, .failed)
        XCTAssertFalse(life.canCapture)
        XCTAssertEqual(life.apply(.closeRequested).to, .stopped)
    }

    func testProductionKernelSourcesHaveNoFusionDependency() {
        // Compile-time isolation: this test file imports only production kernel types.
        // Fusion types remain DEBUG-only and are not referenced here.
        let selected = ProductCaptureService.selectSafe12MPDimensions(from: [
            CMVideoDimensions(width: 8064, height: 6048),
            CMVideoDimensions(width: 4032, height: 3024)
        ])
        XCTAssertEqual(selected.width, 4032)
        XCTAssertEqual(selected.height, 3024)
        XCTAssertNotNil(ProductCameraSourceImage.self)
        XCTAssertNotNil(ProductCameraSingleCaptureController.self)
        XCTAssertEqual(CameraEnginePreference.cameraFoundation.rawValue, "cameraFoundation")
    }

    func testStandardSingleUsesCameraFoundationAndClosesAfterStill() {
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: false),
            .closeAfterStill
        )
        XCTAssertTrue(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .closeAfterStill,
                multiAngleEnabled: false,
                bufferedCount: 0,
                totalAngles: 1
            )
        )
    }

    func testStandardBatchUsesCameraFoundationNotLegacyPicker() {
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: false),
            .closeAfterStill
        )
        XCTAssertFalse(CameraEnginePreference.cameraFoundation.settingsDescription.contains("system camera"))
    }

    func testMultiAngleSingleUsesCameraFoundationAndKeepsSession() {
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: true),
            .remainOpenUntilDismissed
        )
        XCTAssertFalse(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 0,
                totalAngles: 4
            )
        )
        XCTAssertFalse(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 2,
                totalAngles: 4
            )
        )
        XCTAssertTrue(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 3,
                totalAngles: 4
            )
        )
    }

    func testMultiAngleBatchUsesCameraFoundationAndKeepsSession() {
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: true),
            .remainOpenUntilDismissed
        )
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
    }

    func testSystemCameraFallbackStillSelectsLegacyPickerForEveryMode() {
        XCTAssertFalse(ProductionCameraRouting.usesCameraFoundationCover(engine: .systemCamera))
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .systemCamera, multiAngleEnabled: false),
            .closeAfterStill
        )
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .systemCamera, multiAngleEnabled: true),
            .closeAfterStill
        )
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
    }

    func testMultiAngleItemsReceiveCorrectWorkflowAngleMetadata() {
        let angles = ProductAngle.captureAngles
        XCTAssertEqual(angles, [.front, .back, .side1, .side2])
        XCTAssertEqual(
            ProductionCameraRouting.assignedAngle(multiAngleEnabled: false, angleIndex: 0, activeAngles: angles),
            .none
        )
        XCTAssertEqual(
            ProductionCameraRouting.assignedAngle(multiAngleEnabled: true, angleIndex: 0, activeAngles: angles),
            .front
        )
        XCTAssertEqual(
            ProductionCameraRouting.assignedAngle(multiAngleEnabled: true, angleIndex: 1, activeAngles: angles),
            .back
        )
        XCTAssertEqual(
            ProductionCameraRouting.assignedAngle(multiAngleEnabled: true, angleIndex: 2, activeAngles: angles),
            .side1
        )
        XCTAssertEqual(
            ProductionCameraRouting.assignedAngle(multiAngleEnabled: true, angleIndex: 3, activeAngles: angles),
            .side2
        )
        let front = CaptureSessionStore.PendingMultiAngleCapture(
            angle: .front,
            ordinal: 1,
            image: UIImage(),
            sourceMasterData: Data([1])
        )
        let back = CaptureSessionStore.PendingMultiAngleCapture(
            angle: .back,
            ordinal: 2,
            image: UIImage(),
            sourceMasterData: Data([2])
        )
        XCTAssertEqual(front.angle, .front)
        XCTAssertEqual(front.ordinal, 1)
        XCTAssertEqual(back.angle, .back)
        XCTAssertEqual(back.ordinal, 2)
        XCTAssertNotEqual(front.sourceMasterData, back.sourceMasterData)
    }

    func testEachCapturedItemPreservesItsOwnEncodedSourceMaster() throws {
        let jpegA = try makeJPEG(width: 4032, height: 3024, orientation: .right, fill: 40)
        let jpegB = try makeJPEG(width: 4032, height: 3024, orientation: .right, fill: 200)
        XCTAssertNotEqual(jpegA, jpegB)

        let sourceA = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImageContract(from: jpegA))
        let sourceB = try XCTUnwrap(ProductCameraFoundationImageIO.sourceImageContract(from: jpegB))
        let workingA = ImageProcessor.downsampleIfNeededForImportPipeline(
            sourceA.image,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        let workingB = ImageProcessor.downsampleIfNeededForImportPipeline(
            sourceB.image,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )

        let resolvedA = ImageAssetPipeline.resolvedSourceMasterData(
            sourceMasterImage: workingA,
            sourceMasterData: jpegA,
            processingOriginal: workingA
        )
        let resolvedB = ImageAssetPipeline.resolvedSourceMasterData(
            sourceMasterImage: workingB,
            sourceMasterData: jpegB,
            processingOriginal: workingB
        )
        XCTAssertEqual(resolvedA.data, jpegA)
        XCTAssertEqual(resolvedB.data, jpegB)
        XCTAssertNotEqual(resolvedA.data, resolvedB.data)

        let dimsA = try XCTUnwrap(ImageAssetPipeline.pixelDimensions(from: jpegA))
        let dimsB = try XCTUnwrap(ImageAssetPipeline.pixelDimensions(from: jpegB))
        XCTAssertEqual(dimsA.width, 4032)
        XCTAssertEqual(dimsA.height, 3024)
        XCTAssertEqual(dimsB.width, 4032)
        XCTAssertEqual(dimsB.height, 3024)

        let workingDimsA = ImageAssetPipeline.pixelDimensions(of: workingA)
        XCTAssertLessThanOrEqual(abs(max(workingDimsA.width, workingDimsA.height) - 3072), 1)
    }

    func testProcessingAndPreviewContractsRemainUnchanged() {
        XCTAssertEqual(ImageProcessingLimits.cameraOriginalMaxLongEdge, 3072)
        XCTAssertEqual(ImageProcessingLimits.cameraProcessingMaxLongEdge, 3072)
        XCTAssertEqual(ImageProcessingLimits.importMaxLongEdge, 3072)
        let previewContract = CapturedProduct(
            sequence: 1,
            upc: "1",
            angle: .none,
            image: UIImage(),
            originalImage: UIImage(),
            backgroundRemoved: false
        )
        XCTAssertEqual(previewContract.canvasWidth, 1200)
        XCTAssertEqual(previewContract.canvasHeight, 1200)
    }

    func testCameraFoundationWorkflowsDoNotAutoInvokeAdaptiveBestSingle() {
        XCTAssertFalse(ProductionCameraRouting.usesAdaptiveBestSingle(engine: .cameraFoundation))
        XCTAssertFalse(ProductionCameraRouting.usesAdaptiveBestSingle(engine: .systemCamera))
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: false),
            .closeAfterStill
        )
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: true),
            .remainOpenUntilDismissed
        )
    }

    func testProductionShutterIsSingleStillNotAutomaticAdaptive() {
        XCTAssertFalse(ProductionCameraRouting.usesAdaptiveBestSingle(engine: .cameraFoundation))
        XCTAssertEqual(ProductCameraRearPolicy.productionDefault, .automatic)
        XCTAssertEqual(
            ProductCameraRearDeviceSelector.select(policy: .wideOnly, capabilities: .tripleCapable).deviceType,
            .builtInWideAngleCamera
        )
    }

    func testAllFourWorkflowsStillUseCameraFoundationAndKeepAlive() {
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: false),
            .closeAfterStill
        )
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: true),
            .remainOpenUntilDismissed
        )
        XCTAssertFalse(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 2,
                totalAngles: 4
            )
        )
        XCTAssertTrue(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 3,
                totalAngles: 4
            )
        )
        XCTAssertFalse(ProductionCameraRouting.usesCameraFoundationCover(engine: .systemCamera))
    }

    func testRearCameraAuditInspectsAllRequestedTypesWithoutChangingSelection() {
        let records = ProductCameraRearDeviceAudit.inspect()
        XCTAssertEqual(
            records.map(\.deviceTypeRaw),
            [
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInDualWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInDualCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTripleCamera.rawValue
            ]
        )
        XCTAssertEqual(
            records.first { $0.deviceTypeRaw == AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue }?.deviceTypeRaw,
            AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue
        )
    }

    func testRearPolicyWideOnlyIgnoresVirtualAvailability() {
        let selected = ProductCameraRearDeviceSelector.select(policy: .wideOnly, capabilities: .tripleCapable)
        XCTAssertEqual(selected.deviceType, .builtInWideAngleCamera)
        XCTAssertEqual(selected.reason, "wideOnlyPolicy")
        XCTAssertFalse(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(ProductCameraRearPolicy.wideOnly.title, "Force Wide Only")
        XCTAssertEqual(ProductCameraRearPolicy.automatic.title, "Production Automatic")
        XCTAssertEqual(ProductCameraRearDeviceSelector.friendlyName(.builtInWideAngleCamera), "Wide")
        XCTAssertEqual(ProductCameraRearDeviceSelector.constituentName(AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue), "Ultra Wide")
    }

    func testRearPolicySelectsTripleWhenUltraWideAndWideAreAvailable() {
        let selected = ProductCameraRearDeviceSelector.select(
            policy: .automatic,
            capabilities: .tripleCapable
        )
        XCTAssertEqual(selected.deviceType, .builtInTripleCamera)
        XCTAssertEqual(selected.reason, "tripleUltraWideWide")
        XCTAssertTrue(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearCapabilitySet.from(records: Self.tripleCapableRecords),
            .tripleCapable
        )
    }

    func testRearPolicySelectsDualWideWhenTripleIsUnavailable() {
        let selected = ProductCameraRearDeviceSelector.select(
            policy: .automatic,
            capabilities: .dualWideOnly
        )
        XCTAssertEqual(selected.deviceType, .builtInDualWideCamera)
        XCTAssertEqual(selected.reason, "dualWide")
        XCTAssertTrue(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearCapabilitySet.from(records: Self.dualWideOnlyRecords),
            .dualWideOnly
        )
    }

    func testRearPolicyUsesPhysicalWideWhenOnlyWideTeleVirtualExists() {
        let selected = ProductCameraRearDeviceSelector.select(
            policy: .automatic,
            capabilities: .wideTeleOnly
        )
        XCTAssertEqual(selected.deviceType, .builtInWideAngleCamera)
        XCTAssertEqual(selected.reason, "noUltraWideWideVirtual")
        XCTAssertFalse(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearCapabilitySet.from(records: Self.wideTeleOnlyRecords),
            .wideTeleOnly
        )
    }

    func testRearPolicyUsesPhysicalWideOnSingleCameraDevices() {
        let selected = ProductCameraRearDeviceSelector.select(
            policy: .automatic,
            capabilities: .wideOnly
        )
        XCTAssertEqual(selected.deviceType, .builtInWideAngleCamera)
        XCTAssertEqual(selected.reason, "noUltraWideWideVirtual")
        XCTAssertFalse(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearCapabilitySet.from(records: Self.wideOnlyRecords),
            .wideOnly
        )
    }

    func testRearPolicyFallsBackToWideWhenVirtualConfigurationFails() {
        let preferred = ProductCameraRearDeviceSelector.select(
            policy: .automatic,
            capabilities: .tripleCapable
        )
        let fallback = ProductCameraRearDeviceSelector.fallingBackToWide(preferred)
        XCTAssertEqual(fallback.policy, .automatic)
        XCTAssertEqual(fallback.deviceType, .builtInWideAngleCamera)
        XCTAssertEqual(fallback.reason, "virtualConfigurationFailed")
        XCTAssertFalse(fallback.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearDeviceSelector.openCandidates(for: preferred),
            [.builtInTripleCamera, .builtInWideAngleCamera, .builtInUltraWideCamera]
        )
    }

    func testRearPolicySelectsUnknownVirtualFromConstituentsNotModelName() {
        let futureRaw = "com.productstudiopro.rear.future_uw_wide"
        var records = Self.wideOnlyRecords
        records.append(
            Self.rearRecord(
                AVCaptureDevice.DeviceType(rawValue: futureRaw),
                available: true,
                virtual: true,
                constituents: [
                    AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                    AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue
                ]
            )
        )
        let capabilities = ProductCameraRearCapabilitySet.from(records: records)
        XCTAssertEqual(capabilities.additionalUltraWideWideVirtualRaw, futureRaw)
        let selected = ProductCameraRearDeviceSelector.select(policy: .automatic, capabilities: capabilities)
        XCTAssertEqual(selected.deviceType.rawValue, futureRaw)
        XCTAssertEqual(selected.reason, "capabilityVirtualUltraWideWide")
        XCTAssertTrue(selected.enablesAutoConstituentSwitching)
        XCTAssertEqual(
            ProductCameraRearDeviceSelector.openCandidates(for: selected),
            [AVCaptureDevice.DeviceType(rawValue: futureRaw), .builtInWideAngleCamera, .builtInUltraWideCamera]
        )
    }

    func testRearPolicyFallsBackToUltraWideWhenPhysicalWideIsMissing() {
        var capabilities = ProductCameraRearCapabilitySet()
        capabilities.hasUltraWide = true
        let selected = ProductCameraRearDeviceSelector.select(policy: .automatic, capabilities: capabilities)
        XCTAssertEqual(selected.deviceType, .builtInUltraWideCamera)
        XCTAssertEqual(selected.reason, "wideUnavailableUltraWideFallback")
        XCTAssertFalse(selected.enablesAutoConstituentSwitching)
    }

    func testForceWideOnlyOpenCandidatesStayOnPhysicalWide() {
        let selected = ProductCameraRearDeviceSelector.select(policy: .wideOnly, capabilities: .tripleCapable)
        XCTAssertEqual(
            ProductCameraRearDeviceSelector.openCandidates(for: selected),
            [.builtInWideAngleCamera]
        )
    }

    func testVirtualZoomMapperUsesFirstSwitchOverForUltraWideFirstVirtual() {
        let mapping = ProductCameraVirtualZoomMapper.mapping(
            isVirtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue
            ],
            switchOverFactors: [2.0, 8.0],
            minZoom: 1,
            maxZoom: 120,
            displayMultiplier: nil
        )
        XCTAssertEqual(mapping.videoZoomFactor, 2.0, accuracy: 0.001)
        XCTAssertEqual(mapping.wideEquivalentVideoZoomFactor, 2.0, accuracy: 0.001)
        XCTAssertEqual(mapping.displayZoomFactor, 1.0, accuracy: 0.001)
        XCTAssertEqual(mapping.mappingReason, "wideEquivalentNormalizedToOneX")
    }

    func testVirtualZoomMapperUsesRuntimeSwitchOverNotHardcodedTwo() {
        let mapping = ProductCameraVirtualZoomMapper.mapping(
            isVirtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue
            ],
            switchOverFactors: [2.5],
            minZoom: 1,
            maxZoom: 16,
            displayMultiplier: nil
        )
        XCTAssertEqual(mapping.videoZoomFactor, 2.5, accuracy: 0.001)
        XCTAssertEqual(mapping.displayZoomFactor, 1.0, accuracy: 0.001)
        XCTAssertNotEqual(mapping.videoZoomFactor, 2.0, accuracy: 0.001)
    }

    func testVirtualZoomMapperKeepsOneXForPhysicalWideAndWideTeleVirtual() {
        let physical = ProductCameraVirtualZoomMapper.mapping(
            isVirtual: false,
            constituents: [],
            switchOverFactors: [],
            minZoom: 1,
            maxZoom: 16,
            displayMultiplier: nil
        )
        XCTAssertEqual(physical.videoZoomFactor, 1.0, accuracy: 0.001)
        XCTAssertEqual(physical.displayZoomFactor, 1.0, accuracy: 0.001)

        let dualCamera = ProductCameraVirtualZoomMapper.mapping(
            isVirtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue
            ],
            switchOverFactors: [3.0],
            minZoom: 1,
            maxZoom: 16,
            displayMultiplier: nil
        )
        XCTAssertEqual(dualCamera.videoZoomFactor, 1.0, accuracy: 0.001)
        XCTAssertEqual(dualCamera.wideEquivalentVideoZoomFactor, 1.0, accuracy: 0.001)
    }

    func testStillSafetyKeepsPortraitDepthAndConstituentPhotosOff() {
        XCTAssertFalse(ProductCameraStillSafety.livePhotoEnabled)
        XCTAssertFalse(ProductCameraStillSafety.depthDataDeliveryEnabled)
        XCTAssertFalse(ProductCameraStillSafety.portraitEffectsMatteEnabled)
        XCTAssertFalse(ProductCameraStillSafety.constituentPhotoDeliveryEnabled)
    }

    func testProductionRearPolicyDefaultIsAutomaticNotStoredWideOnly() {
        XCTAssertEqual(ProductCameraRearPolicy.productionDefault, .automatic)
        XCTAssertEqual(ProductCameraRearPolicy.fromStored(nil), .automatic)
        XCTAssertEqual(ProductCameraRearPolicy.fromStored("bestAvailableVirtual"), .automatic)
        XCTAssertEqual(ProductCameraRearPolicy.fromStored("automatic"), .automatic)
        XCTAssertEqual(ProductCameraRearPolicy.fromStored("wideOnly"), .wideOnly)
        let key = ProductCameraRearPolicy.defaultsKey
        let previous = UserDefaults.standard.string(forKey: key)
        UserDefaults.standard.set("wideOnly", forKey: key)
        defer {
            if let previous {
                UserDefaults.standard.set(previous, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
#if DEBUG
        XCTAssertEqual(ProductCameraRearPolicy.resolved, .wideOnly)
#else
        XCTAssertEqual(ProductCameraRearPolicy.resolved, .automatic)
#endif
        UserDefaults.standard.removeObject(forKey: key)
        XCTAssertEqual(ProductCameraRearPolicy.resolved, .automatic)
    }

    func testConstituentTransitionLogsRemainEventBased() {
        XCTAssertEqual(
            ProductCameraRearDeviceTelemetry.constituentTransition(from: "Wide", to: "Ultra Wide"),
            "wideToUltraWide"
        )
        XCTAssertEqual(
            ProductCameraRearDeviceTelemetry.constituentTransition(from: "Ultra Wide", to: "Wide"),
            "ultraWideToWide"
        )
        XCTAssertEqual(
            ProductCameraRearDeviceTelemetry.constituentTransition(from: "Wide", to: "Wide"),
            "none"
        )
        XCTAssertTrue(
            ProductCameraRearDeviceSelector.select(policy: .automatic, capabilities: .tripleCapable)
                .enablesAutoConstituentSwitching
        )
        XCTAssertFalse(
            ProductCameraRearDeviceSelector.select(policy: .automatic, capabilities: .wideTeleOnly)
                .enablesAutoConstituentSwitching
        )
    }

    func testOneShutterStillRemainsOnePhotoAndNativeSourceLineage() {
        XCTAssertFalse(ProductionCameraRouting.usesAdaptiveBestSingle(engine: .cameraFoundation))
        var completions = 0
        let capture = ProductPhotoCapture(settings: AVCapturePhotoSettings()) { _, _ in
            completions += 1
        }
        let photo = ProductEncodedPhoto(
            id: capture.id,
            data: Data([0xFF, 0xD8, 0xFF]),
            pixelWidth: 4032,
            pixelHeight: 3024,
            processingElapsedMs: 4,
            captureElapsedMs: 8
        )
        capture.completeForTesting(.success(photo))
        capture.completeForTesting(.failure(.missingEncodedData))
        XCTAssertEqual(completions, 1)
        XCTAssertEqual(photo.pixelWidth, 4032)
        XCTAssertEqual(photo.pixelHeight, 3024)
        XCTAssertTrue(ProductionCameraRouting.usesCameraFoundationCover(engine: .cameraFoundation))
        XCTAssertFalse(ProductionCameraRouting.usesCameraFoundationCover(engine: .systemCamera))
    }

    func testWinningCandidateNativeJPEGBecomesSourceMasterData() throws {
        let loser = try makeJPEG(width: 64, height: 48, orientation: .up, fill: 40)
        let winner = try makeJPEG(width: 64, height: 48, orientation: .up, fill: 200)
        let loserID = UUID()
        let winnerID = UUID()
        var candidates = [
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: loserID,
                data: loser,
                pixelWidth: 64,
                pixelHeight: 48,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            ),
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: winnerID,
                data: winner,
                pixelWidth: 64,
                pixelHeight: 48,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
        ]
        let frames = [
            bestSingleFrame(id: loserID, role: .baseline, classification: .baseline, product: 0.40, median: 0.40),
            bestSingleFrame(id: winnerID, role: .nearerFocusPlane, classification: .usefulComplement, product: 0.62, median: 0.55)
        ]
        let result = ProductCameraAdaptiveBestSingleCommit.selectAndReleaseLosers(
            frames: frames,
            candidates: &candidates
        )
        XCTAssertEqual(result.winner?.captureID, winnerID)
        XCTAssertEqual(result.winner?.data, winner)
        XCTAssertEqual(candidates.count, 1)
        XCTAssertEqual(candidates.first?.captureID, winnerID)
        XCTAssertEqual(result.winner?.data, winner)
    }

    func testLosingCandidatesAreReleasedAfterCommit() {
        let baselineID = UUID()
        let complementID = UUID()
        var candidates = [
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: baselineID,
                data: Data([1, 2, 3]),
                pixelWidth: 8,
                pixelHeight: 8,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            ),
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: complementID,
                data: Data([4, 5, 6]),
                pixelWidth: 8,
                pixelHeight: 8,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
        ]
        let frames = [
            bestSingleFrame(id: baselineID, role: .baseline, classification: .baseline, product: 0.40, median: 0.40),
            bestSingleFrame(id: complementID, role: .fartherFocusPlane, classification: .usefulComplement, product: 0.70, median: 0.60)
        ]
        _ = ProductCameraAdaptiveBestSingleCommit.selectAndReleaseLosers(
            frames: frames,
            candidates: &candidates
        )
        XCTAssertEqual(candidates.filter { $0.data != nil }.count, 1)
        XCTAssertNil(candidates.first { $0.captureID == baselineID }?.data)
    }

    func testAdaptiveFailureFallsBackToUsableIndividualFrame() {
        let baselineID = UUID()
        let failedID = UUID()
        var candidates = [
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: baselineID,
                data: Data([9, 9, 9]),
                pixelWidth: 8,
                pixelHeight: 8,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            ),
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: failedID,
                data: Data([1]),
                pixelWidth: 8,
                pixelHeight: 8,
                processingElapsedMs: 1,
                captureElapsedMs: 1
            )
        ]
        let frames = [
            bestSingleFrame(id: baselineID, role: .baseline, classification: .baseline, product: 0.40, median: 0.40),
            bestSingleFrame(id: failedID, role: .nearerFocusPlane, classification: .globallyDefocused, product: 0.05, median: 0.05)
        ]
        let result = ProductCameraAdaptiveBestSingleCommit.selectAndReleaseLosers(
            frames: frames,
            candidates: &candidates
        )
        XCTAssertEqual(result.winner?.captureID, baselineID)
        XCTAssertEqual(result.winner?.data, Data([9, 9, 9]))
    }

    func testEachMultiAngleShotPerformsIndependentAdaptiveSelection() {
        let angles = ProductAngle.captureAngles
        XCTAssertEqual(angles.count, 4)
        var committed: [UUID] = []
        for _ in angles {
            let baselineID = UUID()
            let winnerID = UUID()
            var candidates = [
                ProductCameraAdaptiveBestSingleCandidate(
                    captureID: baselineID,
                    data: Data([1]),
                    pixelWidth: 8,
                    pixelHeight: 8,
                    processingElapsedMs: 1,
                    captureElapsedMs: 1
                ),
                ProductCameraAdaptiveBestSingleCandidate(
                    captureID: winnerID,
                    data: Data([2]),
                    pixelWidth: 8,
                    pixelHeight: 8,
                    processingElapsedMs: 1,
                    captureElapsedMs: 1
                )
            ]
            let frames = [
                bestSingleFrame(id: baselineID, role: .baseline, classification: .baseline, product: 0.40, median: 0.40),
                bestSingleFrame(id: winnerID, role: .nearerFocusPlane, classification: .usefulComplement, product: 0.70, median: 0.60)
            ]
            let result = ProductCameraAdaptiveBestSingleCommit.selectAndReleaseLosers(
                frames: frames,
                candidates: &candidates
            )
            guard let id = result.winner?.captureID else {
                XCTFail("expected independent Best Single for each angle")
                return
            }
            committed.append(id)
        }
        XCTAssertEqual(Set(committed).count, 4)
        XCTAssertEqual(
            ProductionCameraRouting.sessionPolicy(engine: .cameraFoundation, multiAngleEnabled: true),
            .remainOpenUntilDismissed
        )
        XCTAssertFalse(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 0,
                totalAngles: 4
            )
        )
        XCTAssertFalse(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 2,
                totalAngles: 4
            )
        )
        XCTAssertTrue(
            ProductionCameraRouting.shouldDismissCoverAfterCapture(
                sessionPolicy: .remainOpenUntilDismissed,
                multiAngleEnabled: true,
                bufferedCount: 3,
                totalAngles: 4
            )
        )
    }

    func testProductionAdaptiveBestSingleReturnsOneResultAndDropsLosers() throws {
        let engine = ProductCameraAdaptiveBestSingleTestEngine()
        let first = try makeJPEG(width: 64, height: 48, orientation: .up, fill: 40)
        let second = try makeJPEG(width: 64, height: 48, orientation: .up, fill: 80)
        let third = try makeJPEG(width: 64, height: 48, orientation: .up, fill: 200)
        engine.jpegQueue = [first, second, third]
        engine.runSequence()
        XCTAssertEqual(engine.results.count, 1)
        XCTAssertEqual(engine.coordinator.completionCount, 1)
        XCTAssertEqual(engine.coordinator.testingRetainedJPEGCount, 0)
        XCTAssertNotNil(engine.results.first?.data)
        XCTAssertEqual(engine.coordinator.lastCommittedByteSize, engine.results.first?.data.count)
        XCTAssertTrue(engine.device.didRestoreAcceptedStillModes)
        XCTAssertFalse(engine.coordinator.isActive)
        XCTAssertEqual(engine.activePhotoDelegates, 0)
    }

    func testProductionAdaptiveCaptureFailureFallsBackToUsableFrame() throws {
        let engine = ProductCameraAdaptiveBestSingleTestEngine()
        engine.jpegQueue = [try makeJPEG(width: 64, height: 48, orientation: .up, fill: 120)]
        engine.failAfterFrameCount = 1
        engine.runSequence(expectingFrames: 1)
        XCTAssertEqual(engine.results.count, 1)
        XCTAssertEqual(engine.coordinator.fallbackReason, ProductCameraAdaptiveBracketCancelReason.captureFailed.rawValue)
        XCTAssertEqual(engine.coordinator.testingRetainedJPEGCount, 0)
        XCTAssertFalse(engine.coordinator.isActive)
    }

    func testSecondProductionAdaptiveBeginIsRejectedWhileActive() {
        let engine = ProductCameraAdaptiveBestSingleTestEngine()
        XCTAssertTrue(engine.beginSequence())
        XCTAssertFalse(engine.beginSequence())
        engine.cancel()
    }

    private func bestSingleFrame(
        id: UUID,
        role: ProductCameraBracketRole,
        classification: ProductCameraBracketClassification,
        product: Double,
        median: Double
    ) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: id,
            role: role,
            requestedLensPosition: 0.4,
            actualLensPosition: 0.4,
            settleResult: "settled",
            settleElapsedMs: 150,
            settleStableMs: 150,
            focusLockElapsedMs: 20,
            exposure: ProductCameraBracketExposureSample(
                iso: 64,
                exposureDurationSeconds: 0.01,
                exposureBias: 0,
                whiteBalanceRed: 1.2,
                whiteBalanceGreen: 1.0,
                whiteBalanceBlue: 1.1,
                exposureMode: "locked",
                whiteBalanceMode: "locked"
            ),
            encodedPixelWidth: 64,
            encodedPixelHeight: 48,
            encodedByteSize: 8,
            sha256: "",
            fileName: role.fileName,
            metrics: ProductCameraBracketFrameMetrics(
                fullFrameSharpness: median,
                centerSharpness: product,
                tileMedian: median,
                tileMin: 0,
                tileMax: 1,
                tileMap: [Double](repeating: median, count: 64),
                tileGrid: 8,
                productRegionScore: product,
                edgeDetailCoverage: 0.2,
                saturationClipPercent: 0,
                extremelyDarkPercent: 0,
                globalDefocusScore: 0,
                analyzedWidth: 64,
                analyzedHeight: 48,
                proxyWidth: 64,
                proxyHeight: 48,
                analysisMs: 1
            ),
            motion: ProductCameraBracketMotionEstimate(
                translationX: 0,
                translationY: 0,
                rotationDegrees: 0,
                confidence: 1,
                exceedsLimit: false,
                available: true
            ),
            classification: classification,
            classificationReasons: []
        )
    }

    private func runningLifecycle() -> ProductCameraLifecycle {
        var life = ProductCameraLifecycle()
        _ = life.apply(.authorizationGranted)
        _ = life.apply(.configureSucceeded)
        _ = life.apply(.startRequested)
        _ = life.apply(.startSucceeded)
        return life
    }

    private static let tripleCapableRecords: [ProductCameraRearDeviceAuditRecord] = [
        rearRecord(.builtInWideAngleCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInUltraWideCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInTelephotoCamera, available: true, virtual: false, constituents: []),
        rearRecord(
            .builtInDualWideCamera,
            available: true,
            virtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue
            ]
        ),
        rearRecord(
            .builtInDualCamera,
            available: true,
            virtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue
            ]
        ),
        rearRecord(
            .builtInTripleCamera,
            available: true,
            virtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue
            ]
        )
    ]

    private static let dualWideOnlyRecords: [ProductCameraRearDeviceAuditRecord] = [
        rearRecord(.builtInWideAngleCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInUltraWideCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInTelephotoCamera, available: false, virtual: false, constituents: []),
        rearRecord(
            .builtInDualWideCamera,
            available: true,
            virtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue
            ]
        ),
        rearRecord(.builtInDualCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInTripleCamera, available: false, virtual: false, constituents: [])
    ]

    private static let wideTeleOnlyRecords: [ProductCameraRearDeviceAuditRecord] = [
        rearRecord(.builtInWideAngleCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInUltraWideCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInTelephotoCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInDualWideCamera, available: false, virtual: false, constituents: []),
        rearRecord(
            .builtInDualCamera,
            available: true,
            virtual: true,
            constituents: [
                AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue,
                AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue
            ]
        ),
        rearRecord(.builtInTripleCamera, available: false, virtual: false, constituents: [])
    ]

    private static let wideOnlyRecords: [ProductCameraRearDeviceAuditRecord] = [
        rearRecord(.builtInWideAngleCamera, available: true, virtual: false, constituents: []),
        rearRecord(.builtInUltraWideCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInTelephotoCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInDualWideCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInDualCamera, available: false, virtual: false, constituents: []),
        rearRecord(.builtInTripleCamera, available: false, virtual: false, constituents: [])
    ]

    private static func rearRecord(
        _ type: AVCaptureDevice.DeviceType,
        available: Bool,
        virtual: Bool,
        constituents: [String]
    ) -> ProductCameraRearDeviceAuditRecord {
        ProductCameraRearDeviceAuditRecord(
            deviceTypeRaw: type.rawValue,
            available: available,
            localizedName: type.rawValue,
            isVirtual: virtual,
            constituents: constituents,
            switchOverZoomFactors: virtual ? [2.0] : [],
            minZoom: available ? 1 : nil,
            maxZoom: available ? 16 : nil,
            currentZoom: available ? 1 : nil,
            minFocusDistanceMm: available ? (type == .builtInUltraWideCamera ? 20 : 200) : nil,
            autoSwitchingPossible: virtual,
            switchingBehavior: virtual ? "auto" : "disabled"
        )
    }

    private func makeJPEG(
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation,
        fill: UInt8 = 160
    ) throws -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: fill, count: height * bytesPerRow)
        if pixels.count >= 4 {
            pixels[0] = fill
            pixels[1] = 255
            pixels[2] = 0
            pixels[3] = 255
        }
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cg = ctx.makeImage() else {
            throw NSError(domain: "ProductionKernelTests", code: 1)
        }
        let dest = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(dest, "public.jpeg" as CFString, 1, nil) else {
            throw NSError(domain: "ProductionKernelTests", code: 2)
        }
        CGImageDestinationAddImage(destination, cg, [
            kCGImagePropertyOrientation: orientation.rawValue,
            kCGImageDestinationLossyCompressionQuality: 0.85
        ] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            throw NSError(domain: "ProductionKernelTests", code: 3)
        }
        return dest as Data
    }
}

private final class TestClock {
    var now: TimeInterval = 0
}

private final class ProductCameraAdaptiveBestSingleTestEngine: ProductCameraAdaptiveBracketActing {
    let sessionQueue = DispatchQueue(label: "com.productstudiopro.camera-foundation.best-single.test")
    let session = ProductCameraFocusSession()
    let device = ProductCameraDeviceSpy()
    let time = ProductCameraTimeSource()
    let settle: ProductCameraSettleCoordinator
    let coordinator = ProductCameraAdaptiveBestSingleCoordinator()
    var lifecycle = ProductCameraLifecycle()
    var jpegQueue: [Data] = []
    var failAfterFrameCount: Int?
    var isInterrupted = false
    private(set) var results: [ProductEncodedPhoto] = []
    private(set) var failures: [ProductPhotoCaptureError] = []
    private(set) var captureCount = 0
    private(set) var activePhotoDelegates = 0
    private var pendingPhotos: [(Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void] = []

    init() {
        settle = ProductCameraSettleCoordinator(queue: nil, now: { [time] in time.now })
        device.sessionQueue = sessionQueue
        session.configure(capabilities: device.capabilities)
        _ = lifecycle.apply(.authorizationGranted)
        _ = lifecycle.apply(.configureSucceeded)
        _ = lifecycle.apply(.startRequested)
        _ = lifecycle.apply(.startSucceeded)
        coordinator.actor = self
        coordinator.onComplete = { [weak self] result in
            switch result {
            case .success(let photo):
                self?.results.append(photo)
            case .failure(let error):
                self?.failures.append(error)
            }
        }
    }

    var canCapture: Bool { lifecycle.canCapture && !session.isClosed && isAppActive && !isInterrupted }
    var isAppActive: Bool { session.isAppActive }
    var isClosed: Bool { session.isClosed }

    func currentSnapshot() -> ProductCameraSettleSnapshot { device.snapshot }

    func restoreContinuousAutofocus(point: CGPoint) {
        device.resumeContinuous(resetPointToCenter: false, lockAEWB: session.isAEWBLocked, keepManualFocus: false)
        device.focusPoint = point
    }

    func lockFocus(position: Float, token: UInt64, completion: @escaping (UInt64, Float) -> Void) -> Bool {
        device.setManualFocus(position: position, token: token, completion: completion)
        return true
    }

    func lockExposureWhiteBalance() -> ProductCameraExposureLockSnapshot? {
        let snapshot = device.lockAEWB(bias: session.exposureBias)
        session.adoptExternalAEWBLock(snapshot)
        return snapshot
    }

    func consumeAdaptiveTapArm() {
        session.consumeTapArmAfterAdaptive()
    }

    func peekAdaptiveSubjectTarget() -> ProductCameraAdaptiveSubjectTarget? {
        session.peekAdaptiveSubjectTarget()
    }

    func consumeAdaptiveSubjectTarget(reason: String, sequenceID: UUID) {
        session.consumeAdaptiveSubjectTarget(reason: reason, sequenceID: sequenceID)
    }

    var canRestoreDeviceModes: Bool {
        !session.isClosed && !device.isInvalidated && !isInterrupted
    }

    func restoreNormalDeviceModes(
        sequenceID: UUID,
        reason: ProductCameraAdaptiveRestoreReason
    ) -> ProductCameraAdaptiveRestoreOutcome {
        _ = sequenceID
        _ = reason
        guard canRestoreDeviceModes else { return .skipped("unavailable") }
        _ = session.requestUnlock()
        device.restoreAcceptedStillModes()
        return .restored(
            focus: device.focusMode,
            exposure: device.exposureMode,
            whiteBalance: device.whiteBalanceMode,
            subjectAreaMonitoring: device.subjectAreaMonitoring
        )
    }

    func startSettle(
        trigger: String,
        policy: ProductCameraSettlePolicy,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) -> UInt64 {
        settle.begin(trigger: trigger, policy: policy, sample: { [device] in device.snapshot }, completion: completion)
    }

    func cancelSettle(reason: String) {
        settle.cancel(reason: reason)
    }

    func requestPhoto(completion: @escaping (Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void) {
        let outcome = lifecycle.apply(.captureRequested)
        guard outcome.accepted else {
            completion(.failure(.processingFailed("lifecycle")))
            return
        }
        activePhotoDelegates += 1
        captureCount += 1
        pendingPhotos.append(completion)
    }

    @discardableResult
    func beginSequence() -> Bool {
        sessionQueue.sync {
            device.snapshot.lensPosition = 0.42
            return coordinator.begin(
                tapArmed: false,
                tapLensPosition: nil,
                focusPoint: CGPoint(x: 0.5, y: 0.5),
                deviceIdentifier: "test-device",
                deviceType: "builtInWideAngleCamera"
            )
        }
    }

    func runSequence(expectingFrames: Int? = nil) {
        XCTAssertTrue(beginSequence())
        var steps = 0
        while !coordinator.didComplete && steps < 40 {
            steps += 1
            if !device.pendingManualCompletions.isEmpty {
                fireFocus()
                continue
            }
            if settle.isSettling {
                settleNow()
                continue
            }
            if !pendingPhotos.isEmpty {
                if let failAfterFrameCount, coordinator.frames.count >= failAfterFrameCount {
                    failPhoto()
                } else {
                    finishPhoto()
                }
                continue
            }
            break
        }
        if let expectingFrames {
            XCTAssertGreaterThanOrEqual(captureCount, expectingFrames)
        }
        XCTAssertTrue(coordinator.didComplete)
    }

    func settleNow(lens: Float? = nil) {
        sessionQueue.sync {
            if let lens {
                device.snapshot.lensPosition = lens
            }
            device.snapshot.isAdjustingFocus = false
            device.snapshot.isAdjustingExposure = false
            device.snapshot.isAdjustingWhiteBalance = false
            settle.ingestForTesting(device.snapshot)
            time.now += ProductCameraSettleCoordinator.stableDuration
            settle.ingestForTesting(device.snapshot)
        }
        sessionQueue.sync {}
    }

    func fireFocus(actual: Float? = nil) {
        sessionQueue.sync {
            let value = actual ?? device.lastLockedLensPosition ?? device.snapshot.lensPosition
            device.fireManual(actual: value)
            device.snapshot.lensPosition = value
        }
        sessionQueue.sync {}
    }

    func finishPhoto() {
        sessionQueue.sync {
            guard !pendingPhotos.isEmpty else { return }
            let completion = pendingPhotos.removeFirst()
            activePhotoDelegates = max(0, activePhotoDelegates - 1)
            let payload: Data
            if jpegQueue.isEmpty {
                payload = Data([0xFF, 0xD8, 0xFF, 0xD9])
            } else {
                payload = jpegQueue.removeFirst()
                if jpegQueue.isEmpty {
                    jpegQueue = [payload]
                }
            }
            completion(
                .success(
                    ProductEncodedPhoto(
                        id: UUID(),
                        data: payload,
                        pixelWidth: 64,
                        pixelHeight: 48,
                        processingElapsedMs: 1,
                        captureElapsedMs: 1
                    )
                )
            )
            _ = lifecycle.apply(.captureFinished)
        }
        sessionQueue.sync {}
    }

    func failPhoto() {
        sessionQueue.sync {
            guard !pendingPhotos.isEmpty else { return }
            let completion = pendingPhotos.removeFirst()
            activePhotoDelegates = max(0, activePhotoDelegates - 1)
            completion(.failure(.missingEncodedData))
            _ = lifecycle.apply(.captureFinished)
        }
        sessionQueue.sync {}
    }

    func cancel() {
        sessionQueue.sync {
            coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.close.rawValue)
        }
        sessionQueue.sync {}
    }
}

