import AVFoundation
import Foundation

struct ProductEncodedPhoto: Equatable, Sendable {
    var id: UUID
    var data: Data
    var pixelWidth: Int
    var pixelHeight: Int
    var processingElapsedMs: Int
    var captureElapsedMs: Int
    var diagnostics: ProductCameraCaptureDiagnostics? = nil
}

enum ProductPhotoCaptureError: Error, Equatable {
    case processingFailed(String)
    case missingEncodedData
}

/// One still-capture delegate. Never reused. Strongly retained until `didFinishCaptureFor`.
final class ProductPhotoCapture: NSObject, AVCapturePhotoCaptureDelegate {
    let id: UUID
    let settings: AVCapturePhotoSettings
    private let startedAt: CFAbsoluteTime
    private var encoded: Data?
    private var pixelWidth = 0
    private var pixelHeight = 0
    private var processingElapsedMs = 0
    private var didComplete = false
    private let lock = NSLock()
    private let onFinished: (UUID, Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void

    init(
        settings: AVCapturePhotoSettings,
        onFinished: @escaping (UUID, Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void
    ) {
        self.id = UUID()
        self.settings = settings
        self.startedAt = CFAbsoluteTimeGetCurrent()
        self.onFinished = onFinished
        super.init()
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishProcessingPhoto photo: AVCapturePhoto,
        error: Error?
    ) {
        processingElapsedMs = elapsedMs()
        if let error {
            complete(.failure(.processingFailed(error.localizedDescription)))
            return
        }
        guard let data = photo.fileDataRepresentation() else {
            complete(.failure(.missingEncodedData))
            return
        }
        encoded = data
        if let info = ProductCameraFoundationImageIO.encodedInfo(from: data) {
            pixelWidth = info.pixelWidth
            pixelHeight = info.pixelHeight
        }
        ProductCameraFoundationTelemetry.log(
            "PHOTO_PROCESSING_FINISHED",
            "id=\(id.uuidString) bytes=\(data.count) encodedPixels=\(pixelWidth)x\(pixelHeight)"
        )
        ProductCameraFoundationTelemetry.logPerf(
            "PHOTO_PROCESSING_FINISHED",
            elapsedMs: processingElapsedMs,
            "id=\(id.uuidString)"
        )
    }

    func photoOutput(
        _ output: AVCapturePhotoOutput,
        didFinishCaptureFor resolvedSettings: AVCaptureResolvedPhotoSettings,
        error: Error?
    ) {
        if let error {
            complete(.failure(.processingFailed(error.localizedDescription)))
            return
        }
        guard let encoded else {
            complete(.failure(.missingEncodedData))
            return
        }
        let data = encoded
        self.encoded = nil
        complete(
            .success(
                ProductEncodedPhoto(
                    id: id,
                    data: data,
                    pixelWidth: pixelWidth,
                    pixelHeight: pixelHeight,
                    processingElapsedMs: processingElapsedMs,
                    captureElapsedMs: elapsedMs()
                )
            )
        )
    }

    /// Test seam: complete exactly once; later calls are stale and ignored.
    func completeForTesting(_ result: Result<ProductEncodedPhoto, ProductPhotoCaptureError>) {
        complete(result)
    }

    var hasCompleted: Bool {
        lock.lock()
        defer { lock.unlock() }
        return didComplete
    }

    private func complete(_ result: Result<ProductEncodedPhoto, ProductPhotoCaptureError>) {
        lock.lock()
        if didComplete {
            lock.unlock()
            ProductCameraFoundationTelemetry.log(
                "PHOTO_CAPTURE_FINISHED",
                "id=\(id.uuidString) stale=true"
            )
            return
        }
        didComplete = true
        lock.unlock()

        if case .success(let photo) = result {
            ProductCameraFoundationTelemetry.log(
                "PHOTO_CAPTURE_FINISHED",
                "id=\(photo.id.uuidString) elapsedMs=\(photo.captureElapsedMs)"
            )
        }
        onFinished(id, result)
    }

    private func elapsedMs() -> Int {
        Int(((CFAbsoluteTimeGetCurrent() - startedAt) * 1000).rounded())
    }
}
