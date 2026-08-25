import AVFoundation
import CoreMedia
import Foundation
import UIKit

enum ProductCameraLabFocusMode: String, Equatable, Sendable {
    case auto
    case tap
    case manual
    case adaptive
}

enum ProductCameraCaptureMode: String, Equatable, Sendable {
    case auto
    case tap
    case nearerManualPlane
    case middleManualPlane
    case fartherManualPlane
    case manual
    case adaptive

    static let checklistModes: [ProductCameraCaptureMode] = [
        .auto, .tap, .nearerManualPlane, .middleManualPlane, .fartherManualPlane
    ]

    /// Segmented-control title. Manual planes display Near · Mid · Far.
    var segmentedTitle: String {
        switch self {
        case .auto: return "Auto"
        case .tap: return "Tap"
        case .nearerManualPlane: return "Near"
        case .middleManualPlane: return "Mid"
        case .fartherManualPlane: return "Far"
        case .manual: return "Manual"
        case .adaptive: return "Adaptive"
        }
    }

    var compactTitle: String { segmentedTitle }

    var checklistTitle: String { segmentedTitle }

    var missingChecklistTitle: String {
        switch self {
        case .middleManualPlane: return "Middle"
        default: return segmentedTitle
        }
    }

    var planeItemLabel: String {
        switch self {
        case .auto: return "Auto"
        case .tap: return "Tap"
        case .nearerManualPlane: return "Near"
        case .middleManualPlane: return "Middle"
        case .fartherManualPlane: return "Far"
        case .manual: return "Manual"
        case .adaptive: return "Adaptive"
        }
    }

    var shareChecklistKey: String? {
        switch self {
        case .auto: return "auto"
        case .tap: return "tap"
        case .nearerManualPlane: return "near"
        case .middleManualPlane: return "middle"
        case .fartherManualPlane: return "far"
        case .manual, .adaptive: return nil
        }
    }

    static func fromStored(_ raw: String) -> ProductCameraCaptureMode? {
        ProductCameraFocusMath.migrateStoredCaptureMode(
            stored: raw,
            requestedLensPosition: nil,
            actualLensPosition: nil
        ).canonicalMode
    }
}

/// Recorded when DEBUG test-set JSON used the reversed Gate 2 Far/Near names.
enum ProductCameraLegacyFocusSemantics: String, Equatable, Sendable, Codable {
    /// Old `manualFar` / `far` at ~0.15 was nearer focus, labeled Far.
    case mislabeledNearerFocus
    /// Old `manualNear` / `near` at ~0.85 was farther focus, labeled Near.
    case mislabeledFartherFocus
    /// Old `manualMiddle` name only; 0.50 was already middle.
    case renamedMiddleManualPlane
}

struct ProductCameraStoredCaptureModeMigration: Equatable, Sendable {
    var canonicalMode: ProductCameraCaptureMode? = nil
    var legacyCaptureMode: String? = nil
    var legacyFocusSemantics: ProductCameraLegacyFocusSemantics? = nil
}

enum ProductCameraSettleResult: String, Equatable, Sendable {
    case settled
    case timeout
    case cancelled
}

enum ProductCameraSettlePurpose: String, Equatable {
    case shutter
    case tap
    case adaptiveTarget
    case lock
}

enum ProductCameraManualFocusResult: String, Equatable {
    case completed
    case timeout
    case cancelled
    case unavailable
}

/// Diagnostic locked-focus presets. `AVCaptureDevice.lensPosition` is 0.0 at the
/// shortest focusing distance (nearer) and increases toward the farthest supported position.
enum ProductCameraManualFocusPreset: String, Equatable {
    case nearerManualPlane
    case middleManualPlane
    case fartherManualPlane
    case custom

    /// Near 0.15, Mid 0.50, Far 0.85.
    var lensPosition: Float {
        switch self {
        case .nearerManualPlane: return 0.15
        case .middleManualPlane: return 0.50
        case .fartherManualPlane: return 0.85
        case .custom: return 0.50
        }
    }

    var captureMode: ProductCameraCaptureMode {
        switch self {
        case .nearerManualPlane: return .nearerManualPlane
        case .middleManualPlane: return .middleManualPlane
        case .fartherManualPlane: return .fartherManualPlane
        case .custom: return .manual
        }
    }

    var segmentedTitle: String { captureMode.segmentedTitle }

    var displayTitle: String {
        switch self {
        case .nearerManualPlane: return "Near"
        case .middleManualPlane: return "Middle"
        case .fartherManualPlane: return "Far"
        case .custom: return "Manual"
        }
    }

