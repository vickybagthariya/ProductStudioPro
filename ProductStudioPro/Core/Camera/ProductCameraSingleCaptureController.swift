import AVFoundation
import Combine
import Foundation
import UIKit

/// Production Camera Foundation owner. One shutter is one native `AVCapturePhoto`.
/// Single/Batch close after that still; Multi-Angle keeps the same
/// `ProductCaptureService` across successive angles.
@MainActor
final class ProductCameraSingleCaptureController: ObservableObject {
    @Published private(set) var previewSession: AVCaptureSession?
    @Published private(set) var statusText = "Starting camera…"
    @Published private(set) var authorization: AVAuthorizationStatus = .notDetermined
    @Published private(set) var focusReticle: CGPoint?
    @Published private(set) var isCapturing = false
    @Published private(set) var userError: String?
    @Published private(set) var rearDeviceSummary = ""

    private(set) var sessionPolicy: ProductCameraSessionPolicy = .closeAfterStill
    private var service: ProductCaptureService?
    private var didFinish = false
    private var isClosing = false
    private var shutterRequestedAt: CFAbsoluteTime?
    private var openedAt: CFAbsoluteTime?
    private var onCapture: ((UIImage, Data) -> Void)?
    private var onCancel: (() -> Void)?
    private var reticleHideWork: DispatchWorkItem?

    var canCapture: Bool {
        previewSession != nil && !isCapturing && !isClosing && userError == nil
    }

    func configure(
        onCapture: @escaping (UIImage, Data) -> Void,
        onCancel: @escaping () -> Void,
        sessionPolicy: ProductCameraSessionPolicy = .closeAfterStill
    ) {
        self.onCapture = onCapture
        self.onCancel = onCancel
        self.sessionPolicy = sessionPolicy
    }

    func open() {
        guard service == nil else { return }
        openedAt = CFAbsoluteTimeGetCurrent()
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_BEFORE_CAMERA")
        ProductCameraFoundationTelemetry.log("PRODUCTION_SESSION_START_BEGIN")
        let next = ProductCaptureService(observer: self)
        service = next
        next.start()
    }

    func capture() {
        guard canCapture else { return }
        isCapturing = true
        shutterRequestedAt = CFAbsoluteTimeGetCurrent()
        ProductCameraFoundationTelemetry.log("PRODUCTION_SHUTTER_REQUEST")
        ProductCameraFoundationTelemetry.log(
            "PRODUCTION_SHUTTER_SINGLE_STILL",
            "policy=\(ProductCameraRearPolicy.resolved.rawValue)"
        )
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_BEFORE_CAPTURE")
        service?.captureStill()
    }

    func applyTap(layerPoint: CGPoint, devicePoint: CGPoint, viewSize: CGSize) {
        guard !isCapturing, !isClosing else { return }
        ProductCameraFoundationTelemetry.log(
            "PRODUCTION_TAP_FOCUS",
            "layer=\(ProductCameraFocusMath.formatPoint(layerPoint)) device=\(ProductCameraFocusMath.formatPoint(devicePoint))"
        )
        service?.applyTap(layerPoint: layerPoint, devicePoint: devicePoint, viewSize: viewSize)
    }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        service?.attachPreviewLayer(layer)
    }

    func cancel() {
        Task { await finish(cancelled: true, image: nil, encodedData: nil) }
    }

    func closeIfNeeded() async {
        guard !didFinish else { return }
        didFinish = true
        isClosing = true
        await stopSession()
        onCapture = nil
        onCancel = nil
    }

    private func stopSession() async {
        let closeStarted = CFAbsoluteTimeGetCurrent()
        if let service {
            await service.stop { [weak self] in
                self?.previewSession = nil
            }
            self.service = nil
        }
        let closeMs = Int(((CFAbsoluteTimeGetCurrent() - closeStarted) * 1000).rounded())
        ProductCameraFoundationTelemetry.logPerf("PRODUCTION_CAMERA_CLOSE", elapsedMs: closeMs)
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_AFTER_CAMERA_CLOSE")
    }

    private func finish(cancelled: Bool, image: UIImage?, encodedData: Data?) async {
        guard !didFinish else { return }
        didFinish = true
        isClosing = true
        await stopSession()
        if cancelled || image == nil || encodedData == nil {
            onCancel?()
        } else if let image, let encodedData {
            ProductCameraFoundationTelemetry.logMemory("PRODUCTION_AFTER_HANDOFF")
            onCapture?(image, encodedData)
        }
        onCapture = nil
        onCancel = nil
    }

    private func handOffStillAndRemainOpen(image: UIImage, encodedData: Data) {
        ProductCameraFoundationTelemetry.log("PRODUCTION_STILL_KEEPALIVE")
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_AFTER_HANDOFF")
        isCapturing = false
        shutterRequestedAt = nil
        statusText = "Tap the product to focus"
        onCapture?(image, encodedData)
    }
}

