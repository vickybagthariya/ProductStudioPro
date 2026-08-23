#if DEBUG
import Darwin
import Foundation
import os.signpost
import UIKit

enum ProductCameraFoundationTelemetry {
    static let signpostLog = OSLog(subsystem: "com.productstudiopro.debug", category: "CameraFoundation")

    static func log(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundation] %@", event)
        } else {
            NSLog("[CameraFoundation] %@ %@", event, fields)
        }
    }

    static func logFocus(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationFocus] %@", event)
        } else {
            NSLog("[CameraFoundationFocus] %@ %@", event, fields)
        }
    }

    static func logExposure(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationExposure] %@", event)
        } else {
            NSLog("[CameraFoundationExposure] %@ %@", event, fields)
        }
    }

    static func logShare(_ event: String, _ fields: String = "") {
        logExport(event, fields)
    }

    static func logExport(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationExport] %@", event)
        } else {
            NSLog("[CameraFoundationExport] %@ %@", event, fields)
        }
    }

    static func logUI(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationUI] %@", event)
        } else {
            NSLog("[CameraFoundationUI] %@ %@", event, fields)
        }
    }

    static func logBracket(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationBracket] %@", event)
        } else {
            NSLog("[CameraFoundationBracket] %@ %@", event, fields)
        }
    }

    static func logFusion(_ event: String, _ fields: String = "") {
        if fields.isEmpty {
            NSLog("[CameraFoundationFusion] %@", event)
        } else {
            NSLog("[CameraFoundationFusion] %@ %@", event, fields)
        }
    }

    static func logFusionMemory(_ event: String, _ fields: String = "") {
        NSLog(
            "[CameraFoundationFusion] MEMORY %@ residentMB=%.1f %@",
            event,
            observedResidentMegabytes(),
            fields
        )
    }

    static func logBracketMemory(_ event: String, _ fields: String = "") {
        NSLog(
            "[CameraFoundationBracket] MEMORY %@ residentMB=%.1f %@",
            event,
            observedResidentMegabytes(),
            fields
        )
    }

    static func logMemory(_ event: String, _ fields: String = "") {
        let observed = observedResidentMegabytes()
        let available = availableMegabytes()
        NSLog(
            "[CameraFoundationMemory] %@ observedResidentMB=%.1f availableMB=%.1f %@",
            event,
            observed,
            available,
            fields
        )
    }

    static func logPerf(_ event: String, elapsedMs: Int, _ fields: String = "") {
        NSLog("[CameraFoundationPerf] %@ elapsedMs=%d %@", event, elapsedMs, fields)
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
}
#endif