    static let diagnosticPlanes: [ProductCameraManualFocusPreset] = [
        .nearerManualPlane, .middleManualPlane, .fartherManualPlane
    ]
}

enum ProductCameraSettlePolicy: Equatable {
    /// Focus and exposure must be stable. White balance is observed, not blocking.
    case still
    /// Focus, exposure, and white balance are all required when possible.
    case lock
}

struct ProductCameraSettleSnapshot: Equatable, Sendable {
    var isAdjustingFocus: Bool
    var isAdjustingExposure: Bool
    var isAdjustingWhiteBalance: Bool
    var lensPosition: Float
    var iso: Float
    var exposureDurationSeconds: Double
    var exposureTargetOffset: Float?
    var exposureBias: Float
    var focusMode: String
    var exposureMode: String = "continuousAutoExposure"
    var whiteBalanceMode: String = "continuousAutoWhiteBalance"
    var whiteBalanceRed: Float = 1
    var whiteBalanceGreen: Float = 1
    var whiteBalanceBlue: Float = 1

    var isFullySettled: Bool {
        !isAdjustingFocus && !isAdjustingExposure && !isAdjustingWhiteBalance
    }

    var focusExposureReady: Bool {
        !isAdjustingFocus && !isAdjustingExposure
    }

    var whiteBalanceReady: Bool { !isAdjustingWhiteBalance }

    var exposureMs: Double { exposureDurationSeconds * 1000 }

    static let unknown = ProductCameraSettleSnapshot(
        isAdjustingFocus: false,
        isAdjustingExposure: false,
        isAdjustingWhiteBalance: false,
        lensPosition: 0,
        iso: 0,
        exposureDurationSeconds: 0,
        exposureTargetOffset: nil,
        exposureBias: 0,
        focusMode: "unknown",
        exposureMode: "unknown",
        whiteBalanceMode: "unknown"
    )
}

struct ProductCameraSettleOutcome: Equatable {
    var result: ProductCameraSettleResult
    var snapshot: ProductCameraSettleSnapshot
    var elapsedMs: Int
    var stableMs: Int
    var token: UInt64
    var wbReady: Bool
    var focusExposureReady: Bool
}

struct ProductCameraExposureLockSnapshot: Equatable {
    let iso: Float
    let exposureDurationSeconds: Double
    let whiteBalanceGains: AVCaptureDevice.WhiteBalanceGains
    let exposureBias: Float

    static func == (lhs: ProductCameraExposureLockSnapshot, rhs: ProductCameraExposureLockSnapshot) -> Bool {
        lhs.iso == rhs.iso
            && lhs.exposureDurationSeconds == rhs.exposureDurationSeconds
            && lhs.whiteBalanceGains.redGain == rhs.whiteBalanceGains.redGain
            && lhs.whiteBalanceGains.greenGain == rhs.whiteBalanceGains.greenGain
            && lhs.whiteBalanceGains.blueGain == rhs.whiteBalanceGains.blueGain
            && lhs.exposureBias == rhs.exposureBias
    }
}

struct ProductCameraDeviceCapabilities: Equatable {
    var deviceName: String
    var focusModes: [String]
    var exposureModes: [String]
    var whiteBalanceModes: [String]
    var focusPointOfInterestSupported: Bool
    var exposurePointOfInterestSupported: Bool
    var smoothAutoFocusSupported: Bool
    var minExposureBias: Float
    var maxExposureBias: Float
    var minISO: Float
    var maxISO: Float
    var minExposureDurationSeconds: Double
    var maxExposureDurationSeconds: Double
    var lockingFocusWithCustomLensPositionSupported: Bool
    var lockingWhiteBalanceWithCustomDeviceGainsSupported: Bool
    var maxWhiteBalanceGain: Float

    var supportsContinuousFocus: Bool { focusModes.contains("continuous") }
    var supportsAutoFocus: Bool { focusModes.contains("auto") }
    var supportsLockedFocus: Bool { focusModes.contains("locked") && lockingFocusWithCustomLensPositionSupported }
    var supportsContinuousExposure: Bool { exposureModes.contains("continuous") }
    var supportsAutoExpose: Bool { exposureModes.contains("auto") }
    var supportsLockedExposure: Bool { exposureModes.contains("locked") }
    var supportsContinuousWhiteBalance: Bool { whiteBalanceModes.contains("continuous") }
    var supportsLockedWhiteBalance: Bool { whiteBalanceModes.contains("locked") }

