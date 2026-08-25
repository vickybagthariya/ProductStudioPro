import AVFoundation
import Foundation

enum ProductCameraRearPolicy: String, CaseIterable, Identifiable, Codable {
    case automatic
    case wideOnly

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: return "Production Automatic"
        case .wideOnly: return "Force Wide Only"
        }
    }

    var settingsDescription: String {
        switch self {
        case .automatic:
            return "Production: choose the best Ultra Wide + Wide virtual rear camera when the hardware provides one. Otherwise use physical Wide."
        case .wideOnly:
            return "DEBUG regression: force the physical rear Wide camera."
        }
    }

    static let productionDefault: ProductCameraRearPolicy = .automatic
    static let defaultsKey = "cameraRearPolicy"

    /// Release always uses capability-based automatic selection.
    static var resolved: ProductCameraRearPolicy {
#if DEBUG
        return fromStored(UserDefaults.standard.string(forKey: defaultsKey))
#else
        return .automatic
#endif
    }

    static func fromStored(_ raw: String?) -> ProductCameraRearPolicy {
        switch raw {
        case "wideOnly", "forceWideOnly":
            return .wideOnly
        default:
            return .automatic
        }
    }
}

enum ProductCameraStillSafety {
    static let livePhotoEnabled = false
    static let depthDataDeliveryEnabled = false
    static let portraitEffectsMatteEnabled = false
    static let constituentPhotoDeliveryEnabled = false
}

struct ProductCameraRearCapabilitySet: Equatable, Sendable {
    var hasWide = false
    var hasUltraWide = false
    var hasTelephoto = false
    var dualWideHasUltraWideAndWide = false
    var dualCameraIsVirtual = false
    var tripleHasUltraWideAndWide = false
    var additionalUltraWideWideVirtualRaw: String? = nil

    static let none = ProductCameraRearCapabilitySet()

    static let tripleCapable = ProductCameraRearCapabilitySet(
        hasWide: true,
        hasUltraWide: true,
        hasTelephoto: true,
        dualWideHasUltraWideAndWide: true,
        dualCameraIsVirtual: true,
        tripleHasUltraWideAndWide: true
    )

    static let dualWideOnly = ProductCameraRearCapabilitySet(
        hasWide: true,
        hasUltraWide: true,
        hasTelephoto: false,
        dualWideHasUltraWideAndWide: true,
        dualCameraIsVirtual: false,
        tripleHasUltraWideAndWide: false
    )

    static let wideTeleOnly = ProductCameraRearCapabilitySet(
        hasWide: true,
        hasUltraWide: false,
        hasTelephoto: true,
        dualWideHasUltraWideAndWide: false,
        dualCameraIsVirtual: true,
        tripleHasUltraWideAndWide: false
    )

    static let wideOnly = ProductCameraRearCapabilitySet(
        hasWide: true,
        hasUltraWide: false,
        hasTelephoto: false,
        dualWideHasUltraWideAndWide: false,
        dualCameraIsVirtual: false,
        tripleHasUltraWideAndWide: false
    )

    static func from(records: [ProductCameraRearDeviceAuditRecord]) -> ProductCameraRearCapabilitySet {
        func record(_ type: AVCaptureDevice.DeviceType) -> ProductCameraRearDeviceAuditRecord? {
            records.first { $0.deviceTypeRaw == type.rawValue }
        }
        return ProductCameraRearCapabilitySet(
            hasWide: record(.builtInWideAngleCamera)?.available == true,
            hasUltraWide: record(.builtInUltraWideCamera)?.available == true,
            hasTelephoto: record(.builtInTelephotoCamera)?.available == true,
            dualWideHasUltraWideAndWide: containsUltraWideAndWide(record(.builtInDualWideCamera)),
            dualCameraIsVirtual: record(.builtInDualCamera)?.available == true
                && record(.builtInDualCamera)?.isVirtual == true,
            tripleHasUltraWideAndWide: containsUltraWideAndWide(record(.builtInTripleCamera)),
            additionalUltraWideWideVirtualRaw: records.first { record in
                containsUltraWideAndWide(record)
                    && record.deviceTypeRaw != AVCaptureDevice.DeviceType.builtInTripleCamera.rawValue
                    && record.deviceTypeRaw != AVCaptureDevice.DeviceType.builtInDualWideCamera.rawValue
            }?.deviceTypeRaw
        )
    }

