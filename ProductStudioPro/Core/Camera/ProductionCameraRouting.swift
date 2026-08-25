import Foundation

/// How long a production Camera Foundation presentation owns `AVCaptureSession`.
enum ProductCameraSessionPolicy: Equatable {
    /// Accepted Single Capture: one still, then close. Also used for Standard Batch
    /// because identification (scanner / name) requires dismissing the camera cover.
    case closeAfterStill
    /// Multi-Angle: keep the same session across successive angle stills until
    /// the set is complete, the user cancels, or the cover is dismissed.
    case remainOpenUntilDismissed
}

/// Shared transport routing for production capture. Workflow semantics stay in `CaptureFlowView`.
enum ProductionCameraRouting {
    static func usesCameraFoundation(engine: CameraEnginePreference) -> Bool {
        engine == .cameraFoundation
    }

    /// Standard Single, Standard Batch, Multi-Angle Single, and Multi-Angle Batch
    /// all use Camera Foundation when that engine is selected.
    static func usesCameraFoundationCover(engine: CameraEnginePreference) -> Bool {
        usesCameraFoundation(engine: engine)
    }

    /// Automatic Adaptive Best-Single is parked. Ordinary production shutter is
    /// one `AVCapturePhoto`. The coordinator remains available for a later
    /// explicit or depth-triggered feature.
    static func usesAdaptiveBestSingle(engine: CameraEnginePreference) -> Bool {
        _ = engine
        return false
    }

    static func sessionPolicy(
        engine: CameraEnginePreference,
        multiAngleEnabled: Bool
    ) -> ProductCameraSessionPolicy {
        guard usesCameraFoundation(engine: engine), multiAngleEnabled else {
            return .closeAfterStill
        }
        return .remainOpenUntilDismissed
    }

    /// Dismiss the camera cover after this still so identification can run.
    /// Multi-Angle keep-alive stays up until the last remaining angle is captured.
    static func shouldDismissCoverAfterCapture(
        sessionPolicy: ProductCameraSessionPolicy,
        multiAngleEnabled: Bool,
        bufferedCount: Int,
        totalAngles: Int
    ) -> Bool {
        switch sessionPolicy {
        case .closeAfterStill:
            return true
        case .remainOpenUntilDismissed:
            guard multiAngleEnabled else { return true }
            return bufferedCount + 1 >= max(totalAngles, 1)
        }
    }

    static func assignedAngle(
        multiAngleEnabled: Bool,
        angleIndex: Int,
        activeAngles: [ProductAngle]
    ) -> ProductAngle {
        guard multiAngleEnabled, !activeAngles.isEmpty else { return .none }
        return activeAngles[min(max(angleIndex, 0), activeAngles.count - 1)]
    }
}
