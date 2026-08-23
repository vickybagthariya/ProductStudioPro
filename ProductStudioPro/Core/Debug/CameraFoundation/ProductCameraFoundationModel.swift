#if DEBUG
import AVFoundation
import SwiftUI
import UIKit

@MainActor
final class ProductCameraFoundationModel: ObservableObject {
    @Published private(set) var lifecycleState: ProductCameraLifecycleState = .idle
    @Published private(set) var authorization: AVAuthorizationStatus = .notDetermined
    @Published private(set) var previewAvailable = false
    @Published private(set) var shutterEnabled = false
    @Published private(set) var captureInProgress = false
    @Published private(set) var shutterFeedbackToken = 0
    @Published private(set) var lastShutterFeedbackID: UUID?
    @Published private(set) var latestThumbnail: UIImage?
    @Published private(set) var statusText = "Opening lab…"
    @Published private(set) var userError: String?
    @Published private(set) var isInterrupted = false
    @Published private(set) var previewSession: AVCaptureSession?
    @Published private(set) var controls = ProductCameraLabControls.idle
    @Published private(set) var focusReticleNormalized: CGPoint?
    @Published private(set) var focusReticleToken = UUID()
    @Published private(set) var focusPlanes: [ProductCameraFocusPlaneItem] = []
    @Published var diagnosticsExpanded = false
    @Published var manualSliderPosition: Float = 0.5
    @Published var draftExposureBias: Float = 0
    @Published private(set) var chrome = ProductCameraLabChromeState()
    @Published private(set) var isExporting = false
    @Published private(set) var lastExportError: String?
    @Published private(set) var lastExportResult: String?
    @Published private(set) var canRetryExport = false
    @Published private(set) var adaptiveProgress: Double = 0
    @Published private(set) var isAdaptiveSequenceActive = false
    @Published private(set) var isPreparingAdaptiveDiagnostics = false
    @Published private(set) var bracketCompletionFeedbackToken = 0
    @Published private(set) var fusionCompare: ProductCameraFusionCompareState?
    @Published var isFusionComparePresented = false
    @Published var forceValidationTimeoutEnabled = false

    private var service: ProductCaptureService?
    private var didLogOpen = false
    private var exportCompletion: CheckedContinuation<Void, Never>?
    private var pendingPartialExport = false
    private var stagedExport: ProductCameraStagedExport?
    let exportPresenter = ProductCameraFoundationExportPresenter()
    weak var hostViewController: UIViewController?

    var isSharing: Bool { isExporting }
    var lastShareError: String? { lastExportError }
    var stagedExportURL: URL? { stagedExport?.url }
    var isControlDeckExpanded: Bool { chrome.isExpanded }
    var selectedControl: ProductCameraLabControlItem? { chrome.selected }
    var previewInteractiveOutsideDeck: Bool { chrome.previewInteractiveOutsideDeck }

    var showsSettingsAction: Bool {
        authorization == .denied || authorization == .restricted
    }

    var capturedModes: Set<ProductCameraCaptureMode> {
        var modes = Set(focusPlanes.map(\.captureMode))
        for record in ProductCameraFocusPlaneStore.currentRecords() {
            if let mode = ProductCameraCaptureMode.fromStored(record.captureMode) {
                modes.insert(mode)
            }
        }
        return modes
    }

    var isFocusComparisonComplete: Bool {
        ProductCameraCaptureMode.checklistModes.allSatisfy { capturedModes.contains($0) }
    }

    var checklistCapturedCount: Int {
        ProductCameraCaptureMode.checklistModes.filter { capturedModes.contains($0) }.count
    }

    var exportButtonTitle: String {
        let eligibility = exportEligibility
        if eligibility.blocksSaveForPendingDiagnostics {
            return "Preparing fusion…"
        }
        if !eligibility.hasExportableData {
            return "No test captures available"
        }
        if eligibility.sourceType == .adaptiveOnly {
            return adaptiveFusionSaveTitle
        }
        if isFocusComparisonComplete {
            return "Save Test Set (5/5)"
        }
        return "Save Partial Test Set (\(checklistCapturedCount)/5)"
    }

    var shareButtonTitle: String { exportButtonTitle }

    var canShareTestSet: Bool {
        let eligibility = exportEligibility
        return !isExporting
            && eligibility.hasExportableData
            && !eligibility.blocksSaveForPendingDiagnostics
    }

