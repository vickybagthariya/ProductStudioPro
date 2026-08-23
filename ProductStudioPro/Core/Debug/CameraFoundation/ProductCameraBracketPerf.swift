#if DEBUG
import Foundation

enum ProductCameraBracketPerfBucket: String, Equatable, Sendable {
    case focus
    case capture
    case analysis
    case diagnostics
    case restore
}

struct ProductCameraBracketPerfStage: Equatable, Sendable {
    var name: String
    var bucket: ProductCameraBracketPerfBucket
    var startMs: Int
    var durationMs: Int
    var frameIndex: Int?
    var onCriticalPath: Bool
    var nested: Bool
}

struct ProductCameraBracketFramePerf: Equatable, Sendable {
    var index: Int
    var role: String
    var focusMs: Int
    var settleMs: Int
    var captureMs: Int
    var analysisMs: Int
}

struct ProductCameraBracketPerfSummary: Equatable, Sendable {
    var stages: [ProductCameraBracketPerfStage]
    var frames: [ProductCameraBracketFramePerf]
    var captureMs: Int
    var focusMs: Int
    var analysisMs: Int
    var diagnosticsMs: Int
    var restoreMs: Int
    var userVisibleMs: Int
    var totalMs: Int

    /// Exclusive critical-path buckets. Nested and off-path stages are omitted.
    var exclusiveCriticalPathMs: Int {
        captureMs + focusMs + analysisMs + diagnosticsMs + restoreMs
    }
}

struct ProductCameraBracketPerfAccumulator: Sendable {
    private(set) var startedAt: TimeInterval = 0
    private(set) var stages: [ProductCameraBracketPerfStage] = []
    private var open: [String: (start: TimeInterval, bucket: ProductCameraBracketPerfBucket, frame: Int?, nested: Bool)] = [:]
    private var openFocus = 0
    private var openCapture = 0
    private var frames: [Int: ProductCameraBracketFramePerf] = [:]

    mutating func beginSequence(at timestamp: TimeInterval) {
        startedAt = timestamp
        stages = []
        open = [:]
        openFocus = 0
        openCapture = 0
        frames = [:]
    }

    mutating func begin(
        _ name: String,
        bucket: ProductCameraBracketPerfBucket,
        at timestamp: TimeInterval,
        frameIndex: Int? = nil,
        nested: Bool = false
    ) {
        open[name] = (timestamp, bucket, frameIndex, nested)
        if !nested {
            switch bucket {
            case .focus: openFocus += 1
            case .capture: openCapture += 1
            case .analysis, .diagnostics, .restore: break
            }
        }
    }

    @discardableResult
    mutating func end(
        _ name: String,
        at timestamp: TimeInterval,
        onCriticalPath: Bool? = nil
    ) -> Int {
        guard let opened = open.removeValue(forKey: name) else { return 0 }
        let duration = max(0, Int(((timestamp - opened.start) * 1000).rounded()))
        let critical: Bool
        if let onCriticalPath {
            critical = onCriticalPath
        } else if opened.bucket == .analysis {
            critical = openFocus == 0 && openCapture == 0
        } else {
            critical = !opened.nested
        }
        if !opened.nested {
            switch opened.bucket {
            case .focus: openFocus = max(0, openFocus - 1)
            case .capture: openCapture = max(0, openCapture - 1)
            case .analysis, .diagnostics, .restore: break
            }
        }
        let startMs = max(0, Int(((opened.start - startedAt) * 1000).rounded()))
        stages.append(
            ProductCameraBracketPerfStage(
                name: name,
                bucket: opened.bucket,
                startMs: startMs,
                durationMs: duration,
                frameIndex: opened.frame,
                onCriticalPath: critical,
                nested: opened.nested
            )
        )
        addFrameContribution(frameIndex: opened.frame, bucket: opened.bucket, durationMs: duration, nested: opened.nested)
        ProductCameraFoundationTelemetry.logBracketPerf(
            "STAGE",
            "name=\(name) durationMs=\(duration) bucket=\(opened.bucket.rawValue) critical=\(critical) frame=\(opened.frame.map(String.init) ?? "-")"
        )
        return duration
    }

