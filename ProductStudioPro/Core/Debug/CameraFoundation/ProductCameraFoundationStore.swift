#if DEBUG
import Foundation

/// One replaceable DEBUG lab capture. Never used by the production pipeline.
enum ProductCameraFoundationStore {
    static let fileName = "camera-foundation-lab-latest.jpg"

    static var directoryURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("CameraFoundationLab", isDirectory: true)
    }

    static var latestURL: URL {
        directoryURL.appendingPathComponent(fileName)
    }

    @discardableResult
    static func replaceLatest(with data: Data) throws -> URL {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        if FileManager.default.fileExists(atPath: latestURL.path) {
            try FileManager.default.removeItem(at: latestURL)
        }
        try data.write(to: latestURL, options: .atomic)
        return latestURL
    }

    static func deleteLatest() {
        try? FileManager.default.removeItem(at: latestURL)
        try? FileManager.default.removeItem(at: directoryURL)
    }

    static func latestData() -> Data? {
        try? Data(contentsOf: latestURL)
    }
}
#endif