    private var exportEligibility: ProductCameraExportEligibility {
        ProductCameraExportEligibility.current(
            regularItemCount: max(focusPlanes.count, ProductCameraFocusPlaneStore.currentRecords().count),
            isPreparing: isPreparingAdaptiveDiagnostics
        )
    }

    private var adaptiveFusionSaveTitle: String {
        let id = fusionCompare?.sequenceID ?? exportEligibility.adaptiveSequenceID
        let analysis = id.flatMap { ProductCameraFusionStore.loadAnalysis(sequenceID: $0) }
        if let analysis, analysis.candidateAccepted, analysis.classification == .fusionImproved {
            return "Save Adaptive + Fusion Test ZIP"
        }
        return "Save Adaptive Test ZIP"
    }

    var fusionStatusLine: String {
        if exportEligibility.blocksSaveForPendingDiagnostics {
            return "Preparing fusion…"
        }
        guard let compare = fusionCompare else { return "" }
        if let reason = compare.fallbackReason, !reason.isEmpty {
            return "Fusion \(compare.classification.rawValue): \(reason)"
        }
        return "Fusion \(compare.classification.rawValue)"
    }

    var shareBlockedReason: String? {
        lastExportError
    }

    var compactStatusLabel: String {
        if controls.isAdaptiveSequenceActive || isAdaptiveSequenceActive {
            if !controls.adaptiveStatusText.isEmpty {
                return controls.adaptiveStatusText
            }
            return "Finding focus…"
        }
        if lifecycleState == .capturing || controls.isCapturing {
            return "Capturing…"
        }
        if controls.captureMode == .adaptive, controls.hasAdaptiveTarget {
            if controls.isSettling {
                return "Focusing…"
            }
            return "Adaptive target set"
        }
        if controls.isTapArmed {
            return "Tap Ready"
        }
        if controls.isSettling || controls.isManualFocusPending || controls.isLockPending {
            return "Focusing…"
        }
        if captureInProgress {
            return "Capturing…"
        }
        return "Ready"
    }

    var showsCollapsedFocusModeBadge: Bool {
        ProductCameraLabChromeMetrics.showsCollapsedFocusModeBadge(
            isExpanded: isControlDeckExpanded,
            captureMode: controls.captureMode
        )
    }

    var saveControlTitle: String {
        let eligibility = exportEligibility
        if eligibility.blocksSaveForPendingDiagnostics {
            return "Preparing fusion…"
        }
        if !eligibility.hasExportableData {
            return "No test captures available"
        }
        if eligibility.sourceType == .adaptiveOnly {
            return adaptiveFusionSaveTitle
        }
        if isFocusComparisonComplete {
            return "Save Test ZIP (5/5)"
        }
        return "Save Partial Test ZIP (\(checklistCapturedCount)/5)"
    }

    var saveControlStatus: String {
        if canRetryExport { return "Retry" }
        if lastExportResult == "Saved test ZIP." { return "Saved" }
        if exportPresenter.isPresenting { return "Saving…" }
        if isExporting { return "Preparing…" }
        if exportEligibility.blocksSaveForPendingDiagnostics {
            return "Preparing fusion…"
        }
        return saveControlTitle
    }

    var compactFocusModeTitle: String {
        controls.captureMode.planeItemLabel
    }

    var compactFocusModeShortTitle: String {
        controls.captureMode.segmentedTitle
    }

    var lockControlTitle: String {
        controls.isAEWBLocked ? "AE/WB Locked" : "Lock AE/WB"
    }

    var advancedTelemetryLine: String {
        let lens = ProductCameraFocusMath.formatLens(controls.lensPosition)
        let iso = String(format: "%.0f", controls.iso)
        let ms = String(format: "%.1f", controls.exposureDurationSeconds * 1000)
        let memory = String(format: "%.0f", ProductCameraFoundationTelemetry.observedResidentMegabytes())
        return "Lens \(lens)   ISO \(iso)   \(ms) ms   Memory \(memory) MB"
    }

    var missingChecklistSummary: String {
        ProductCameraCaptureMode.checklistModes
            .filter { !capturedModes.contains($0) }
            .map(\.missingChecklistTitle)
            .joined(separator: "/")
    }

    var focusStatusLine: String {
        controls.focusStatusLine(actualLens: controls.lensPosition)
    }

