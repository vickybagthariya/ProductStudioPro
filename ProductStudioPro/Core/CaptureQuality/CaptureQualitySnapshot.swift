import Foundation

enum CaptureQualitySource: String, Codable, Equatable {
    case systemCamera
    case cameraFoundation
    case queueReplace
    case previewReplace
}

struct CaptureQualitySnapshot: Codable, Equatable {
    enum ConfidenceBand: String, Codable, Equatable {
        case clearlySharp
        case uncertain
        case clearlySoft
        case unavailable
    }

    static let currentDiagnosticsVersion = CaptureQualityClassifier.version

    var diagnosticsVersion: Int
    var measuredAt: Date
    var captureRevision: Int
    var captureSource: CaptureQualitySource
    var confidenceBand: ConfidenceBand

    var fullFrameScore: Double?
    var centerScore: Double?
    var subjectInteriorScore: Double?
    var tileMedianScore: Double?
    var tileMaxScore: Double?

    var subjectMeasurementAvailable: Bool
    var userChoseUseAnyway: Bool

    var shouldShowCaptureWarning: Bool {
        confidenceBand == .clearlySoft && !userChoseUseAnyway
    }

    var shouldReportQueueBlur: Bool {
        confidenceBand == .clearlySoft
    }

    func withUserChoseUseAnyway(_ value: Bool) -> CaptureQualitySnapshot {
        var copy = self
        copy.userChoseUseAnyway = value
        return copy
    }

    static func unavailable(
        revision: Int,
        source: CaptureQualitySource,
        userChoseUseAnyway: Bool = false
    ) -> CaptureQualitySnapshot {
        CaptureQualitySnapshot(
            diagnosticsVersion: currentDiagnosticsVersion,
            measuredAt: Date(),
            captureRevision: revision,
            captureSource: source,
            confidenceBand: .unavailable,
            fullFrameScore: nil,
            centerScore: nil,
            subjectInteriorScore: nil,
            tileMedianScore: nil,
            tileMaxScore: nil,
            subjectMeasurementAvailable: false,
            userChoseUseAnyway: userChoseUseAnyway
        )
    }
}
