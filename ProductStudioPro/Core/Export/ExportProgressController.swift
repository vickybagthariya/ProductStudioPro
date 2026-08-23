import Foundation
import SwiftUI

enum ExportJobKind: Equatable, Sendable {
    case images(format: ExportImageFormat, includeCSV: Bool)
    case zipPackage
    case csvOnly
}

enum ExportProgressPhase: Equatable {
    case preparingImages
    case packaging(String)
    case complete
    case openingShare
    case cancelled
}

@MainActor
final class ExportProgressController: ObservableObject {
    static let fastCompletionThreshold: TimeInterval = 0.35
    static let completionDisplayDuration: TimeInterval = 0.65
    static let openingShareHandoffDuration: TimeInterval = 0.15
    static let maxShareHandoffWaitDuration: TimeInterval = 0.8
    static let minimumSamplesForETA = 2
    static let maxETASamples = 5

    @Published var isPresented = false
    @Published private(set) var showShareHandoffOverlay = false
    @Published private(set) var phase: ExportProgressPhase = .preparingImages
    @Published private(set) var completedCount = 0
    @Published private(set) var totalCount = 0
    @Published private(set) var configurationLine = ""
    @Published private(set) var statusLine = "Exporting…"
    @Published private(set) var accumulatedBytes = 0
    @Published private(set) var estimatedTotalBytes: Int?
    @Published private(set) var showMixedResolutionNote = false
    @Published private(set) var completionSummaryLine = ""
    @Published private(set) var completionDetailLine = ""
    @Published private(set) var showCompletionCheckmark = false

    let cancellation = ExportCancellationSource()

    private var itemDurations: [TimeInterval] = []
    private var smoothedETA: TimeInterval?
    private var batchStartedAt: CFAbsoluteTime?
    private var exportTask: Task<Void, Never>?
    private var shareSheetDidPresent = false
    private var shareHandoffWaiters: [CheckedContinuation<Void, Never>] = []

    var primaryTitle: String {
        switch phase {
        case .preparingImages:
            return "Exporting"
        case .packaging:
            return "Packaging"
        case .complete:
            return "Export Ready"
        case .openingShare:
            return "Opening Share"
        case .cancelled:
            return "Export Cancelled"
        }
    }

    var exportingCountLabel: String {
        let current: Int = {
            switch phase {
            case .preparingImages:
                return min(max(completedCount + 1, 1), max(totalCount, 1))
            case .packaging, .complete, .openingShare:
                return max(totalCount, 1)
            case .cancelled:
                return max(completedCount, 0)
            }
        }()
        return "Exporting \(current) of \(max(totalCount, 1))"
    }

    var progressFraction: Double {
        guard totalCount > 0 else { return 0 }
        switch phase {
        case .preparingImages:
            return Double(completedCount) / Double(totalCount)
        case .packaging, .complete, .openingShare:
            return 1
        case .cancelled:
            return completedCount > 0 ? Double(completedCount) / Double(max(totalCount, 1)) : 0
        }
    }

    var progressPercent: Int {
        Int((progressFraction * 100).rounded())
    }

    var isPackaging: Bool {
        if case .packaging = phase { return true }
        return false
    }

    var isOpeningShare: Bool {
        if case .openingShare = phase { return true }
        return false
    }

    var etaLabel: String? {
        guard phase == .preparingImages, completedCount >= Self.minimumSamplesForETA else { return nil }
        guard let smoothedETA, smoothedETA > 0 else { return nil }
        if smoothedETA < 5 { return "Finishing…" }
        if smoothedETA < 60 {
            return "About \(Int(smoothedETA.rounded())) sec remaining"
        }
        let minutes = max(1, Int((smoothedETA / 60).rounded()))
        return "About \(minutes) min remaining"
    }