    var telemetryFields: String {
        "device=\(deviceName) focusModes=[\(focusModes.joined(separator: ","))] exposureModes=[\(exposureModes.joined(separator: ","))] whiteBalanceModes=[\(whiteBalanceModes.joined(separator: ","))] focusPoint=\(focusPointOfInterestSupported) exposurePoint=\(exposurePointOfInterestSupported) smoothAF=\(smoothAutoFocusSupported) minExposureBias=\(Self.format(minExposureBias)) maxExposureBias=\(Self.format(maxExposureBias)) minISO=\(Self.format(minISO)) maxISO=\(Self.format(maxISO)) minExposureDuration=\(Self.formatDuration(minExposureDurationSeconds)) maxExposureDuration=\(Self.formatDuration(maxExposureDurationSeconds))"
    }

    static func audit(device: AVCaptureDevice) -> ProductCameraDeviceCapabilities {
        var focus: [String] = []
        if device.isFocusModeSupported(.continuousAutoFocus) { focus.append("continuous") }
        if device.isFocusModeSupported(.autoFocus) { focus.append("auto") }
        if device.isFocusModeSupported(.locked) { focus.append("locked") }
        var exposure: [String] = []
        if device.isExposureModeSupported(.continuousAutoExposure) { exposure.append("continuous") }
        if device.isExposureModeSupported(.autoExpose) { exposure.append("auto") }
        if device.isExposureModeSupported(.locked) { exposure.append("locked") }
        if device.isExposureModeSupported(.custom) { exposure.append("custom") }
        var whiteBalance: [String] = []
        if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) { whiteBalance.append("continuous") }
        if device.isWhiteBalanceModeSupported(.autoWhiteBalance) { whiteBalance.append("auto") }
        if device.isWhiteBalanceModeSupported(.locked) { whiteBalance.append("locked") }
        return ProductCameraDeviceCapabilities(
            deviceName: "BackCamera",
            focusModes: focus,
            exposureModes: exposure,
            whiteBalanceModes: whiteBalance,
            focusPointOfInterestSupported: device.isFocusPointOfInterestSupported,
            exposurePointOfInterestSupported: device.isExposurePointOfInterestSupported,
            smoothAutoFocusSupported: device.isSmoothAutoFocusSupported,
            minExposureBias: device.minExposureTargetBias,
            maxExposureBias: device.maxExposureTargetBias,
            minISO: device.activeFormat.minISO,
            maxISO: device.activeFormat.maxISO,
            minExposureDurationSeconds: CMTimeGetSeconds(device.activeFormat.minExposureDuration),
            maxExposureDurationSeconds: CMTimeGetSeconds(device.activeFormat.maxExposureDuration),
            lockingFocusWithCustomLensPositionSupported: device.isLockingFocusWithCustomLensPositionSupported,
            lockingWhiteBalanceWithCustomDeviceGainsSupported: device.isLockingWhiteBalanceWithCustomDeviceGainsSupported,
            maxWhiteBalanceGain: device.maxWhiteBalanceGain
        )
    }

    static let unsupported = ProductCameraDeviceCapabilities(
        deviceName: "BackCamera",
        focusModes: [],
        exposureModes: [],
        whiteBalanceModes: [],
        focusPointOfInterestSupported: false,
        exposurePointOfInterestSupported: false,
        smoothAutoFocusSupported: false,
        minExposureBias: -8,
        maxExposureBias: 8,
        minISO: 40,
        maxISO: 2000,
        minExposureDurationSeconds: 0.0001,
        maxExposureDurationSeconds: 1,
        lockingFocusWithCustomLensPositionSupported: false,
        lockingWhiteBalanceWithCustomDeviceGainsSupported: false,
        maxWhiteBalanceGain: 4
    )

    static let typical = ProductCameraDeviceCapabilities(
        deviceName: "BackCamera",
        focusModes: ["continuous", "auto", "locked"],
        exposureModes: ["continuous", "auto", "locked", "custom"],
        whiteBalanceModes: ["continuous", "locked"],
        focusPointOfInterestSupported: true,
        exposurePointOfInterestSupported: true,
        smoothAutoFocusSupported: true,
        minExposureBias: -8,
        maxExposureBias: 8,
        minISO: 40,
        maxISO: 2000,
        minExposureDurationSeconds: 1.0 / 8000.0,
        maxExposureDurationSeconds: 1,
        lockingFocusWithCustomLensPositionSupported: true,
        lockingWhiteBalanceWithCustomDeviceGainsSupported: true,
        maxWhiteBalanceGain: 4
    )

    private static func format(_ value: Float) -> String {
        String(format: "%.3f", value)
    }

    private static func formatDuration(_ seconds: Double) -> String {
        String(format: "%.6f", seconds)
    }
}