    func openLab() {
        if !didLogOpen {
            didLogOpen = true
            ProductCameraFoundationTelemetry.log("LAB_OPEN")
            ProductCameraFoundationTelemetry.logMemory("LAB_OPEN")
        }
        if service == nil {
            service = ProductCaptureService(observer: self)
        }
        service?.startLab()
    }

    @discardableResult
    func capture() -> Bool {
        guard shutterEnabled, !captureInProgress, !controls.shutterBlocked else { return false }
        shutterEnabled = false
        captureInProgress = true
        triggerShutterFeedback()
        service?.captureStill()
        return true
    }

    func noteShutterFeedbackEnded() {
        guard let id = lastShutterFeedbackID else { return }
        ProductCameraFoundationTelemetry.logUI("SHUTTER_FEEDBACK_END", "captureID=\(id.uuidString)")
    }

    func applyTap(layerPoint: CGPoint, devicePoint: CGPoint, viewSize: CGSize) {
        service?.applyTap(layerPoint: layerPoint, devicePoint: devicePoint, viewSize: viewSize)
    }

    func beginExposureBiasEdit() {
        service?.beginExposureBiasEdit()
    }

    func commitExposureBias(_ value: Float) {
        draftExposureBias = value
        service?.endExposureBiasEdit(value)
    }

    func lockAEWB() {
        service?.lockAEWB()
    }

    func unlockAEWB() {
        service?.unlockAEWB()
    }

    func setManualFocus(position: Float, label: String) {
        manualSliderPosition = ProductCameraFocusMath.clampLensPosition(position)
        service?.setManualFocus(position: position, label: label)
    }

    func restoreAutoFocus() {
        service?.restoreAutoFocus()
    }

    func selectDiagnosticMode(_ mode: ProductCameraCaptureMode) {
        switch mode {
        case .auto:
            restoreAutoFocus()
        case .tap:
            service?.selectTapMode()
        case .nearerManualPlane:
            setManualFocus(
                position: ProductCameraManualFocusPreset.nearerManualPlane.lensPosition,
                label: ProductCameraManualFocusPreset.nearerManualPlane.rawValue
            )
        case .middleManualPlane:
            setManualFocus(
                position: ProductCameraManualFocusPreset.middleManualPlane.lensPosition,
                label: ProductCameraManualFocusPreset.middleManualPlane.rawValue
            )
        case .fartherManualPlane:
            setManualFocus(
                position: ProductCameraManualFocusPreset.fartherManualPlane.lensPosition,
                label: ProductCameraManualFocusPreset.fartherManualPlane.rawValue
            )
        case .manual:
            break
        case .adaptive:
            service?.selectAdaptiveMode()
        }
    }

    func attachPreview(_ layer: AVCaptureVideoPreviewLayer) {
        service?.attachPreviewLayer(layer)
    }

    func toggleControlDeck() {
        var next = chrome
        next.toggle()
        chrome = next
    }

    func expandControlDeck() {
        var next = chrome
        next.expand()
        chrome = next
    }

    func collapseControlDeck() {
        var next = chrome
        next.collapse()
        chrome = next
    }

    func selectControl(_ item: ProductCameraLabControlItem) {
        var next = chrome
        next.select(item)
        chrome = next
    }

    func setAdvancedDisclosed(_ disclosed: Bool) {
        var next = chrome
        next.isAdvancedDisclosed = disclosed
        chrome = next
    }

    func presentAdvancedInspector() {
        var next = chrome
        next.isAdvancedInspectorPresented = true
        chrome = next
    }

    func dismissAdvancedInspector() {
        var next = chrome
        next.isAdvancedInspectorPresented = false
        chrome = next
    }

