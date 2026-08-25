import Darwin
import Foundation
import os.signpost
import UIKit

enum ProductCameraFoundationTelemetry {
    static let signpostLog = OSLog(subsystem: "com.productstudiopro.debug", category: "CameraFoundation")

    static func log(_ event: String, _ fields: String = "") {
        emit("[CameraFoundation]", event, fields)
    }

    static func logFocus(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationFocus]", event, fields)
    }

    static func logExposure(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationExposure]", event, fields)
    }

    static func logShare(_ event: String, _ fields: String = "") {
        logExport(event, fields)
    }

    static func logExport(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationExport]", event, fields)
    }

    static func logUI(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationUI]", event, fields)
    }

    static func logBracket(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationBracket]", event, fields)
    }

    static func logFusion(_ event: String, _ fields: String = "") {
        emit("[CameraFoundationFusion]", event, fields)
    }

    static func logFusionMemory(_ event: String, _ fields: String = "") {
#if DEBUG
        NSLog(
            "[CameraFoundationFusion] MEMORY %@ residentMB=%.1f %@",
            event,
            observedResidentMegabytes(),
            fields
        )
#else
        _ = (event, fields)
#endif
    }

    static func logBracketMemory(_ event: String, _ fields: String = "") {
#if DEBUG
        NSLog(
            "[CameraFoundationBracket] MEMORY %@ residentMB=%.1f %@",
            event,
            observedResidentMegabytes(),
            fields
        )
#else
        _ = (event, fields)
#endif
    }

    static func logMemory(_ event: String, _ fields: String = "") {
#if DEBUG
        let observed = observedResidentMegabytes()
        let available = availableMegabytes()
        NSLog(
            "[CameraFoundationMemory] %@ observedResidentMB=%.1f availableMB=%.1f %@",
            event,
            observed,
            available,
            fields
        )
#else
        _ = (event, fields)
#endif
    }

    static func logPerf(_ event: String, elapsedMs: Int, _ fields: String = "") {
#if DEBUG
        NSLog("[CameraFoundationPerf] %@ elapsedMs=%d %@", event, elapsedMs, fields)
#else
        _ = (event, elapsedMs, fields)
#endif
    }

    static func threadCategory(sessionQueue: DispatchQueue? = nil) -> String {
        if Thread.isMainThread { return "main" }
        if let sessionQueue {
            let label = String(cString: __dispatch_queue_get_label(nil))
            if label == sessionQueue.label { return "sessionQueue" }
        }
        let label = String(cString: __dispatch_queue_get_label(nil))
        return label.isEmpty ? "other" : label
    }

    /// Observed process resident size. Not an estimate of a decoded bitmap.
    static func observedResidentBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), rebound, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(info.resident_size) : 0
    }

    static func observedResidentMegabytes() -> Double {
        Double(observedResidentBytes()) / (1024 * 1024)
    }

    static func availableMegabytes() -> Double {
        Double(os_proc_available_memory()) / (1024 * 1024)
    }

    private static func emit(_ prefix: String, _ event: String, _ fields: String) {
#if DEBUG
        if fields.isEmpty {
            NSLog("%@ %@", prefix, event)
        } else {
            NSLog("%@ %@ %@", prefix, event, fields)
        }
#else
        _ = (prefix, event, fields)
#endif
    }
}
