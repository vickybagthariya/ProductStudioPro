#if DEBUG
import Foundation
import UIKit
import Darwin

/// DEBUG memory / timing telemetry for high-resolution export passes.
enum HighResExportMemory {
    enum Stage: String {
        case begin = "BEGIN"
        case sourceLoaded = "SOURCE_LOADED"
        case maskLoaded = "MASK_LOADED"
        case compositeDone = "COMPOSITE_DONE"
        case loupeDone = "LOUPE_DONE"
        case complete = "COMPLETE"
    }

    static func log(
        stage: Stage,
        productID: UUID,
        requestSize: (width: Int, height: Int),
        sourceSize: CGSize? = nil,
        foregroundSize: CGSize? = nil,
        elapsedMs: Int? = nil
    ) {
        let short = String(productID.uuidString.prefix(8))
        let req = ImageAssetPipeline.formatDimensions(requestSize.width, requestSize.height)
        var parts: [String] = [
            "[HighResExportMemory] \(stage.rawValue)",
            "PRODUCT=\(short)",
            "REQUEST=\(req)"
        ]
        if let sourceSize {
            parts.append("SOURCE=\(ImageAssetPipeline.formatDimensions(Int(sourceSize.width), Int(sourceSize.height)))")
            parts.append("SOURCE_MB≈\(estimateMB(width: sourceSize.width, height: sourceSize.height))")
        }
        if let foregroundSize {
            parts.append("FOREGROUND=\(ImageAssetPipeline.formatDimensions(Int(foregroundSize.width), Int(foregroundSize.height)))")
            parts.append("FG_MB≈\(estimateMB(width: foregroundSize.width, height: foregroundSize.height))")
        }
        if stage == .begin || stage == .complete {
            let outW = CGFloat(requestSize.width)
            let outH = CGFloat(requestSize.height)
            parts.append("OUTPUT_MB≈\(estimateMB(width: outW, height: outH))")
        }
        if let elapsedMs {
            parts.append("ELAPSED_MS=\(elapsedMs)")
        }
        print(parts.joined(separator: " "))
    }

    private static func estimateMB(width: CGFloat, height: CGFloat) -> String {
        let bytes = width * height * 4
        let mb = Double(bytes) / (1024 * 1024)
        return String(format: "%.1f", mb)
    }

    static func logBatchCheckpoint(completed: Int, total: Int) {
        let availableMB = Double(os_proc_available_memory()) / (1024 * 1024)
        print(String(format: "[HighResExportMemory] BATCH checkpoint=%d/%d availMB≈%.0f", completed, total, availableMB))
    }
}
#endif