    func setForceValidationTimeoutEnabled(_ enabled: Bool) {
        forceValidationTimeoutEnabled = enabled
        ProductCameraFusionEngine.debugForceValidationTimeout = enabled
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_FORCE_TIMEOUT",
            "armed=\(enabled) source=labToggle"
        )
    }

    func requestExport() -> ProductCameraShareDecision {
        let eligibility = exportEligibility
        ProductCameraFoundationTelemetry.logExport("ELIGIBILITY", eligibility.eligibilityLogFields)
        ProductCameraFoundationTelemetry.logExport(
            "EXPORT_REQUEST",
            "itemCount=\(eligibility.regularItemCount) complete=\(isFocusComparisonComplete) \(eligibility.sourceLogFields)"
        )
        lastExportError = nil
        lastExportResult = nil
        canRetryExport = false
        guard !isExporting, !exportPresenter.isPresenting else {
            return .failed("Save already in progress.")
        }
        if eligibility.blocksSaveForPendingDiagnostics {
            statusText = "Preparing fusion…"
            ProductCameraFoundationTelemetry.logExport("EXPORT_REQUEST", "error=preparingDiagnostics")
            return .preparingDiagnostics
        }
        guard eligibility.hasExportableData else {
            let message = "No test captures available."
            lastExportError = message
            lastExportResult = "Save failed — \(message)"
            statusText = message
            ProductCameraFoundationTelemetry.logExport("EXPORT_REQUEST", "error=empty")
            return .empty
        }
        if eligibility.sourceType != .adaptiveOnly, !isFocusComparisonComplete {
            pendingPartialExport = true
            ProductCameraFoundationTelemetry.logExport("PARTIAL_CONFIRMATION")
            return .needsConfirmation(missing: missingChecklistSummary, itemCount: eligibility.regularItemCount)
        }
        return buildExportZip()
    }

    func requestShare() -> ProductCameraShareDecision {
        requestExport()
    }

    func confirmPartialExport() -> ProductCameraShareDecision {
        pendingPartialExport = false
        guard !isExporting, !exportPresenter.isPresenting else {
            return .failed("Save already in progress.")
        }
        if exportEligibility.blocksSaveForPendingDiagnostics {
            statusText = "Preparing fusion…"
            return .preparingDiagnostics
        }
        return buildExportZip()
    }

    func confirmPartialShare() -> ProductCameraShareDecision {
        confirmPartialExport()
    }

    func cancelPartialExport() {
        pendingPartialExport = false
        ProductCameraFoundationTelemetry.logExport("PARTIAL_CANCELLED")
    }

    func cancelPartialShare() {
        cancelPartialExport()
    }

    func beginShareTestSet() -> [URL]? {
        switch requestExport() {
        case .ready(let urls):
            return urls
        default:
            return nil
        }
    }

    func retryExport() -> ProductCameraShareDecision {
        if let staged = stagedExport, ProductCameraFocusPlaneStore.stagedExportIsValid(staged) {
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_REQUEST",
                "itemCount=1 complete=\(isFocusComparisonComplete) retry=true"
            )
            lastExportError = nil
            lastExportResult = nil
            guard !isExporting, !exportPresenter.isPresenting else {
                return .failed("Save already in progress.")
            }
            isExporting = true
            canRetryExport = false
            return .ready(urls: [staged.url])
        }
        return requestExport()
    }

    func markDocumentPickerPresented() {
        guard isExporting else { return }
        ProductCameraFoundationTelemetry.logExport("DOCUMENT_PICKER_PRESENTED")
    }

    func presentStagedExportIfNeeded() {
        guard isExporting, let staged = stagedExport else { return }
        guard let host = hostViewController else {
            finishExport(error: ProductCameraFoundationExportError.missingHost)
            return
        }
        exportPresenter.present(url: staged.url, from: host) { [weak self] result in
            switch result {
            case .success(let urls):
                self?.finishExport(urls: urls)
            case .failure(.cancelled):
                self?.finishExport(cancelled: true)
            case .failure(let error):
                self?.finishExport(error: error)
            }
        }
    }

    func finishExport(urls: [URL] = [], cancelled: Bool = false, error: String? = nil) {
        finishExport(urls: urls, cancelled: cancelled, exportError: nil, errorMessage: error)
    }

    func finishExport(error: ProductCameraFoundationExportError) {
        finishExport(urls: [], cancelled: false, exportError: error, errorMessage: nil)
    }

    private func finishExport(
        urls: [URL],
        cancelled: Bool,
        exportError: ProductCameraFoundationExportError?,
        errorMessage: String?
    ) {
        guard isExporting else { return }
        isExporting = false
        exportCompletion?.resume()
        exportCompletion = nil
        let trimmed = errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if let exportError, exportError != .cancelled {
            canRetryExport = stagedExport != nil
            lastExportError = exportError.telemetry
            lastExportResult = "Save failed — retry."
            statusText = lastExportResult ?? "Save failed."
            ProductCameraFoundationTelemetry.logExport("EXPORT_FAILED", exportError.telemetry)
        } else if !trimmed.isEmpty, trimmed != "none" {
            canRetryExport = stagedExport != nil
            lastExportError = trimmed
            lastExportResult = "Save failed — \(trimmed)"
            statusText = lastExportResult ?? trimmed
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_FAILED",
                "stage=picker domain=NSError code=0 message=\(trimmed)"
            )
        } else if cancelled || exportError == .cancelled {
            canRetryExport = stagedExport != nil
            lastExportResult = "Save cancelled. Retry."
            statusText = lastExportResult ?? "Save cancelled."
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_CANCELLED",
                "stagedFilePreserved=\(stagedExport != nil)"
            )
        } else {
            lastExportError = nil
            canRetryExport = false
            lastExportResult = "Saved test ZIP."
            statusText = lastExportResult ?? "Saved test ZIP."
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_COMPLETED",
                "destinationCount=\(urls.count)"
            )
            if let staged = stagedExport {
                ProductCameraFocusPlaneStore.deleteStagedExport(staged)
                stagedExport = nil
            }
        }
    }

    func finishShareTestSet(activity: String = "none", completed: Bool = false, error: String = "none") {
        _ = activity
        finishExport(urls: [], cancelled: !completed, error: error)
    }

    private func buildExportZip() -> ProductCameraShareDecision {
        do {
            let result = try ProductCameraFocusPlaneStore.makeShareZip()
            let staged = try ProductCameraFocusPlaneStore.stageZipForDocumentExport(result.url)
            isExporting = true
            stagedExport = staged
            lastExportResult = nil
            return .ready(urls: [staged.url])
        } catch let error as ProductCameraShareZipError {
            lastExportError = error.debugMessage
            lastExportResult = "Save failed — \(error.debugMessage)"
            statusText = error.debugMessage
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_FAILED",
                "stage=zip domain=ProductCameraShareZipError code=0 message=\(error.debugMessage)"
            )
            return .failed(error.debugMessage)
        } catch {
            let message = "Save failed — \(error.localizedDescription)"
            lastExportError = message
            lastExportResult = message
            statusText = message
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_FAILED",
                "stage=zip domain=NSError code=0 message=\(error.localizedDescription)"
            )
            return .failed(message)
        }
    }

    func closeLab() async {
        ProductCameraFoundationTelemetry.log("CLOSE_REQUESTED", "thread=main")
        await service?.stopLab(detachPreviewOnMain: { [weak self] in
            self?.previewSession = nil
            self?.previewAvailable = false
        })
        exportPresenter.dismissIfNeeded()
        await waitForExportIfNeeded()
        ProductCameraFusionEngine.cancelActive(reason: "close")
        ProductCameraFusionEngine.debugForceValidationTimeout = false
        forceValidationTimeoutEnabled = false
        ProductCameraFoundationStore.deleteLatest()
        ProductCameraFocusPlaneStore.deleteAll()
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.clearStagedExports()
        isPreparingAdaptiveDiagnostics = false
        fusionCompare = nil
        isFusionComparePresented = false
        stagedExport = nil
        service = nil
        shutterEnabled = false
        focusPlanes = []
        focusReticleNormalized = nil
        ProductCameraFoundationTelemetry.log("DISMISS_COMPLETION_MAIN")
        ProductCameraFoundationTelemetry.log("LAB_DISMISSED")
        ProductCameraFoundationTelemetry.logMemory("LAB_DISMISSED")
    }

    func handleMemoryWarning() {
        ProductCameraFusionEngine.cancelActive(reason: ProductCameraAdaptiveBracketCancelReason.memoryWarning.rawValue)
        latestThumbnail = nil
        statusText = "Memory warning — thumbnail cleared, session kept."
    }

    func openSystemSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    deinit {
        ProductCameraFoundationTelemetry.log("MODEL_DEINIT")
    }

    private func waitForExportIfNeeded() async {
        await withCheckedContinuation { continuation in
            if isExporting {
                exportCompletion = continuation
            } else {
                continuation.resume()
            }
        }
    }

    private func triggerShutterFeedback() {
        let id = UUID()
        lastShutterFeedbackID = id
        shutterFeedbackToken += 1
        ProductCameraFoundationTelemetry.logUI("SHUTTER_FEEDBACK_BEGIN", "captureID=\(id.uuidString)")
    }

    private func refreshShutter() {
        captureInProgress = lifecycleState == .capturing || controls.isSettling || controls.isLockPending
        shutterEnabled = lifecycleState == .running && !controls.shutterBlocked
    }
}