struct ProductCameraInitialConfigurationPlan: Equatable {
    var focusMode: String?
    var exposureMode: String?
    var whiteBalanceMode: String?
    var enableSubjectAreaMonitoring: Bool
    var enableSmoothAF: Bool
    var smoothAFSupported: Bool
}

struct ProductCameraTapPlan: Equatable {
    var devicePoint: CGPoint
    var accepted: Bool
    var setFocusPoint: Bool
    var setExposurePoint: Bool
    var focusMode: String?
    var exposureMode: String?
}

struct ProductCameraCaptureDiagnostics: Equatable, Sendable {
    var captureMode: ProductCameraCaptureMode
    var requestedLensPosition: Float?
    var actualLensPosition: Float?
    var settleResult: ProductCameraSettleResult
    var settleElapsedMs: Int
    var settleStableMs: Int
    var aeLockRequested: Bool
    var actualExposureMode: String
    var actualWhiteBalanceMode: String
    var iso: Float
    var exposureDurationSeconds: Double
    var whiteBalanceRed: Float
    var whiteBalanceGreen: Float
    var whiteBalanceBlue: Float
    var exposureBias: Float
    var focusMode: String
    var encodedPixelWidth: Int
    var encodedPixelHeight: Int
    var encodedByteSize: Int
    var sha256: String

    var isActuallyLocked: Bool {
        aeLockRequested && actualExposureMode == "locked" && actualWhiteBalanceMode == "locked"
    }
}

struct ProductCameraAdaptiveSubjectTarget: Equatable, Sendable {
    var previewPoint: CGPoint
    var devicePoint: CGPoint
    var generation: UInt64
}

/// Adaptive sequence stage labels used by Lab diagnostics and production Best-Single.
enum ProductCameraAdaptiveBracketStage: String, Equatable, Sendable {
    case idle
    case findingFocus
    case lockingBaseline
    case settlingBaseline
    case lockingExposure
    case capturing
    case analyzing
    case movingFocus
    case settlingProbe
    case selectingBest
    case restoring
    case completed
    case cancelled
}

struct ProductCameraAdaptiveBracketProgress: Equatable, Sendable {
    var isActive: Bool
    var stage: ProductCameraAdaptiveBracketStage
    var capturedCount: Int
    var plannedCount: Int
    var progress: Double
    var statusText: String

    static let idle = ProductCameraAdaptiveBracketProgress(
        isActive: false,
        stage: .idle,
        capturedCount: 0,
        plannedCount: 0,
        progress: 0,
        statusText: ""
    )

    static func status(for stage: ProductCameraAdaptiveBracketStage, captured: Int, planned: Int) -> String {
        switch stage {
        case .idle:
            return ""
        case .findingFocus, .lockingBaseline, .settlingBaseline, .lockingExposure:
            return "Finding focus…"
        case .capturing, .movingFocus, .settlingProbe:
            let total = max(planned, 1)
            return "Capturing \(min(captured + 1, total)) of \(total)…"
        case .analyzing:
            return "Checking focus planes…"
        case .selectingBest, .restoring, .completed:
            return "Best frame selected"
        case .cancelled:
            return "Adaptive cancelled"
        }
    }

    static func progressValue(stage: ProductCameraAdaptiveBracketStage, captured: Int, planned: Int) -> Double {
        switch stage {
        case .idle:
            return 0
        case .findingFocus, .lockingBaseline, .settlingBaseline, .lockingExposure:
            return 0.08
        case .movingFocus, .settlingProbe, .capturing:
            let total = max(Double(planned), 1)
            return min(0.82, 0.12 + (Double(captured) / total) * 0.70)
        case .analyzing:
            return 0.90
        case .selectingBest, .restoring:
            return 0.96
        case .completed:
            return 1
        case .cancelled:
            return Double(captured) / max(Double(planned), 1)
        }
    }
}

