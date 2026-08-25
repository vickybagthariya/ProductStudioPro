import SwiftUI
import UIKit

/// Production Camera Foundation camera. Reuses the shared kernel for Single, Batch, and Multi-Angle.
struct ProductCameraCaptureView: View {
    var vibrateOnShutter: Bool = true
    var beepOnShutter: Bool = false
    var sessionPolicy: ProductCameraSessionPolicy = .closeAfterStill
    var contextCaption: String? = nil
    let onCapture: (UIImage, Data) -> Void
    let onCancel: () -> Void

    @StateObject private var controller = ProductCameraSingleCaptureController()

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                ProductCameraPreviewView(
                    session: controller.previewSession,
                    attach: { layer in
                        controller.attachPreview(layer)
                    },
                    onTap: { layerPoint, devicePoint, viewSize in
                        controller.applyTap(
                            layerPoint: layerPoint,
                            devicePoint: devicePoint,
                            viewSize: viewSize
                        )
                    }
                )
                .ignoresSafeArea()

                if let point = controller.focusReticle {
                    focusReticle(at: point, in: geo.size)
                }

                VStack {
                    topChrome(topInset: geo.safeAreaInsets.top)
                    Spacer()
                    if let error = controller.userError {
                        Text(error)
                            .font(PSDesignTypography.caption)
                            .foregroundStyle(Color.white)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, PSDesignSpacing.lg)
                            .padding(.vertical, PSDesignSpacing.sm)
                            .background(.black.opacity(0.45), in: Capsule())
                            .padding(.bottom, PSDesignSpacing.sm)
                    } else {
                        Group {
                            if let contextCaption, !contextCaption.isEmpty {
                                VStack(spacing: 4) {
                                    Text(contextCaption)
                                        .font(PSDesignTypography.caption.weight(.semibold))
                                        .foregroundStyle(Color.white)
                                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                                    Text(controller.statusText)
                                        .font(PSDesignTypography.caption)
                                        .foregroundStyle(Color.white.opacity(0.88))
                                        .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                                }
                            } else {
                                Text(controller.statusText)
                                    .font(PSDesignTypography.caption)
                                    .foregroundStyle(Color.white.opacity(0.88))
                                    .shadow(color: .black.opacity(0.45), radius: 4, y: 1)
                            }
                        }
                        .padding(.bottom, PSDesignSpacing.sm)
                    }
                    shutterButton
                        .padding(.bottom, max(geo.safeAreaInsets.bottom, 16) + 12)
                }
            }
        }
        .statusBarHidden(true)
        .onAppear {
            controller.configure(
                onCapture: { image, encodedData in
                    Feedback.photoUseConfirmed(vibrate: vibrateOnShutter, beep: beepOnShutter)
                    onCapture(image, encodedData)
                },
                onCancel: onCancel,
                sessionPolicy: sessionPolicy
            )
            controller.open()
        }
        .onDisappear {
            Task { await controller.closeIfNeeded() }
        }
    }

    private func topChrome(topInset: CGFloat) -> some View {
        HStack {
            Button(action: { controller.cancel() }) {
                Text("Cancel")
                    .font(PSDesignTypography.callout.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .frame(minWidth: 72, minHeight: 44)
                    .padding(.horizontal, 16)
                    .background(.black.opacity(0.38), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Cancel")
            Spacer()
            #if DEBUG
            if !controller.rearDeviceSummary.isEmpty {
                Text(controller.rearDeviceSummary)
                    .font(PSDesignTypography.caption.weight(.semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .background(.black.opacity(0.38), in: Capsule())
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            #endif
        }
        .padding(.horizontal, PSDesignSpacing.md)
        .padding(.top, Self.resolvedTopSafePadding(geometryTop: topInset))
    }

    /// `fullScreenCover` + `.ignoresSafeArea()` zeros SwiftUI insets. Fall back to the window.
    static func resolvedTopSafePadding(geometryTop: CGFloat) -> CGFloat {
        max(geometryTop, windowTopSafeInset) + 10
    }

    private static var windowTopSafeInset: CGFloat {
        guard
            let scene = UIApplication.shared.connectedScenes
                .compactMap({ $0 as? UIWindowScene })
                .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
            let window = scene.windows.first(where: { $0.isKeyWindow && !$0.isHidden })
                ?? scene.windows.first(where: { !$0.isHidden })
        else { return 54 }
        return window.safeAreaInsets.top
    }

    private var shutterButton: some View {
        Button {
            controller.capture()
        } label: {
            ZStack {
                Circle()
                    .stroke(Color.white, lineWidth: 4)
                    .frame(width: 76, height: 76)
                Circle()
                    .fill(controller.isCapturing ? Color.white.opacity(0.45) : Color.white)
                    .frame(width: 62, height: 62)
            }
        }
        .disabled(!controller.canCapture)
        .accessibilityLabel("Capture Photo")
        .accessibilityHint("Takes one product photo")
    }

    private func focusReticle(at normalized: CGPoint, in size: CGSize) -> some View {
        let point = CGPoint(x: normalized.x * size.width, y: normalized.y * size.height)
        return RoundedRectangle(cornerRadius: 6, style: .continuous)
            .stroke(Color.yellow, lineWidth: 2)
            .frame(width: 72, height: 72)
            .position(point)
            .allowsHitTesting(false)
    }
}