extension ProductCameraFoundationModel: ProductCaptureServiceObserving {
    func captureServiceDidTransition(_ outcome: ProductCameraLifecycleOutcome) {
        lifecycleState = outcome.to
        isInterrupted = outcome.to == .interrupted
        if outcome.to == .failed {
            userError = "Camera foundation failed."
        }
        if outcome.to == .running {
            userError = nil
        }
        refreshShutter()
    }

    func captureServiceDidUpdateAuthorization(_ status: AVAuthorizationStatus) {
        authorization = status
        if status == .denied || status == .restricted {
            userError = "Camera permission is \(status == .denied ? "denied" : "restricted")."
        }
    }

    func captureServiceDidBecomePreviewReady(_ session: AVCaptureSession) {
        previewSession = session
        previewAvailable = true
    }

    func captureServiceDidProduceEncodedPhoto(_ photo: ProductEncodedPhoto) {
        ProductCameraFoundationTelemetry.logMemory(
            "AFTER_CAPTURE",
            "encodedBytes=\(photo.data.count) encodedPixels=\(photo.pixelWidth)x\(photo.pixelHeight)"
        )
    }

    func captureServiceDidProduceThumbnail(_ image: UIImage, captureID: UUID, elapsedMs: Int) {
        latestThumbnail = image
        _ = captureID
        _ = elapsedMs
    }