    mutating func recordCompleted(
        _ name: String,
        bucket: ProductCameraBracketPerfBucket,
        durationMs: Int,
        at timestamp: TimeInterval,
        frameIndex: Int? = nil,
        nested: Bool = false
    ) {
        let startMs = max(0, Int(((timestamp - startedAt) * 1000).rounded()) - max(0, durationMs))
        stages.append(
            ProductCameraBracketPerfStage(
                name: name,
                bucket: bucket,
                startMs: max(0, startMs),
                durationMs: max(0, durationMs),
                frameIndex: frameIndex,
                onCriticalPath: !nested,
                nested: nested
            )
        )
        addFrameContribution(frameIndex: frameIndex, bucket: bucket, durationMs: max(0, durationMs), nested: nested)
        ProductCameraFoundationTelemetry.logBracketPerf(
            "STAGE",
            "name=\(name) durationMs=\(max(0, durationMs)) bucket=\(bucket.rawValue) critical=\(!nested) frame=\(frameIndex.map(String.init) ?? "-")"
        )
    }

    mutating func noteFrame(index: Int, role: String) {
        var frame = frames[index] ?? ProductCameraBracketFramePerf(
            index: index,
            role: role,
            focusMs: 0,
            settleMs: 0,
            captureMs: 0,
            analysisMs: 0
        )
        frame.role = role
        frames[index] = frame
    }

    mutating func noteFrameSettle(index: Int, durationMs: Int) {
        var frame = frames[index] ?? ProductCameraBracketFramePerf(
            index: index,
            role: "",
            focusMs: 0,
            settleMs: 0,
            captureMs: 0,
            analysisMs: 0
        )
        frame.settleMs += max(0, durationMs)
        frames[index] = frame
    }

    func summary(
        userVisibleMs: Int,
        totalMs: Int
    ) -> ProductCameraBracketPerfSummary {
        var captureMs = 0
        var focusMs = 0
        var analysisMs = 0
        var diagnosticsMs = 0
        var restoreMs = 0
        for stage in stages where stage.onCriticalPath && !stage.nested {
            switch stage.bucket {
            case .capture: captureMs += stage.durationMs
            case .focus: focusMs += stage.durationMs
            case .analysis: analysisMs += stage.durationMs
            case .diagnostics: diagnosticsMs += stage.durationMs
            case .restore: restoreMs += stage.durationMs
            }
        }
        let orderedFrames = frames.keys.sorted().compactMap { frames[$0] }
        for frame in orderedFrames {
            ProductCameraFoundationTelemetry.logBracketPerf(
                "FRAME",
                "index=\(frame.index) role=\(frame.role) focusMs=\(frame.focusMs) settleMs=\(frame.settleMs) captureMs=\(frame.captureMs) analysisMs=\(frame.analysisMs)"
            )
        }
        ProductCameraFoundationTelemetry.logBracketPerf(
            "SUMMARY",
            "captureMs=\(captureMs) focusMs=\(focusMs) analysisMs=\(analysisMs) diagnosticsMs=\(diagnosticsMs) restoreMs=\(restoreMs) userVisibleMs=\(userVisibleMs) totalMs=\(totalMs)"
        )
        return ProductCameraBracketPerfSummary(
            stages: stages,
            frames: orderedFrames,
            captureMs: captureMs,
            focusMs: focusMs,
            analysisMs: analysisMs,
            diagnosticsMs: diagnosticsMs,
            restoreMs: restoreMs,
            userVisibleMs: userVisibleMs,
            totalMs: totalMs
        )
    }

    private mutating func addFrameContribution(
        frameIndex: Int?,
        bucket: ProductCameraBracketPerfBucket,
        durationMs: Int,
        nested: Bool
    ) {
        guard let frameIndex, !nested else { return }
        var frame = frames[frameIndex] ?? ProductCameraBracketFramePerf(
            index: frameIndex,
            role: "",
            focusMs: 0,
            settleMs: 0,
            captureMs: 0,
            analysisMs: 0
        )
        switch bucket {
        case .focus: frame.focusMs += durationMs
        case .capture: frame.captureMs += durationMs
        case .analysis: frame.analysisMs += durationMs
        case .diagnostics, .restore: break
        }
        frames[frameIndex] = frame
    }
}

extension ProductCameraFoundationTelemetry {
    static func logBracketPerf(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationBracketPerf] %@", event)
        } else {
            NSLog("[CameraFoundationBracketPerf] %@ %@", event, fields)
        }
    }
}
#endif