struct ProductCameraLabControls: Equatable, Sendable {
    var isSettling: Bool
    var isManualFocusPending: Bool
    var isLockPending: Bool
    var isCapturing: Bool
    var isTapArmed: Bool
    var isAdaptiveSequenceActive: Bool
    var adaptiveProgress: Double
    var adaptiveStatusText: String
    var adaptiveCapturedCount: Int
    var adaptivePlannedCount: Int
    var labFocusMode: ProductCameraLabFocusMode
    var captureMode: ProductCameraCaptureMode
    var isAEWBLocked: Bool
    var requestedLensPosition: Float?
    var exposureBias: Float
    var minExposureBias: Float
    var maxExposureBias: Float
    var displayMinExposureBias: Float
    var displayMaxExposureBias: Float
    var lensPosition: Float
    var supportsLockedFocus: Bool
    var supportsExposureBias: Bool
    var supportsAELock: Bool
    var supportsWBLock: Bool
    var iso: Float
    var exposureDurationSeconds: Double
    var whiteBalanceRed: Float
    var whiteBalanceGreen: Float
    var whiteBalanceBlue: Float
    var deviceFocusMode: String
    var deviceExposureMode: String
    var deviceWhiteBalanceMode: String
    var hasAdaptiveTarget: Bool = false

    var shutterBlocked: Bool {
        isSettling || isManualFocusPending || isLockPending || isCapturing || isAdaptiveSequenceActive
    }

    func focusStatusLine(actualLens: Float) -> String {
        let actual = ProductCameraFocusMath.formatLens(actualLens)
        switch captureMode {
        case .auto:
            return "Focus: Auto"
        case .tap:
            if isTapArmed {
                return "Focus: Tap Ready — actual \(actual)"
            }
            return "Focus: Tap — actual \(actual)"
        case .nearerManualPlane:
            return "Focus: Manual Near — requested 0.150 / actual \(actual)"
        case .middleManualPlane:
            return "Focus: Manual Middle — requested 0.500 / actual \(actual)"
        case .fartherManualPlane:
            return "Focus: Manual Far — requested 0.850 / actual \(actual)"
        case .manual:
            let requested = ProductCameraFocusMath.formatLens(requestedLensPosition ?? actualLens)
            return "Focus: Manual — requested \(requested) / actual \(actual)"
        case .adaptive:
            if isAdaptiveSequenceActive {
                return "Focus: Adaptive — \(adaptiveStatusText)"
            }
            return "Focus: Adaptive"
        }
    }

    static let idle = ProductCameraLabControls(
        isSettling: false,
        isManualFocusPending: false,
        isLockPending: false,
        isCapturing: false,
        isTapArmed: false,
        isAdaptiveSequenceActive: false,
        adaptiveProgress: 0,
        adaptiveStatusText: "",
        adaptiveCapturedCount: 0,
        adaptivePlannedCount: 0,
        labFocusMode: .auto,
        captureMode: .auto,
        isAEWBLocked: false,
        requestedLensPosition: nil,
        exposureBias: 0,
        minExposureBias: -2,
        maxExposureBias: 2,
        displayMinExposureBias: -2,
        displayMaxExposureBias: 2,
        lensPosition: 0.5,
        supportsLockedFocus: false,
        supportsExposureBias: true,
        supportsAELock: false,
        supportsWBLock: false,
        iso: 0,
        exposureDurationSeconds: 0,
        whiteBalanceRed: 1,
        whiteBalanceGreen: 1,
        whiteBalanceBlue: 1,
        deviceFocusMode: "continuousAutoFocus",
        deviceExposureMode: "continuousAutoExposure",
        deviceWhiteBalanceMode: "continuousAutoWhiteBalance",
        hasAdaptiveTarget: false
    )
}

struct ProductCameraFocusPlaneItem: Identifiable {
    var id: UUID
    var captureMode: ProductCameraCaptureMode
    var actualLensPosition: Float?
    var thumbnail: UIImage?

    var label: String { captureMode.planeItemLabel }
}

enum ProductCameraFocusMath {
    static let displayBiasLimit: Float = 2
    /// High `lensPosition` observation (farther / near-infinity side). Name is historical; Gate 2 Near is 0.15.
    static let nearLimitLensPosition: Float = 0.92
    static let tapLensDeltaLimit: Float = 0.02

    static func clampDevicePoint(_ point: CGPoint) -> (point: CGPoint, isFinite: Bool) {
        guard point.x.isFinite, point.y.isFinite else {
            return (CGPoint(x: 0.5, y: 0.5), false)
        }
        return (CGPoint(x: clamp01(point.x), y: clamp01(point.y)), true)
    }

    static func clampLensPosition(_ value: Float) -> Float {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }

    static func clamp01(_ value: CGFloat) -> CGFloat {
        min(max(value, 0), 1)
    }