extension ProductCameraSingleCaptureController: ProductCaptureServiceObserving {
    func captureServiceDidTransition(_ outcome: ProductCameraLifecycleOutcome) {
        if outcome.to == .failed {
            userError = "Camera could not start. Open Settings if access is off, then try again."
            statusText = "Camera unavailable"
        }
    }

    func captureServiceDidUpdateAuthorization(_ status: AVAuthorizationStatus) {
        authorization = status
        switch status {
        case .denied, .restricted:
            userError = "Camera access is off. Enable it in Settings to capture."
            statusText = "Camera access needed"
        default:
            break
        }
    }

    func captureServiceDidBecomePreviewReady(_ session: AVCaptureSession) {
        previewSession = session
        if let openedAt {
            let elapsed = Int(((CFAbsoluteTimeGetCurrent() - openedAt) * 1000).rounded())
            ProductCameraFoundationTelemetry.logPerf("PRODUCTION_SESSION_START_END", elapsedMs: elapsed)
        }
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_CAMERA_OPEN")
        statusText = "Tap the product to focus"
        userError = nil
    }

    func captureServiceDidProduceEncodedPhoto(_ photo: ProductEncodedPhoto) {
        let processingMs = photo.processingElapsedMs
        ProductCameraFoundationTelemetry.logPerf("PRODUCTION_PHOTO_PROCESSING", elapsedMs: processingMs)
        if let shutterRequestedAt {
            let elapsed = Int(((CFAbsoluteTimeGetCurrent() - shutterRequestedAt) * 1000).rounded())
            ProductCameraFoundationTelemetry.logPerf("PRODUCTION_CAPTURE_COMPLETE", elapsedMs: elapsed)
        }
        ProductCameraFoundationTelemetry.log(
            "PRODUCTION_ENCODED_PHOTO",
            "pixels=\(photo.pixelWidth)x\(photo.pixelHeight) bytes=\(photo.data.count) policy=\(ProductCameraRearPolicy.resolved.rawValue)"
        )
        ProductCameraFoundationTelemetry.logMemory("PRODUCTION_AFTER_CAPTURE")
        guard let source = ProductCameraFoundationImageIO.sourceImageContract(from: photo.data) else {
            isCapturing = false
            userError = "Capture failed. Try again."
            statusText = "Capture failed"
            return
        }
        let encodedData = photo.data
        switch sessionPolicy {
        case .closeAfterStill:
            Task { await finish(cancelled: false, image: source.image, encodedData: encodedData) }
        case .remainOpenUntilDismissed:
            handOffStillAndRemainOpen(image: source.image, encodedData: encodedData)
        }
    }

    func captureServiceDidUpdateStatus(_ text: String) {
        if !isCapturing || text == "Capturing…" || text.hasPrefix("Captured") || text.hasPrefix("Settling") || text.hasPrefix("Focusing") {
            statusText = text
        }
    }

    func captureServiceDidFailStill(_ message: String) {
        guard !didFinish else { return }
        isCapturing = false
        shutterRequestedAt = nil
        userError = "Capture failed. Try again."
        statusText = "Capture failed"
        ProductCameraFoundationTelemetry.log("PRODUCTION_ADAPTIVE_FAILED", "reason=\(message)")
    }

    func captureServiceDidUpdateRearDeviceSummary(_ text: String) {
        rearDeviceSummary = text
    }

    func captureServiceDidShowFocusReticle(normalizedPoint: CGPoint) {
        focusReticle = normalizedPoint
        reticleHideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.focusReticle = nil
        }
        reticleHideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }
}