    static func containsUltraWideAndWide(_ record: ProductCameraRearDeviceAuditRecord?) -> Bool {
        guard let record, record.available, record.isVirtual else { return false }
        let constituents = Set(record.constituents)
        return constituents.contains(AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue)
            && constituents.contains(AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue)
    }
}

struct ProductCameraRearSelection: Equatable, Sendable {
    var policy: ProductCameraRearPolicy
    var deviceType: AVCaptureDevice.DeviceType
    var reason: String
    var closeFocusVirtualUnavailable: Bool
    var enablesAutoConstituentSwitching: Bool

    var debugSummary: String {
        "\(policy.title) · \(ProductCameraRearDeviceSelector.constituentName(deviceType.rawValue))"
    }
}

enum ProductCameraRearDeviceSelector {
    static func select(
        policy: ProductCameraRearPolicy,
        capabilities: ProductCameraRearCapabilitySet
    ) -> ProductCameraRearSelection {
        if policy == .wideOnly {
            return physicalWideOrFallback(
                policy: policy,
                capabilities: capabilities,
                wideReason: capabilities.hasWide ? "wideOnlyPolicy" : "wideUnavailable"
            )
        }
        if capabilities.tripleHasUltraWideAndWide {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: .builtInTripleCamera,
                reason: "tripleUltraWideWide",
                closeFocusVirtualUnavailable: false,
                enablesAutoConstituentSwitching: true
            )
        }
        if capabilities.dualWideHasUltraWideAndWide {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: .builtInDualWideCamera,
                reason: "dualWide",
                closeFocusVirtualUnavailable: false,
                enablesAutoConstituentSwitching: true
            )
        }
        if let raw = capabilities.additionalUltraWideWideVirtualRaw, !raw.isEmpty {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: AVCaptureDevice.DeviceType(rawValue: raw),
                reason: "capabilityVirtualUltraWideWide",
                closeFocusVirtualUnavailable: false,
                enablesAutoConstituentSwitching: true
            )
        }
        return physicalWideOrFallback(
            policy: policy,
            capabilities: capabilities,
            wideReason: capabilities.hasWide ? "noUltraWideWideVirtual" : "wideUnavailable"
        )
    }

    static func physicalWideOrFallback(
        policy: ProductCameraRearPolicy,
        capabilities: ProductCameraRearCapabilitySet,
        wideReason: String
    ) -> ProductCameraRearSelection {
        if capabilities.hasWide {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: .builtInWideAngleCamera,
                reason: wideReason,
                closeFocusVirtualUnavailable: wideReason != "wideOnlyPolicy",
                enablesAutoConstituentSwitching: false
            )
        }
        if capabilities.hasUltraWide {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: .builtInUltraWideCamera,
                reason: "wideUnavailableUltraWideFallback",
                closeFocusVirtualUnavailable: true,
                enablesAutoConstituentSwitching: false
            )
        }
        if capabilities.hasTelephoto {
            return ProductCameraRearSelection(
                policy: policy,
                deviceType: .builtInTelephotoCamera,
                reason: "wideUnavailableTeleFallback",
                closeFocusVirtualUnavailable: true,
                enablesAutoConstituentSwitching: false
            )
        }
        return ProductCameraRearSelection(
            policy: policy,
            deviceType: .builtInWideAngleCamera,
            reason: "wideUnavailable",
            closeFocusVirtualUnavailable: true,
            enablesAutoConstituentSwitching: false
        )
    }

    static func fallingBackToWide(_ selection: ProductCameraRearSelection) -> ProductCameraRearSelection {
        ProductCameraRearSelection(
            policy: selection.policy,
            deviceType: .builtInWideAngleCamera,
            reason: "virtualConfigurationFailed",
            closeFocusVirtualUnavailable: true,
            enablesAutoConstituentSwitching: false
        )
    }

    static func adoptOpenedDevice(
        requested: ProductCameraRearSelection,
        opened: AVCaptureDevice.DeviceType
    ) -> ProductCameraRearSelection {
        if opened == requested.deviceType { return requested }
        if opened == .builtInWideAngleCamera {
            return fallingBackToWide(requested)
        }
        return ProductCameraRearSelection(
            policy: requested.policy,
            deviceType: opened,
            reason: opened == .builtInUltraWideCamera
                ? "wideUnavailableUltraWideFallback"
                : "safeRearFallback",
            closeFocusVirtualUnavailable: true,
            enablesAutoConstituentSwitching: false
        )
    }

    static func openCandidates(for selection: ProductCameraRearSelection) -> [AVCaptureDevice.DeviceType] {
        var seen = Set<String>()
        var types: [AVCaptureDevice.DeviceType] = []
        func append(_ type: AVCaptureDevice.DeviceType) {
            guard !seen.contains(type.rawValue) else { return }
            seen.insert(type.rawValue)
            types.append(type)
        }
        append(selection.deviceType)
        if selection.policy != .wideOnly {
            append(.builtInWideAngleCamera)
            append(.builtInUltraWideCamera)
        }
        return types
    }

    static func friendlyName(_ type: AVCaptureDevice.DeviceType) -> String {
        constituentName(type.rawValue)
    }

    static func constituentName(_ raw: String) -> String {
        switch raw {
        case AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue: return "Ultra Wide"
        case AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue: return "Wide"
        case AVCaptureDevice.DeviceType.builtInTelephotoCamera.rawValue: return "Telephoto"
        default: return "Camera"
        }
    }
}

