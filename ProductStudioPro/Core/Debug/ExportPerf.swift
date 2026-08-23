#if DEBUG
import Foundation

/// Stage timing for high-resolution export — DEBUG only.
enum ExportPerf {
    final class Trace: @unchecked Sendable {
        private let productShort: String
        private let requestLabel: String
        private let started = CFAbsoluteTimeGetCurrent()
        private var lastMark = CFAbsoluteTimeGetCurrent()
        private var stages: [(name: String, ms: Int)] = []
        private let lock = NSLock()

        init(productID: UUID, requestWidth: Int, requestHeight: Int) {
            productShort = String(productID.uuidString.prefix(8))
            requestLabel = "\(requestWidth)×\(requestHeight)"
            log("BEGIN product=\(productShort) request=\(requestLabel)")
        }

        func mark(_ stage: String, extra: String = "") {
            lock.lock()
            let now = CFAbsoluteTimeGetCurrent()
            let ms = Int(((now - lastMark) * 1000).rounded())
            lastMark = now
            stages.append((stage, ms))
            lock.unlock()
            if extra.isEmpty {
                log("\(stage) ms=\(ms)")
            } else {
                log("\(stage) ms=\(ms) \(extra)")
            }
        }

        func finish(path: String = "HIGH_RES_SOURCE") {
            lock.lock()
            let totalMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
            let breakdown = stages.map { "\($0.name)=\($0.ms)" }.joined(separator: " ")
            lock.unlock()
            log("TOTAL ms=\(totalMs) path=\(path) \(breakdown)")
        }

        private func log(_ message: String) {
            print("[ExportPerf] \(message)")
        }
    }

    private static let activeLock = NSLock()
    private static var active: Trace?

    static func begin(productID: UUID, requestWidth: Int, requestHeight: Int) -> Trace {
        let trace = Trace(productID: productID, requestWidth: requestWidth, requestHeight: requestHeight)
        activeLock.lock()
        active = trace
        activeLock.unlock()
        return trace
    }

    static func markActive(_ stage: String, extra: String = "") {
        activeLock.lock()
        let trace = active
        activeLock.unlock()
        trace?.mark(stage, extra: extra)
    }

    static func finishActive(path: String = "HIGH_RES_SOURCE") {
        activeLock.lock()
        let trace = active
        active = nil
        activeLock.unlock()
        trace?.finish(path: path)
    }

    static func clearActive() {
        activeLock.lock()
        active = nil
        activeLock.unlock()
    }
}
#endif
