#if DEBUG
import Foundation
import UIKit

/// Nested timing + allocation logging for export composite — DEBUG only.
enum CompositePerf {
    /// Controlled diagnostic matrix presets (A–G). Set before export; does not mutate product state.
    enum DiagnosticPreset: String, CaseIterable, Sendable {
        case plainWhiteNoEffects = "A"
        case whiteWithShadow = "B"
        case backgroundOnly = "C"
        case polishOnly = "D"
        case toneFilterOnly = "E"
        case brandMarkOnly = "F"
        case fullRecipe = "G"
    }

    struct DiagnosticOverrides: Sendable {
        var polishEnabled: Bool?
        var studioShadow: SoftSyntheticShadowSettings?
        var photoFilter: ExportPhotoFilter?
        var adjustAutoEnhance: Bool?
        var toneAdjustments: ManualToneAdjustments?
        var applyBrandMark: Bool?
        var skipSubjectDraw: Bool = false
    }

    /// When non-nil, `processHighResolutionExport` applies these overrides for one export.
    static var diagnosticPreset: DiagnosticPreset?
    static var diagnosticOverrides: DiagnosticOverrides?

    static func overrides(for preset: DiagnosticPreset) -> DiagnosticOverrides {
        switch preset {
        case .plainWhiteNoEffects:
            return DiagnosticOverrides(
                polishEnabled: false,
                studioShadow: .off,
                photoFilter: ExportPhotoFilter.none,
                adjustAutoEnhance: false,
                toneAdjustments: .neutral,
                applyBrandMark: false
            )
        case .whiteWithShadow:
            return DiagnosticOverrides(
                polishEnabled: false,
                studioShadow: .studioDefault,
                photoFilter: ExportPhotoFilter.none,
                adjustAutoEnhance: false,
                toneAdjustments: .neutral,
                applyBrandMark: false
            )
        case .backgroundOnly:
            return DiagnosticOverrides(
                polishEnabled: false,
                studioShadow: .off,
                photoFilter: ExportPhotoFilter.none,
                adjustAutoEnhance: false,
                toneAdjustments: .neutral,
                applyBrandMark: false,
                skipSubjectDraw: true
            )
        case .polishOnly:
            return DiagnosticOverrides(
                polishEnabled: true,
                studioShadow: .off,
                photoFilter: ExportPhotoFilter.none,
                adjustAutoEnhance: false,
                toneAdjustments: .neutral,
                applyBrandMark: false
            )
        case .toneFilterOnly:
            return DiagnosticOverrides(
                polishEnabled: false,
                studioShadow: .off,
                photoFilter: nil,
                adjustAutoEnhance: nil,
                toneAdjustments: nil,
                applyBrandMark: false
            )
        case .brandMarkOnly:
            return DiagnosticOverrides(
                polishEnabled: false,
                studioShadow: .off,
                photoFilter: ExportPhotoFilter.none,
                adjustAutoEnhance: false,
                toneAdjustments: .neutral,
                applyBrandMark: true
            )
        case .fullRecipe:
            return DiagnosticOverrides()
        }
    }

    final class Trace: @unchecked Sendable {
        private let started = CFAbsoluteTimeGetCurrent()
        private var lastMark = CFAbsoluteTimeGetCurrent()
        private var stages: [(name: String, ms: Int)] = []
        private let lock = NSLock()
        private let threadLabel: String

        init() {
            threadLabel = Thread.isMainThread ? "main" : "background"
            log("BEGIN thread=\(threadLabel)")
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

        func finish(extra: String = "") {
            lock.lock()
            let totalMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
            let breakdown = stages.map { "\($0.name)=\($0.ms)" }.joined(separator: " ")
            lock.unlock()
            if extra.isEmpty {
                log("TOTAL ms=\(totalMs) \(breakdown)")
            } else {
                log("TOTAL ms=\(totalMs) \(extra) \(breakdown)")
            }
        }

        private func log(_ message: String) {
            print("[CompositePerf] \(message)")
        }
    }

    private static let activeLock = NSLock()
    private static var active: Trace?

    static func begin() -> Trace {
        let trace = Trace()
        activeLock.lock()
        active = trace
        activeLock.unlock()
        return trace
    }

    static func mark(_ stage: String, extra: String = "") {
        activeLock.lock()
        let trace = active
        activeLock.unlock()
        trace?.mark(stage, extra: extra)
    }

    static func finish(extra: String = "") {
        activeLock.lock()
        let trace = active
        active = nil
        activeLock.unlock()
        trace?.finish(extra: extra)
    }

    static func logAlloc(_ name: String, _ image: UIImage?) {
        guard let image else { return }
        let size = ImageProcessor.normalizedPixelSize(of: image)
        let w = Int(size.width.rounded())
        let h = Int(size.height.rounded())
        let mb = (Double(w * h) * 4.0) / (1024.0 * 1024.0)
        print(String(format: "[CompositeAlloc] %@ %d×%d ≈%.1fMB", name, w, h, mb))
    }
}
#endif