struct ProductCameraVirtualZoomMapping: Equatable, Sendable {
    var videoZoomFactor: Double
    var wideEquivalentVideoZoomFactor: Double
    var minZoom: Double
    var maxZoom: Double
    var switchOverFactors: [Double]
    var displayMultiplier: Double?
    var displayZoomFactor: Double
    var mappingReason: String

    var telemetryFields: String {
        let switchOver = switchOverFactors.map { String(format: "%.2f", $0) }.joined(separator: ",")
        let multiplier = displayMultiplier.map { String(format: "%.3f", $0) } ?? "n/a"
        return [
            "videoZoom=\(String(format: "%.2f", videoZoomFactor))",
            "wideEquivalentZoom=\(String(format: "%.2f", wideEquivalentVideoZoomFactor))",
            "displayZoom=\(String(format: "%.2f", displayZoomFactor))",
            "displayMultiplier=\(multiplier)",
            "minZoom=\(String(format: "%.2f", minZoom))",
            "maxZoom=\(String(format: "%.2f", maxZoom))",
            "switchOverZoom=[\(switchOver)]",
            "mapping=\(mappingReason)"
        ].joined(separator: " ")
    }
}

enum ProductCameraVirtualZoomMapper {
    /// Match physical Wide 1× framing. Dual Wide / Triple on the test device switch
    /// Wide at videoZoom 2.0 because Ultra Wide is the first constituent.
    static func mapping(
        isVirtual: Bool,
        constituents: [String],
        switchOverFactors: [Double],
        minZoom: Double,
        maxZoom: Double,
        displayMultiplier: Double?
    ) -> ProductCameraVirtualZoomMapping {
        let wideEquivalent = wideEquivalentVideoZoomFactor(
            isVirtual: isVirtual,
            constituents: constituents,
            switchOverFactors: switchOverFactors,
            minZoom: minZoom,
            displayMultiplier: displayMultiplier
        )
        let clamped = min(max(wideEquivalent, minZoom), max(maxZoom, minZoom))
        let display: Double
        var reason: String
        if let displayMultiplier, displayMultiplier > 0 {
            display = clamped * displayMultiplier
            reason = "wideEquivalentThenDisplayMultiplier"
        } else if wideEquivalent > 0 {
            display = clamped / wideEquivalent
            reason = "wideEquivalentNormalizedToOneX"
        } else {
            display = clamped
            reason = "rawVideoZoom"
        }
        return ProductCameraVirtualZoomMapping(
            videoZoomFactor: clamped,
            wideEquivalentVideoZoomFactor: wideEquivalent,
            minZoom: minZoom,
            maxZoom: maxZoom,
            switchOverFactors: switchOverFactors,
            displayMultiplier: displayMultiplier,
            displayZoomFactor: display,
            mappingReason: reason
        )
    }

