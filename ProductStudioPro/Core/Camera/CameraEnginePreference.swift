import Foundation

/// Production camera-engine selector for Single, Batch, and Multi-Angle.
enum CameraEnginePreference: String, CaseIterable, Identifiable, Codable {
    case cameraFoundation
    case systemCamera

    var id: String { rawValue }

    var title: String {
        switch self {
        case .cameraFoundation: return "Camera Foundation"
        case .systemCamera: return "System Camera"
        }
    }

    var settingsDescription: String {
        switch self {
        case .cameraFoundation:
            return "Uses Product Studio’s camera for Single, Batch, and Multi-Angle capture."
        case .systemCamera:
            return "Uses the iOS camera for every capture mode."
        }
    }
}