    var optionalSizeLine: String? {
        if accumulatedBytes > 0 {
            let actual = ExportSizeEstimator.formattedActualTotal(accumulatedBytes, imageCount: max(completedCount, 1))
            if let estimatedTotalBytes, estimatedTotalBytes > accumulatedBytes, phase == .preparingImages {
                return "Estimated total ~\(ExportSizeEstimator.formattedByteCount(estimatedTotalBytes))"
            }
            if phase == .complete || phase == .openingShare {
                return actual
            }
        } else if let estimatedTotalBytes, phase == .preparingImages {
            return "Estimated total ~\(ExportSizeEstimator.formattedByteCount(estimatedTotalBytes))"
        }
        return nil
    }

    var showsCancelButton: Bool {
        switch phase {
        case .preparingImages, .packaging:
            return true
        case .complete, .openingShare, .cancelled:
            return false
        }
    }

    func begin(
        products: [CapturedProduct],
        configuration: ExportConfiguration,
        job: ExportJobKind
    ) {
        exportTask?.cancel()
        cancellation.reset()
        resetShareHandoffState()

        totalCount = {
            switch job {
            case .csvOnly:
                return 1
            default:
                return max(1, products.count)
            }
        }()
        completedCount = 0
        accumulatedBytes = 0
        itemDurations.removeAll()
        smoothedETA = nil
        batchStartedAt = CFAbsoluteTimeGetCurrent()
        phase = .preparingImages
        showCompletionCheckmark = false
        showMixedResolutionNote = products.count > 1
            && products.contains { !HighResExportEligibility.canUseHighResolutionSourceRender(for: $0) }

        if let sample = products.first {
            let meta = configuration.effectiveMetadata(for: sample)
            configurationLine = "\(meta.resolutionPreset.displayName) · \(meta.dimensionLabel) · \(meta.qualityPreset.qualityLabel)"
        } else {
            configurationLine = "\(configuration.resolutionPreset.displayName) · \(configuration.qualityPreset.qualityLabel)"
        }

        estimatedTotalBytes = ExportSizeEstimator.estimatedBatchBytes(
            products: products,
            configuration: configuration,
            format: exportFormat(for: job)
        )

        statusLine = "Exporting image 1…"
        isPresented = true
    }

    func recordItemStarted(index: Int) {
        let displayIndex = min(index + 1, max(totalCount, 1))
        statusLine = "Exporting image \(displayIndex)…"
    }

    func recordItemFinished(bytes: Int, duration: TimeInterval, path: String?) {
        completedCount += 1
        accumulatedBytes += bytes
        itemDurations.append(duration)
        if itemDurations.count > Self.maxETASamples {
            itemDurations.removeFirst()
        }
        updateETA()

        #if DEBUG
        BatchExportTelemetry.itemFinished(
            index: completedCount,
            total: totalCount,
            bytes: bytes,
            durationMs: Int((duration * 1000).rounded()),
            path: path
        )
        #endif

        if completedCount < totalCount {
            statusLine = "Exporting image \(completedCount + 1)…"
        } else {
            statusLine = "Images exported \(completedCount)/\(totalCount)"
        }
    }

    func beginPackaging(_ message: String) {
        phase = .packaging(message)
        statusLine = message
        smoothedETA = nil
    }

    func addPackagedBytes(_ bytes: Int) {
        accumulatedBytes = bytes
    }

