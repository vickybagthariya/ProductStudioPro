#if DEBUG
import Foundation

enum BatchExportTelemetry {
    private static var batchStart: CFAbsoluteTime?
    private static var configurationLine = ""
    private static var itemIndex = 0

    static func begin(
        count: Int,
        configuration: ExportConfiguration,
        format: ExportImageFormat
    ) {
        batchStart = CFAbsoluteTimeGetCurrent()
        itemIndex = 0
        let longEdge = configuration.requestedLongEdge()
        configurationLine = "resolution=\(longEdge) quality=\(String(format: "%.2f", configuration.jpegQuality)) format=\(format.fileExtension)"
        print("[BatchExport] BEGIN count=\(count) \(configurationLine)")
    }

    static func itemFinished(
        index: Int,
        total: Int,
        bytes: Int,
        durationMs: Int,
        path: String?
    ) {
        itemIndex = index
        let pathLabel = path ?? "UNKNOWN"
        print("[BatchExport] ITEM \(index)/\(total) PATH=\(pathLabel) MS=\(durationMs) BYTES=\(bytes)")
        #if DEBUG
        if index % 10 == 0 || index == total {
            HighResExportMemory.logBatchCheckpoint(completed: index, total: total)
        }
        #endif
    }

    static func complete(
        count: Int,
        totalMs: Int,
        totalBytes: Int,
        cancelled: Bool
    ) {
        let avg = count > 0 ? totalMs / count : 0
        print(
            "[BatchExport] COMPLETE COUNT=\(count) TOTAL_MS=\(totalMs) AVG_MS=\(avg) TOTAL_BYTES=\(totalBytes) CANCELLED=\(cancelled ? "yes" : "no")"
        )
        batchStart = nil
    }
}
#endif