    static func clampExposureBiasToDevice(_ requested: Float, min minBias: Float, max maxBias: Float) -> Float {
        guard requested.isFinite else { return 0 }
        return min(max(requested, minBias), maxBias)
    }

    static func displayBiasRange(deviceMin: Float, deviceMax: Float) -> ClosedRange<Float> {
        let lo = max(deviceMin, -displayBiasLimit)
        let hi = min(deviceMax, displayBiasLimit)
        return lo...max(lo, hi)
    }

    static func clampWhiteBalanceGains(
        _ gains: AVCaptureDevice.WhiteBalanceGains,
        maxGain: Float
    ) -> AVCaptureDevice.WhiteBalanceGains {
        AVCaptureDevice.WhiteBalanceGains(
            redGain: min(max(gains.redGain, 1), maxGain),
            greenGain: min(max(gains.greenGain, 1), maxGain),
            blueGain: min(max(gains.blueGain, 1), maxGain)
        )
    }

    static func tapPlan(
        point: CGPoint,
        capabilities: ProductCameraDeviceCapabilities,
        aeLocked: Bool = false
    ) -> ProductCameraTapPlan {
        let clamped = clampDevicePoint(point)
        return ProductCameraTapPlan(
            devicePoint: clamped.point,
            accepted: clamped.isFinite,
            setFocusPoint: capabilities.focusPointOfInterestSupported,
            setExposurePoint: capabilities.exposurePointOfInterestSupported && !aeLocked,
            focusMode: capabilities.supportsAutoFocus ? "autoFocus" : nil,
            exposureMode: (!aeLocked && capabilities.supportsAutoExpose) ? "autoExpose" : nil
        )
    }

    static func initialConfigurationPlan(
        from capabilities: ProductCameraDeviceCapabilities
    ) -> ProductCameraInitialConfigurationPlan {
        ProductCameraInitialConfigurationPlan(
            focusMode: capabilities.supportsContinuousFocus ? "continuousAutoFocus" : nil,
            exposureMode: capabilities.supportsContinuousExposure ? "continuousAutoExposure" : nil,
            whiteBalanceMode: capabilities.supportsContinuousWhiteBalance ? "continuousAutoWhiteBalance" : nil,
            enableSubjectAreaMonitoring: true,
            enableSmoothAF: false,
            smoothAFSupported: capabilities.smoothAutoFocusSupported
        )
    }

    static let manualPresetTolerance: Float = 0.08

    static func resolvedManualLabel(position: Float, label: String) -> String {
        if let fromLabel = presetMatchingLiveLabel(label) {
            if abs(position - fromLabel.lensPosition) <= manualPresetTolerance {
                return fromLabel.rawValue
            }
            return nearestManualPreset(position)?.rawValue ?? fromLabel.rawValue
        }
        return nearestManualPreset(position)?.rawValue ?? label
    }

    static func manualCaptureMode(position: Float, label: String) -> ProductCameraCaptureMode {
        let resolved = resolvedManualLabel(position: position, label: label)
        return ProductCameraManualFocusPreset(rawValue: resolved)?.captureMode ?? .manual
    }

    static func nearestManualPreset(_ position: Float) -> ProductCameraManualFocusPreset? {
        let candidates = ProductCameraManualFocusPreset.diagnosticPlanes.map { preset in
            (preset, abs(position - preset.lensPosition))
        }
        guard let best = candidates.min(by: { $0.1 < $1.1 }), best.1 <= manualPresetTolerance else {
            return nil
        }
        return best.0
    }

    /// Live labels only. Legacy JSON names (`manualFar` / `manualNear`) are not trusted here.
    static func presetMatchingLiveLabel(_ label: String) -> ProductCameraManualFocusPreset? {
        switch label {
        case ProductCameraManualFocusPreset.nearerManualPlane.rawValue, "near", "nearer":
            return .nearerManualPlane
        case ProductCameraManualFocusPreset.middleManualPlane.rawValue, "middle", "mid":
            return .middleManualPlane
        case ProductCameraManualFocusPreset.fartherManualPlane.rawValue, "far", "farther":
            return .fartherManualPlane
        default:
            return nil
        }
    }