    static func wideEquivalentVideoZoomFactor(
        isVirtual: Bool,
        constituents: [String],
        switchOverFactors: [Double],
        minZoom: Double,
        displayMultiplier: Double?
    ) -> Double {
        if !isVirtual {
            return max(minZoom, 1)
        }
        if constituents.contains(AVCaptureDevice.DeviceType.builtInUltraWideCamera.rawValue),
           constituents.contains(AVCaptureDevice.DeviceType.builtInWideAngleCamera.rawValue),
           let firstSwitch = switchOverFactors.first, firstSwitch > 0 {
            return firstSwitch
        }
        if let displayMultiplier, displayMultiplier > 0 {
            return 1 / displayMultiplier
        }
        return max(minZoom, 1)
    }

    static func mapping(for device: AVCaptureDevice) -> ProductCameraVirtualZoomMapping {
        let constituents: [String]
        let switchOver: [Double]
        if device.isVirtualDevice {
            constituents = device.constituentDevices.map(\.deviceType.rawValue)
            switchOver = device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
        } else {
            constituents = []
            switchOver = []
        }
        var multiplier: Double?
        if #available(iOS 18.0, *) {
            let value = Double(device.displayVideoZoomFactorMultiplier)
            if value > 0 { multiplier = value }
        }
        return mapping(
            isVirtual: device.isVirtualDevice,
            constituents: constituents,
            switchOverFactors: switchOver,
            minZoom: Double(device.minAvailableVideoZoomFactor),
            maxZoom: Double(device.maxAvailableVideoZoomFactor),
            displayMultiplier: multiplier
        )
    }
}

enum ProductCameraRearDeviceTelemetry {
    static func constituentName(for camera: AVCaptureDevice) -> String {
        if camera.isVirtualDevice, let active = camera.activePrimaryConstituent {
            return ProductCameraRearDeviceSelector.constituentName(active.deviceType.rawValue)
        }
        if camera.isVirtualDevice {
            return "virtual"
        }
        return ProductCameraRearDeviceSelector.friendlyName(camera.deviceType)
    }

    static func displayZoomFactor(
        videoZoom: Double,
        mapping: ProductCameraVirtualZoomMapping
    ) -> Double {
        if let multiplier = mapping.displayMultiplier, multiplier > 0 {
            return videoZoom * multiplier
        }
        if mapping.wideEquivalentVideoZoomFactor > 0 {
            return videoZoom / mapping.wideEquivalentVideoZoomFactor
        }
        return videoZoom
    }

    static func constituentTransition(from: String?, to: String) -> String {
        switch (from, to) {
        case ("Wide", "Ultra Wide"): return "wideToUltraWide"
        case ("Ultra Wide", "Wide"): return "ultraWideToWide"
        case (let from?, let to) where from == to: return "none"
        case (nil, _): return "none"
        default: return "other"
        }
    }

    static func constituentMinFocusDistanceMm(for camera: AVCaptureDevice) -> Int {
        if camera.isVirtualDevice, let active = camera.activePrimaryConstituent {
            return active.minimumFocusDistance
        }
        return camera.minimumFocusDistance
    }
}