    func captureServiceDidUpdateStatus(_ text: String) {
        statusText = text
    }

    func captureServiceDidReceiveMemoryWarning() {
        handleMemoryWarning()
    }

    func captureServiceDidUpdateControls(_ controls: ProductCameraLabControls) {
        self.controls = controls
        isAdaptiveSequenceActive = controls.isAdaptiveSequenceActive
        adaptiveProgress = controls.adaptiveProgress
        if abs(draftExposureBias - controls.exposureBias) > 0.001 {
            draftExposureBias = controls.exposureBias
        }
        if abs(manualSliderPosition - controls.lensPosition) > 0.001, !controls.isManualFocusPending {
            manualSliderPosition = controls.lensPosition
        }
        refreshShutter()
    }

    func captureServiceDidFinishAdaptiveBracket(_ result: ProductCameraAdaptiveBracketUIResult) {
        isAdaptiveSequenceActive = false
        adaptiveProgress = result.cancelled ? adaptiveProgress : 1
        bracketCompletionFeedbackToken += 1
        statusText = result.statusText
        isPreparingAdaptiveDiagnostics = !result.cancelled && ProductCameraAdaptiveBracketStore.isDiagnosticsPackaging()
        refreshShutter()
    }

    func captureServiceDidFinishAdaptiveDiagnostics(sequenceID: UUID) {
        isPreparingAdaptiveDiagnostics = false
        fusionCompare = ProductCameraFusionStore.loadCompare(sequenceID: sequenceID)
        forceValidationTimeoutEnabled = ProductCameraFusionEngine.debugForceValidationTimeout
        if statusText == "Preparing fusion…" || statusText == "Preparing Adaptive test files…" || statusText == "Preparing test files…" {
            statusText = fusionCompare?.candidateAccepted == true ? "Fusion ready" : (fusionCompare?.fallbackReason.map { "Best frame selected — \($0)" } ?? "Best frame selected")
        }
        refreshShutter()
    }

    func captureServiceDidMarkAdaptiveExportable(sequenceID: UUID) {
        _ = sequenceID
        isPreparingAdaptiveDiagnostics = false
        if statusText == "Preparing fusion…" {
            statusText = "Best frame selected"
        }
        refreshShutter()
    }

    func captureServiceDidShowFocusReticle(normalizedPoint: CGPoint) {
        focusReticleNormalized = normalizedPoint
        focusReticleToken = UUID()
        ProductCameraFoundationTelemetry.logUI(
            "FOCUS_RETICLE_SHOWN",
            "generation=\(focusReticleToken.uuidString)"
        )
    }

    func captureServiceDidUpdateFocusPlanes(_ items: [ProductCameraFocusPlaneItem]) {
        focusPlanes = items
    }
}
#endif
