#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

/// Thin preview host. Does not configure, start, stop, or detach the session.
/// `ProductCaptureService` is the sole owner of `previewLayer.session = nil`.
final class ProductCameraPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateOrientation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer.frame = bounds
        updateOrientation()
    }

    func updateOrientation() {
        guard let connection = previewLayer.connection else { return }
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        let angle = rotationAngle(from: orientation)
        if connection.isVideoRotationAngleSupported(angle) {
            connection.videoRotationAngle = angle
        }
    }

    private func rotationAngle(from interface: UIInterfaceOrientation) -> CGFloat {
        switch interface {
        case .landscapeLeft: return 0
        case .landscapeRight: return 180
        case .portraitUpsideDown: return 270
        default: return 90
        }
    }
}

struct ProductCameraPreviewView: UIViewRepresentable {
    var session: AVCaptureSession?
    var attach: ((AVCaptureVideoPreviewLayer) -> Void)?
    var onTap: ((CGPoint, CGPoint, CGSize) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onTap: onTap)
    }

    func makeUIView(context: Context) -> ProductCameraPreviewUIView {
        let view = ProductCameraPreviewUIView()
        view.backgroundColor = .black
        view.previewLayer.videoGravity = .resizeAspectFill
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        context.coordinator.view = view
        if session != nil {
            attach?(view.previewLayer)
        }
        return view
    }

    func updateUIView(_ uiView: ProductCameraPreviewUIView, context: Context) {
        context.coordinator.onTap = onTap
        context.coordinator.view = uiView
        if session != nil, uiView.previewLayer.session == nil {
            attach?(uiView.previewLayer)
        }
        uiView.updateOrientation()
    }

    static func dismantleUIView(_ uiView: ProductCameraPreviewUIView, coordinator: Coordinator) {
        coordinator.view = nil
        _ = uiView
    }

    final class Coordinator: NSObject {
        var onTap: ((CGPoint, CGPoint, CGSize) -> Void)?
        weak var view: ProductCameraPreviewUIView?

        init(onTap: ((CGPoint, CGPoint, CGSize) -> Void)?) {
            self.onTap = onTap
        }

        @objc func handleTap(_ gesture: UITapGestureRecognizer) {
            guard let view else { return }
            let layerPoint = gesture.location(in: view)
            let devicePoint = view.previewLayer.captureDevicePointConverted(fromLayerPoint: layerPoint)
            onTap?(layerPoint, devicePoint, view.bounds.size)
        }
    }
}
#endif