    func finishSuccess(
        result: ExportManager.ExportBatchResult,
        configuration: ExportConfiguration,
        then proceed: @escaping () -> Void
    ) {
        let elapsed = batchStartedAt.map { CFAbsoluteTimeGetCurrent() - $0 } ?? 0
        accumulatedBytes = result.totalEncodedBytes

        completionSummaryLine = result.imageCount > 1
            ? "\(result.imageCount) images"
            : "1 image"
        completionDetailLine = [
            configurationLine,
            ExportSizeEstimator.formattedActualTotal(result.totalEncodedBytes, imageCount: max(result.imageCount, 1))
        ].joined(separator: "\n")

        #if DEBUG
        BatchExportTelemetry.complete(
            count: result.imageCount,
            totalMs: Int((elapsed * 1000).rounded()),
            totalBytes: result.totalEncodedBytes,
            cancelled: result.wasCancelled
        )
        #endif

        let isFastSingle = elapsed < Self.fastCompletionThreshold && result.imageCount <= 1
        if isFastSingle {
            beginShareHandoff(proceed: proceed)
            exportTask = Task {
                await waitForShareSheetPresentation()
                guard !Task.isCancelled else { return }
                resetForNextExport()
            }
            return
        }

        phase = .complete
        showCompletionCheckmark = true
        statusLine = "Export ready"
        exportTask = Task {
            try? await Task.sleep(nanoseconds: UInt64(Self.completionDisplayDuration * 1_000_000_000))
            guard !Task.isCancelled else { return }

            beginShareHandoff(proceed: proceed)
            await waitForShareSheetPresentation()
            guard !Task.isCancelled else { return }
            resetForNextExport()
        }
    }

    func notifyShareSheetPresented() {
        guard showShareHandoffOverlay || phase == .openingShare else { return }
        shareSheetDidPresent = true
        showShareHandoffOverlay = false
        resumeShareHandoffWaiters()
    }

    private func beginShareHandoff(proceed: @escaping () -> Void) {
        showCompletionCheckmark = false
        phase = .openingShare
        statusLine = "Opening share…"
        shareSheetDidPresent = false
        proceed()
        showShareHandoffOverlay = true
        isPresented = false
    }

    private func waitForShareSheetPresentation() async {
        try? await Task.sleep(nanoseconds: UInt64(Self.openingShareHandoffDuration * 1_000_000_000))
        if shareSheetDidPresent {
            return
        }

        let remaining = max(0, Self.maxShareHandoffWaitDuration - Self.openingShareHandoffDuration)
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            shareHandoffWaiters.append(continuation)
            Task {
                try? await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000))
                resumeShareHandoffWaiters()
            }
        }
        showShareHandoffOverlay = false
    }

    private func resumeShareHandoffWaiters() {
        let waiters = shareHandoffWaiters
        shareHandoffWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func resetShareHandoffState() {
        shareSheetDidPresent = false
        showShareHandoffOverlay = false
        resumeShareHandoffWaiters()
    }

    func finishCancelled(cleanup: (() -> Void)? = nil) {
        phase = .cancelled
        statusLine = "Export cancelled"
        #if DEBUG
        BatchExportTelemetry.complete(
            count: completedCount,
            totalMs: batchStartedAt.map { Int((CFAbsoluteTimeGetCurrent() - $0) * 1000) } ?? 0,
            totalBytes: accumulatedBytes,
            cancelled: true
        )
        #endif
        exportTask?.cancel()
        resetShareHandoffState()
        cleanup?()
        Task {
            try? await Task.sleep(nanoseconds: 250_000_000)
            isPresented = false
            resetForNextExport()
        }
    }

    func requestCancel() {
        cancellation.requestCancel()
        statusLine = "Stopping after current image…"
    }

    func makeProgressBridge() -> ExportBatchProgressBridge {
        ExportBatchProgressBridge(controller: self)
    }

    private func resetForNextExport() {
        showCompletionCheckmark = false
        showShareHandoffOverlay = false
        phase = .preparingImages
    }

    private func updateETA() {
        guard completedCount >= Self.minimumSamplesForETA, !itemDurations.isEmpty else {
            smoothedETA = nil
            return
        }
        let average = itemDurations.reduce(0, +) / Double(itemDurations.count)
        let raw = average * Double(max(0, totalCount - completedCount))
        if let previous = smoothedETA {
            smoothedETA = previous * 0.65 + raw * 0.35
        } else {
            smoothedETA = raw
        }
    }

    private func exportFormat(for job: ExportJobKind) -> ExportImageFormat {
        switch job {
        case .images(let format, _): return format
        case .zipPackage: return .jpg
        case .csvOnly: return .jpg
        }
    }
}
