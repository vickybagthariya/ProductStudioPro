import AVFoundation
import Foundation

/// Rear-camera inventory used by capability-based production selection.
struct ProductCameraRearDeviceAuditRecord: Equatable, Sendable {
    var deviceTypeRaw: String
    var available: Bool
    var localizedName: String
    var isVirtual: Bool
    var constituents: [String]
    var switchOverZoomFactors: [Double]
    var minZoom: Double?
    var maxZoom: Double?
    var currentZoom: Double?
    var minFocusDistanceMm: Int?
    var autoSwitchingPossible: Bool
    var switchingBehavior: String
}

enum ProductCameraRearDeviceAudit {
    /// Physical Wide remains the safe fallback when no Ultra Wide + Wide virtual exists.

    static let inspectedTypes: [AVCaptureDevice.DeviceType] = [
        .builtInWideAngleCamera,
        .builtInUltraWideCamera,
        .builtInTelephotoCamera,
        .builtInDualWideCamera,
        .builtInDualCamera,
        .builtInTripleCamera
    ]

    static func inspect(position: AVCaptureDevice.Position = .back) -> [ProductCameraRearDeviceAuditRecord] {
        let discovered = AVCaptureDevice.DiscoverySession(
            deviceTypes: inspectedTypes,
            mediaType: .video,
            position: position
        ).devices
        let byType = Dictionary(uniqueKeysWithValues: discovered.map { ($0.deviceType, $0) })
        return inspectedTypes.map { type in
            record(type: type, device: byType[type])
        }
    }

    static func describe(_ record: ProductCameraRearDeviceAuditRecord) -> String {
        let switchOver = record.switchOverZoomFactors.map { String(format: "%.2f", $0) }.joined(separator: ",")
        let minZoom = record.minZoom.map { String(format: "%.2f", $0) } ?? "n/a"
        let maxZoom = record.maxZoom.map { String(format: "%.2f", $0) } ?? "n/a"
        let zoom = record.currentZoom.map { String(format: "%.2f", $0) } ?? "n/a"
        let focus = record.minFocusDistanceMm.map { "\($0)" } ?? "n/a"
        return [
            "type=\(record.deviceTypeRaw)",
            "available=\(record.available)",
            "name=\(record.localizedName)",
            "virtual=\(record.isVirtual)",
            "constituents=[\(record.constituents.joined(separator: ","))]",
            "switchOverZoom=[\(switchOver)]",
            "minZoom=\(minZoom)",
            "maxZoom=\(maxZoom)",
            "zoom=\(zoom)",
            "minFocusDistanceMm=\(focus)",
            "autoSwitching=\(record.autoSwitchingPossible ? "possible" : "disabled")",
            "switchingBehavior=\(record.switchingBehavior)"
        ].joined(separator: " ")
    }

    private static func record(
        type: AVCaptureDevice.DeviceType,
        device: AVCaptureDevice?
    ) -> ProductCameraRearDeviceAuditRecord {
        guard let device else {
            return ProductCameraRearDeviceAuditRecord(
                deviceTypeRaw: type.rawValue,
                available: false,
                localizedName: "unavailable",
                isVirtual: false,
                constituents: [],
                switchOverZoomFactors: [],
                minZoom: nil,
                maxZoom: nil,
                currentZoom: nil,
                minFocusDistanceMm: nil,
                autoSwitchingPossible: false,
                switchingBehavior: "unavailable"
            )
        }
        let constituents: [String]
        let switchOver: [Double]
        if device.isVirtualDevice {
            constituents = device.constituentDevices.map(\.deviceType.rawValue)
            switchOver = device.virtualDeviceSwitchOverVideoZoomFactors.map(\.doubleValue)
        } else {
            constituents = []
            switchOver = []
        }
        return ProductCameraRearDeviceAuditRecord(
            deviceTypeRaw: device.deviceType.rawValue,
            available: true,
            localizedName: device.localizedName,
            isVirtual: device.isVirtualDevice,
            constituents: constituents,
            switchOverZoomFactors: switchOver,
            minZoom: Double(device.minAvailableVideoZoomFactor),
            maxZoom: Double(device.maxAvailableVideoZoomFactor),
            currentZoom: Double(device.videoZoomFactor),
            minFocusDistanceMm: device.minimumFocusDistance,
            autoSwitchingPossible: device.isVirtualDevice,
            switchingBehavior: switchingBehaviorDescription(device)
        )
    }

    private static func switchingBehaviorDescription(_ device: AVCaptureDevice) -> String {
        guard device.isVirtualDevice else { return "notVirtual" }
        switch device.primaryConstituentDeviceSwitchingBehavior {
        case .unsupported: return "unsupported"
        case .auto: return "auto"
        case .restricted: return "restricted"
        case .locked: return "locked"
        @unknown default: return "unknown"
        }
    }
}