    static func migrateStoredCaptureMode(
        stored: String,
        requestedLensPosition: Float?,
        actualLensPosition: Float?
    ) -> ProductCameraStoredCaptureModeMigration {
        let lens = requestedLensPosition ?? actualLensPosition
        switch stored {
        case ProductCameraCaptureMode.auto.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .auto)
        case ProductCameraCaptureMode.tap.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .tap)
        case ProductCameraCaptureMode.nearerManualPlane.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .nearerManualPlane)
        case ProductCameraCaptureMode.middleManualPlane.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .middleManualPlane)
        case ProductCameraCaptureMode.fartherManualPlane.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .fartherManualPlane)
        case ProductCameraCaptureMode.manual.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .manual)
        case ProductCameraCaptureMode.adaptive.rawValue:
            return ProductCameraStoredCaptureModeMigration(canonicalMode: .adaptive)
        case "manualFar":
            return migrateLegacyReversedManualRole(
                stored: stored,
                lens: lens,
                expectedOldPosition: ProductCameraManualFocusPreset.nearerManualPlane.lensPosition,
                expectedMode: .nearerManualPlane,
                expectedSemantics: .mislabeledNearerFocus
            )
        case "manualNear":
            return migrateLegacyReversedManualRole(
                stored: stored,
                lens: lens,
                expectedOldPosition: ProductCameraManualFocusPreset.fartherManualPlane.lensPosition,
                expectedMode: .fartherManualPlane,
                expectedSemantics: .mislabeledFartherFocus
            )
        case "manualMiddle":
            return ProductCameraStoredCaptureModeMigration(
                canonicalMode: .middleManualPlane,
                legacyCaptureMode: stored,
                legacyFocusSemantics: .renamedMiddleManualPlane
            )
        default:
            return ProductCameraStoredCaptureModeMigration()
        }
    }

    private static func migrateLegacyReversedManualRole(
        stored: String,
        lens: Float?,
        expectedOldPosition: Float,
        expectedMode: ProductCameraCaptureMode,
        expectedSemantics: ProductCameraLegacyFocusSemantics
    ) -> ProductCameraStoredCaptureModeMigration {
        guard let lens, lens.isFinite else {
            return ProductCameraStoredCaptureModeMigration(
                canonicalMode: expectedMode,
                legacyCaptureMode: stored,
                legacyFocusSemantics: expectedSemantics
            )
        }
        if abs(lens - expectedOldPosition) <= manualPresetTolerance {
            return ProductCameraStoredCaptureModeMigration(
                canonicalMode: expectedMode,
                legacyCaptureMode: stored,
                legacyFocusSemantics: expectedSemantics
            )
        }
        let canonical: ProductCameraCaptureMode
        let semantics: ProductCameraLegacyFocusSemantics
        if let preset = nearestManualPreset(lens) {
            canonical = preset.captureMode
            switch preset {
            case .nearerManualPlane:
                semantics = .mislabeledNearerFocus
            case .fartherManualPlane:
                semantics = .mislabeledFartherFocus
            case .middleManualPlane:
                semantics = .renamedMiddleManualPlane
            case .custom:
                semantics = expectedSemantics
            }
        } else {
            canonical = expectedMode
            semantics = expectedSemantics
        }
        return ProductCameraStoredCaptureModeMigration(
            canonicalMode: canonical,
            legacyCaptureMode: stored,
            legacyFocusSemantics: semantics
        )
    }

    static func possibleNearLimit(lensPosition: Float, isAdjustingFocus: Bool) -> Bool {
        lensPosition >= nearLimitLensPosition && (isAdjustingFocus || lensPosition >= 0.97)
    }

    static func formatPoint(_ point: CGPoint) -> String {
        String(format: "(%.3f,%.3f)", point.x, point.y)
    }

    static func formatLens(_ value: Float) -> String {
        String(format: "%.3f", value)
    }
}

enum ProductCameraShareDecision: Equatable {
    case empty
    case needsConfirmation(missing: String, itemCount: Int)
    case preparingDiagnostics
    case ready(urls: [URL])
    case failed(String)
}

enum ProductCameraLabControlItem: String, CaseIterable, Equatable {
    case ev
    case lock
    case focus
    case progress
    case save
    case advanced

    var title: String { shortLabel }

    var shortLabel: String {
        switch self {
        case .ev: return "Exposure"
        case .lock: return "AE/WB"
        case .focus: return "Focus"
        case .progress: return "Test"
        case .save: return "Save"
        case .advanced: return "Advanced"
        }
    }

    var systemImage: String {
        switch self {
        case .ev: return "plusminus"
        case .lock: return "lock"
        case .focus: return "scope"
        case .progress: return "checklist"
        case .save: return "square.and.arrow.down"
        case .advanced: return "ellipsis"
        }
    }

    func systemImage(isAEWBLocked: Bool) -> String {
        switch self {
        case .lock:
            return isAEWBLocked ? "lock" : "lock.open"
        default:
            return systemImage
        }
    }

    var telemetryName: String { rawValue }
}

enum ProductCameraLabChromeMetrics {
    static let hitTarget: CGFloat = 44
    static let iconPointSize: CGFloat = 19
    static let controlLabelSize: CGFloat = 10
    static let shutterOuter: CGFloat = 80
    static let shutterInner: CGFloat = 62
    static let shutterRingWidth: CGFloat = 2.5
    static let topButtonVisual: CGFloat = 44
    static let focusSegmentHeight: CGFloat = 40
    static let bottomScrimHeight: CGFloat = 260
    static let shutterPressScale: CGFloat = 0.94
    static let horizontalPadding: CGFloat = 12
    static let primaryControlCount = 6
    static let usesLargeOuterCard = false
    static let usesFullScreenWhiteOverlay = false
    static let usesContinuousBottomScrim = true
    static let hasHardBottomGradientEdge = false
    static let scrimInterceptsPreviewTaps = false

    static func primaryRowFits(inWidth width: CGFloat) -> Bool {
        let available = width - (horizontalPadding * 2)
        return available >= CGFloat(primaryControlCount) * hitTarget
    }

    static func showsCollapsedFocusModeBadge(isExpanded: Bool, captureMode: ProductCameraCaptureMode) -> Bool {
        !isExpanded && captureMode != .auto
    }
}

struct ProductCameraLabChromeState: Equatable {
    var isExpanded = false
    var selected: ProductCameraLabControlItem?
    var previewInteractiveOutsideDeck = true
    var isAdvancedInspectorPresented = false
    var isAdvancedDisclosed = false

    var showsPrimaryControlRow: Bool { isExpanded }
    var showsContextualRow: Bool { isExpanded && selected != nil }
    var usesLargeOuterCard: Bool { ProductCameraLabChromeMetrics.usesLargeOuterCard }
    var usesFullScreenWhiteOverlay: Bool { ProductCameraLabChromeMetrics.usesFullScreenWhiteOverlay }
    var usesContinuousBottomScrim: Bool { ProductCameraLabChromeMetrics.usesContinuousBottomScrim }
    var hasHardBottomGradientEdge: Bool { ProductCameraLabChromeMetrics.hasHardBottomGradientEdge }
    var openSubcontrolCount: Int { selected == nil ? 0 : 1 }
    var primaryControlCount: Int { ProductCameraLabControlItem.allCases.count }

    mutating func expand() {
        guard !isExpanded else { return }
        isExpanded = true
        ProductCameraFoundationTelemetry.logUI("CONTROLS_EXPANDED")
    }

    mutating func collapse() {
        guard isExpanded else { return }
        isExpanded = false
        selected = nil
        isAdvancedInspectorPresented = false
        isAdvancedDisclosed = false
        ProductCameraFoundationTelemetry.logUI("CONTROLS_COLLAPSED")
    }

    mutating func toggle() {
        if isExpanded {
            collapse()
        } else {
            expand()
        }
    }

    mutating func select(_ item: ProductCameraLabControlItem) {
        if !isExpanded {
            expand()
        }
        selected = item
        if item != .advanced {
            isAdvancedInspectorPresented = false
        }
        ProductCameraFoundationTelemetry.logUI("CONTROL_SELECTED", "name=\(item.telemetryName)")
    }
}

struct ProductCameraStagedExport: Equatable {
    var url: URL
    var bytes: Int
    var sha256: String
}

enum ProductCameraSessionTruth {
    static func isConsistent(lifecycle: ProductCameraLifecycleState, actualRunning: Bool) -> Bool {
        switch lifecycle {
        case .running, .capturing:
            return actualRunning
        case .stopped, .idle, .failed, .requestingAuthorization:
            return !actualRunning
        case .starting, .stopping, .interrupted, .configuring, .ready:
            return true
        }
    }
}

enum ProductCameraShutterDecision: Equatable {
    case captureNow(result: ProductCameraSettleResult, snapshot: ProductCameraSettleSnapshot)
    case beginSettle
    case beginAdaptive
    case rejected(String)
}

enum ProductCameraLockDecision: Equatable {
    case lockNow
    case beginSettle
    case rejected(String)
}

enum ProductCameraManualDecision: Equatable {
    case apply(position: Float, label: String)
    case unavailable
    case rejected(String)
}
