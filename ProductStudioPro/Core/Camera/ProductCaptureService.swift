import AVFoundation
import Foundation
import UIKit
import os.signpost

@MainActor
protocol ProductCaptureServiceObserving: AnyObject {
    func captureServiceDidTransition(_ outcome: ProductCameraLifecycleOutcome)
    func captureServiceDidUpdateAuthorization(_ status: AVAuthorizationStatus)
    func captureServiceDidBecomePreviewReady(_ session: AVCaptureSession)
    func captureServiceDidProduceEncodedPhoto(_ photo: ProductEncodedPhoto)
    func captureServiceDidProduceThumbnail(_ image: UIImage, captureID: UUID, elapsedMs: Int)
    func captureServiceDidUpdateStatus(_ text: String)
    func captureServiceDidReceiveMemoryWarning()
    func captureServiceDidUpdateControls(_ controls: ProductCameraLabControls)
    func captureServiceDidShowFocusReticle(normalizedPoint: CGPoint)
    func captureServiceDidUpdateFocusPlanes(_ items: [ProductCameraFocusPlaneItem])
    func captureServiceDidFailStill(_ message: String)
    func captureServiceDidUpdateRearDeviceSummary(_ text: String)
#if DEBUG
    func captureServiceDidFinishAdaptiveBracket(_ result: ProductCameraAdaptiveBracketUIResult)
    func captureServiceDidFinishAdaptiveDiagnostics(sequenceID: UUID)
    func captureServiceDidMarkAdaptiveExportable(sequenceID: UUID)
#endif
}

extension ProductCaptureServiceObserving {
    func captureServiceDidProduceThumbnail(_ image: UIImage, captureID: UUID, elapsedMs: Int) {
        _ = (image, captureID, elapsedMs)
    }

    func captureServiceDidUpdateStatus(_ text: String) {
        _ = text
    }

    func captureServiceDidReceiveMemoryWarning() {}

    func captureServiceDidUpdateControls(_ controls: ProductCameraLabControls) {
        _ = controls
    }

    func captureServiceDidShowFocusReticle(normalizedPoint: CGPoint) {
        _ = normalizedPoint
    }

    func captureServiceDidUpdateFocusPlanes(_ items: [ProductCameraFocusPlaneItem]) {
        _ = items
    }

    func captureServiceDidFailStill(_ message: String) {
        _ = message
    }

    func captureServiceDidUpdateRearDeviceSummary(_ text: String) {
        _ = text
    }

#if DEBUG
    func captureServiceDidFinishAdaptiveBracket(_ result: ProductCameraAdaptiveBracketUIResult) {
        _ = result
    }

    func captureServiceDidFinishAdaptiveDiagnostics(sequenceID: UUID) {
        _ = sequenceID
    }

    func captureServiceDidMarkAdaptiveExportable(sequenceID: UUID) {
        _ = sequenceID
    }
#endif
}

/// Sole owner of the Gate 1 `AVCaptureSession`. All session mutations run on `sessionQueue`.
final class ProductCaptureService: @unchecked Sendable {
    let sessionQueue = DispatchQueue(label: "com.productstudiopro.camera-foundation.session", qos: .userInitiated)
    let captureSession = AVCaptureSession()

    private weak var observer: ProductCaptureServiceObserving?
    private var lifecycle = ProductCameraLifecycle()
    private var device: AVCaptureDevice?
    private var input: AVCaptureDeviceInput?
    private var photoOutput: AVCapturePhotoOutput?
    private var selectedPhotoDimensions = CMVideoDimensions(width: 4032, height: 3024)
    private var didConfigure = false
    private var prepareSucceeded = false
    private var preparePending = false
    private var observersInstalled = false
    private var activeCaptures: [UUID: ProductPhotoCapture] = [:]
    private var stopWaiters: [CheckedContinuation<Void, Never>] = []
    private var isStoppingSession = false
    private var pendingStopAfterPrepare = false
    private var didDetachPreview = false
    private weak var previewLayer: AVCaptureVideoPreviewLayer?
    private var uiCleanupOnMain: (@MainActor () -> Void)?
    private var runIntent = ProductCameraRunIntent()
    let coordinator: ProductCaptureSessionCoordinator
    let focusSession = ProductCameraFocusSession()
    private let deviceAdapter: ProductCameraDeviceAdapter
    private let settleCoordinator: ProductCameraSettleCoordinator
    private var captureDiagnostics: [UUID: ProductCameraCaptureDiagnostics] = [:]
    private var lastSettleForCapture: ProductCameraSettleResult = .settled
    private var lastSettleSnapshot: ProductCameraSettleSnapshot = .unknown
    private var pendingLayerPoint: CGPoint?
    private var manualTimeoutWork: DispatchWorkItem?
    private var subjectAreaDevice: AVCaptureDevice?
    let bestSingleCoordinator = ProductCameraAdaptiveBestSingleCoordinator()
    private var bracketPhotoCompletions: [UUID: (Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void] = [:]
    private var adaptiveDeviceIdentifier = "unknown"
    private var rearSelection = ProductCameraRearSelection(
        policy: .automatic,
        deviceType: .builtInWideAngleCamera,
        reason: "unset",
        closeFocusVirtualUnavailable: false,
        enablesAutoConstituentSwitching: false
    )
    private var rearZoomMapping = ProductCameraVirtualZoomMapping(
        videoZoomFactor: 1,
        wideEquivalentVideoZoomFactor: 1,
        minZoom: 1,
        maxZoom: 1,
        switchOverFactors: [],
        displayMultiplier: nil,
        displayZoomFactor: 1,
        mappingReason: "unset"
    )
    private var constituentObservation: NSKeyValueObservation?
    private var lastReportedConstituent: String?
#if DEBUG
    let adaptiveCoordinator = ProductCameraAdaptiveBracketCoordinator()
#endif

    init(observer: ProductCaptureServiceObserving) {
        self.observer = observer
        self.coordinator = ProductCaptureSessionCoordinator(session: captureSession, sessionQueue: sessionQueue)
        self.deviceAdapter = ProductCameraDeviceAdapter(sessionQueue: sessionQueue)
        self.settleCoordinator = ProductCameraSettleCoordinator(queue: sessionQueue)
        bestSingleCoordinator.actor = self
        bestSingleCoordinator.onComplete = { [weak self] result in
            self?.handleProductionBestSingle(result)
        }
#if DEBUG
        adaptiveCoordinator.actor = self
        adaptiveCoordinator.observer = self
        adaptiveCoordinator.hopToSessionQueue = { [sessionQueue] work in
            sessionQueue.async(execute: work)
        }
#endif
    }

    deinit {
        cancelAdaptiveResearch(reason: "serviceDeinit")
        ProductCameraFoundationTelemetry.log(
            "SERVICE_DEINIT",
            "activeDelegates=\(activeCaptures.count) state=\(lifecycle.state.rawValue)"
        )
        if captureSession.isRunning {
            ProductCameraFoundationTelemetry.log("SERVICE_DEINIT", "WARNING session_still_running")
        }
        NotificationCenter.default.removeObserver(self)
        constituentObservation?.invalidate()
        constituentObservation = nil
    }

    var previewSession: AVCaptureSession { captureSession }

    func start() {
        startLab()
    }

    func startLab() {
        sessionQueue.async { [weak self] in
            self?.openOnSessionQueue()
        }
    }

    func captureStill() {
        sessionQueue.async { [weak self] in
            self?.requestShutterOnSessionQueue()
        }
    }

    /// Parked production Adaptive Best-Single. Ordinary shutter uses `captureStill()`.
    func captureAdaptiveBestSingle() {
        sessionQueue.async { [weak self] in
            self?.beginProductionAdaptiveBestSingleOnSessionQueue()
        }
    }

    func applyTap(layerPoint: CGPoint, devicePoint: CGPoint, viewSize: CGSize) {
        dispatchPrecondition(condition: .onQueue(.main))
        ProductCameraFoundationTelemetry.logFocus(
            "TAP_REQUEST",
            "layerPoint=\(ProductCameraFocusMath.formatPoint(layerPoint)) devicePoint=\(ProductCameraFocusMath.formatPoint(devicePoint))"
        )
        let normalized = CGPoint(
            x: viewSize.width > 0 ? layerPoint.x / viewSize.width : 0.5,
            y: viewSize.height > 0 ? layerPoint.y / viewSize.height : 0.5
        )
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidShowFocusReticle(normalizedPoint: normalized)
        }
        sessionQueue.async { [weak self] in
            self?.applyTapOnSessionQueue(devicePoint: devicePoint, previewPoint: normalized)
        }
    }

    func setExposureBias(_ requested: Float) {
        sessionQueue.async { [weak self] in
            self?.setExposureBiasOnSessionQueue(requested)
        }
    }

    func lockAEWB() {
        sessionQueue.async { [weak self] in
            self?.lockAEWBOnSessionQueue()
        }
    }

    func unlockAEWB() {
        sessionQueue.async { [weak self] in
            self?.unlockAEWBOnSessionQueue()
        }
    }

    func setManualFocus(position: Float, label: String) {
        sessionQueue.async { [weak self] in
            self?.setManualFocusOnSessionQueue(position: position, label: label)
        }
    }

    func restoreAutoFocus() {
        sessionQueue.async { [weak self] in
            self?.restoreAutoFocusOnSessionQueue()
        }
    }

    func selectTapMode() {
        sessionQueue.async { [weak self] in
            self?.selectTapModeOnSessionQueue()
        }
    }

#if DEBUG
    func selectAdaptiveMode() {
        sessionQueue.async { [weak self] in
            self?.selectAdaptiveModeOnSessionQueue()
        }
    }
#endif

    func stop(detachPreviewOnMain: @escaping @MainActor () -> Void) async {
        await stopLab(detachPreviewOnMain: detachPreviewOnMain)
    }

    func stopLab(detachPreviewOnMain: @escaping @MainActor () -> Void) async {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self else {
                    continuation.resume()
                    return
                }
                self.requestCloseOnSessionQueue(waiter: continuation, detachPreviewOnMain: detachPreviewOnMain)
            }
        }
    }

    func attachPreviewLayer(_ layer: AVCaptureVideoPreviewLayer) {
        dispatchPrecondition(condition: .onQueue(.main))
        previewLayer = layer
        layer.videoGravity = .resizeAspectFill
        if !didDetachPreview, layer.session !== captureSession {
            layer.session = captureSession
        }
    }

    @discardableResult
    func detachPreviewLayerIfNeeded() -> Bool {
        dispatchPrecondition(condition: .onQueue(.main))
        guard !didDetachPreview else { return false }
        didDetachPreview = true
        if let layer = previewLayer, layer.session != nil {
            layer.session = nil
        }
        ProductCameraFoundationTelemetry.log("PREVIEW_DETACH", "thread=main source=service")
        return true
    }

    // MARK: - Open

    private func openOnSessionQueue() {
        switch lifecycle.state {
        case .running, .starting, .capturing, .configuring, .ready:
            return
        default:
            break
        }
        installObserversIfNeeded()
        let auth = AVCaptureDevice.authorizationStatus(for: .video)
        publishAuthorization(auth)
        switch auth {
        case .authorized:
            ProductCameraFoundationTelemetry.log("AUTHORIZATION_BEGIN", "status=authorized")
            ProductCameraFoundationTelemetry.log("AUTHORIZATION_END", "status=authorized")
            ProductCameraFoundationTelemetry.log("AUTH", "status=authorized")
            apply(.authorizationGranted)
            runIntent.wantsCameraOpen = true
            runIntent.isAppActive = true
            configureIfNeeded()
            reconcileRunningState(reason: "open")
        case .notDetermined:
            apply(.requestAuthorization)
            notifyStatus("Requesting camera access…")
            ProductCameraFoundationTelemetry.log("AUTHORIZATION_BEGIN", "status=notDetermined")
            ProductCameraFoundationTelemetry.log("AUTH", "status=notDetermined")
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                self?.sessionQueue.async {
                    let status = AVCaptureDevice.authorizationStatus(for: .video)
                    self?.publishAuthorization(status)
                    ProductCameraFoundationTelemetry.log("AUTHORIZATION_END", "status=\(Self.authName(status))")
                    ProductCameraFoundationTelemetry.log("AUTH", "status=\(Self.authName(status))")
                    if granted {
                        self?.apply(.authorizationGranted)
                        self?.runIntent.wantsCameraOpen = true
                        self?.runIntent.isAppActive = true
                        self?.configureIfNeeded()
                        self?.reconcileRunningState(reason: "open")
                    } else {
                        self?.apply(.authorizationDenied("denied"))
                        self?.notifyStatus("Camera access denied. Open Settings to enable it.")
                    }
                }
            }
        case .denied, .restricted:
            apply(.authorizationDenied(auth == .denied ? "denied" : "restricted"))
            ProductCameraFoundationTelemetry.log("AUTH", "status=\(Self.authName(auth))")
            notifyStatus("Camera access \(Self.authName(auth)). Open Settings to enable it.")
        @unknown default:
            apply(.authorizationDenied("unknown"))
        }
    }

    // MARK: - Configure

    private func configureIfNeeded(reason: String = "initial") {
        if didConfigure, reason == "initial" {
            apply(.configureBegin)
            apply(.configureSucceeded)
            return
        }
        apply(.configureBegin)
        let configureStarted = CFAbsoluteTimeGetCurrent()
        ProductCameraFoundationTelemetry.logMemory("CONFIGURE_BEGIN")
        ProductCameraFoundationTelemetry.log("CONFIGURE_BEGIN", "thread=\(threadCategory()) reason=\(reason)")
        let signpostID = OSSignpostID(log: ProductCameraFoundationTelemetry.signpostLog)
        os_signpost(.begin, log: ProductCameraFoundationTelemetry.signpostLog, name: "configure", signpostID: signpostID)

        var configureError: String?
        var configuredOutput: AVCapturePhotoOutput?
        var configuredDevice: AVCaptureDevice?

        coordinator.performConfiguration(reason: reason) { [self] in
            if reason == "reset" {
                captureSession.inputs.forEach { captureSession.removeInput($0) }
                captureSession.outputs.forEach { captureSession.removeOutput($0) }
                input = nil
                photoOutput = nil
                device = nil
            }
            captureSession.sessionPreset = .photo
            let policy = ProductCameraRearPolicy.resolved
            let inventory = ProductCameraRearDeviceAudit.inspect()
            var selection = ProductCameraRearDeviceSelector.select(
                policy: policy,
                capabilities: ProductCameraRearCapabilitySet.from(records: inventory)
            )
            var camera: AVCaptureDevice?
            for type in ProductCameraRearDeviceSelector.openCandidates(for: selection) {
                guard let next = AVCaptureDevice.default(type, for: .video, position: .back) else { continue }
                do {
                    let deviceInput = try AVCaptureDeviceInput(device: next)
                    guard captureSession.canAddInput(deviceInput) else {
                        ProductCameraFoundationTelemetry.log(
                            "REAR_DEVICE_OPEN_FAILED",
                            "type=\(type.rawValue) error=cannot_add_input"
                        )
                        continue
                    }
                    captureSession.addInput(deviceInput)
                    input = deviceInput
                    camera = next
                    if type != selection.deviceType {
                        selection = ProductCameraRearDeviceSelector.adoptOpenedDevice(
                            requested: selection,
                            opened: type
                        )
                    }
                    break
                } catch {
                    ProductCameraFoundationTelemetry.log(
                        "REAR_DEVICE_OPEN_FAILED",
                        "type=\(type.rawValue) error=\(error.localizedDescription)"
                    )
                    continue
                }
            }
            guard let camera else {
                configureError = "no_rear_wide"
                return
            }
            device = camera
            configuredDevice = camera
            rearSelection = selection

            let output = AVCapturePhotoOutput()
            guard captureSession.canAddOutput(output) else {
                configureError = "cannot_add_output"
                return
            }
            captureSession.addOutput(output)
            output.maxPhotoQualityPrioritization = .quality
            output.isLivePhotoCaptureEnabled = ProductCameraStillSafety.livePhotoEnabled
            if output.isDepthDataDeliverySupported {
                output.isDepthDataDeliveryEnabled = ProductCameraStillSafety.depthDataDeliveryEnabled
            }
            if output.isPortraitEffectsMatteDeliverySupported {
                output.isPortraitEffectsMatteDeliveryEnabled = ProductCameraStillSafety.portraitEffectsMatteEnabled
            }
            if #available(iOS 14.3, *) {
                if output.isVirtualDeviceConstituentPhotoDeliverySupported {
                    output.isVirtualDeviceConstituentPhotoDeliveryEnabled = ProductCameraStillSafety.constituentPhotoDeliveryEnabled
                }
            }
            let supported = camera.activeFormat.supportedMaxPhotoDimensions
            selectedPhotoDimensions = Self.selectSafe12MPDimensions(from: supported)
            output.maxPhotoDimensions = selectedPhotoDimensions
            photoOutput = output
            configuredOutput = output
        }

        os_signpost(.end, log: ProductCameraFoundationTelemetry.signpostLog, name: "configure", signpostID: signpostID)

        if let configureError {
            apply(.configureFailed(configureError))
            notifyStatus("Camera configuration failed.")
            if lifecycle.closeRequested {
                finishTeardownOnSessionQueue()
            }
            return
        }

        didConfigure = true
        runIntent.isConfigured = true
        if let configuredDevice, !lifecycle.closeRequested {
            applyInitialFocusConfiguration(configuredDevice)
            adaptiveDeviceIdentifier = configuredDevice.uniqueID
        }
        let maxPhoto = "\(selectedPhotoDimensions.width)x\(selectedPhotoDimensions.height)"
        let configureMs = Int(((CFAbsoluteTimeGetCurrent() - configureStarted) * 1000).rounded())
        ProductCameraFoundationTelemetry.log(
            "CONFIGURE_END",
            "type=\(configuredDevice?.deviceType.rawValue ?? "none") virtual=\(configuredDevice?.isVirtualDevice == true) maxPhoto=\(maxPhoto) elapsedMs=\(configureMs)"
        )
        ProductCameraFoundationTelemetry.logMemory("CONFIGURE_END", "elapsedMs=\(configureMs)")
        if let configuredOutput {
            let constituentPhotos: Bool
            if #available(iOS 14.3, *) {
                constituentPhotos = configuredOutput.isVirtualDeviceConstituentPhotoDeliveryEnabled
            } else {
                constituentPhotos = false
            }
            if configuredOutput.isLivePhotoCaptureEnabled
                || configuredOutput.isDepthDataDeliveryEnabled
                || configuredOutput.isPortraitEffectsMatteDeliveryEnabled
                || constituentPhotos {
                ProductCameraFoundationTelemetry.log(
                    "STILL_SAFETY",
                    "unexpected=true livePhoto=\(configuredOutput.isLivePhotoCaptureEnabled) depth=\(configuredOutput.isDepthDataDeliveryEnabled) portraitMatte=\(configuredOutput.isPortraitEffectsMatteDeliveryEnabled) constituentPhotos=\(constituentPhotos)"
                )
            }
        }
        apply(.configureSucceeded)

        if lifecycle.closeRequested {
            finishTeardownOnSessionQueue()
            return
        }
        if let configuredOutput {
            preparePhotoSettings(configuredOutput)
        }
    }

    private func preparePhotoSettings(_ output: AVCapturePhotoOutput) {
        preparePending = true
        coordinator.recordPrepareBegin()
        ProductCameraFoundationTelemetry.log("PREPARE_BEGIN")
        let signpostID = OSSignpostID(log: ProductCameraFoundationTelemetry.signpostLog)
        os_signpost(.begin, log: ProductCameraFoundationTelemetry.signpostLog, name: "prepare", signpostID: signpostID)
        let prepared = makePhotoSettings()
        output.setPreparedPhotoSettingsArray([prepared]) { [weak self] success, error in
            self?.sessionQueue.async {
                guard let self else { return }
                self.preparePending = false
                self.prepareSucceeded = success
                self.coordinator.recordPrepareEnd()
                ProductCameraFoundationTelemetry.log(
                    "PREPARE_END",
                    "success=\(success) error=\(error?.localizedDescription ?? "none")"
                )
                os_signpost(.end, log: ProductCameraFoundationTelemetry.signpostLog, name: "prepare", signpostID: signpostID)
                if self.lifecycle.closeRequested || self.pendingStopAfterPrepare {
                    self.pendingStopAfterPrepare = false
                    self.finishTeardownOnSessionQueue()
                } else {
                    self.reconcileRunningState(reason: "prepare_end")
                }
            }
        }
    }

    // MARK: - Reconcile

    private func reconcileRunningState(reason: String) {
        runIntent.isConfigured = didConfigure
        runIntent.captureInFlight = lifecycle.captureInFlight
        runIntent.sessionRunning = captureSession.isRunning
        runIntent.sessionIsInterrupted = captureSession.isInterrupted
        runIntent.configurationDepth = coordinator.configurationDepth
        runIntent.lifecycleState = lifecycle.state
        if isStoppingSession {
            runIntent.isStopInFlight = true
        }
        if captureSession.isRunning,
           !runIntent.shouldRun,
           !lifecycle.closeRequested,
           lifecycle.state == .stopped || lifecycle.state == .ready {
            _ = apply(.startRequested)
            if lifecycle.state == .starting {
                apply(.startSucceeded)
                ProductCameraFoundationTelemetry.log(
                    "SESSION_STATE_SYNCHRONIZED",
                    "lifecycle=running actualRunning=true reason=\(reason)_normalize_before_stop"
                )
            }
            runIntent.lifecycleState = lifecycle.state
        }
        var action = runIntent.reconcileAction()
        if action == .start, lifecycle.state == .failed {
            action = .noop
        }
        ProductCameraFoundationTelemetry.log("RECONCILE", runIntent.telemetry(reason: reason, action: action))
        switch action {
        case .start:
            performReconciledStart(reason: reason)
        case .stop:
            performReconciledStop(reason: reason)
        case .noop:
            break
        }
    }

    private func performReconciledStart(reason: String) {
        guard coordinator.configurationDepth == 0 else { return }
        let attempt = ProductCameraRunGate.performStart(
            apply: { apply($0) },
            sessionIsRunning: captureSession.isRunning
        ) { [self] in
            runIntent.isStartInFlight = true
            ProductCameraFoundationTelemetry.log(
                "SESSION_START_BEGIN",
                "thread=\(threadCategory()) configurationDepth=\(coordinator.configurationDepth)"
            )
            let started = CFAbsoluteTimeGetCurrent()
            let signpostID = OSSignpostID(log: ProductCameraFoundationTelemetry.signpostLog)
            os_signpost(.begin, log: ProductCameraFoundationTelemetry.signpostLog, name: "startRunning", signpostID: signpostID)
            coordinator.startRunning()
            let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
            os_signpost(.end, log: ProductCameraFoundationTelemetry.signpostLog, name: "startRunning", signpostID: signpostID)
            runIntent.isStartInFlight = false
            runIntent.sessionRunning = captureSession.isRunning
            if captureSession.isRunning {
                apply(.startSucceeded)
                ProductCameraFoundationTelemetry.log("SESSION_START_END", "elapsedMs=\(elapsed)")
                ProductCameraFoundationTelemetry.logPerf("SESSION_START_END", elapsedMs: elapsed)
                ProductCameraFoundationTelemetry.logMemory("SESSION_RUNNING")
                notifyStatus("Running — rear wide 1×")
                publishPreviewReady()
                resumeAdaptiveResearchIfNeeded()
            } else {
                runIntent.sessionIsInterrupted = captureSession.isInterrupted
                if captureSession.isInterrupted || runIntent.isSessionInterrupted {
                    apply(.interruptionBegan("background"))
                    ProductCameraFoundationTelemetry.log(
                        "SESSION_START_DEFERRED",
                        "reason=interrupted configurationDepth=0"
                    )
                } else {
                    apply(.startDeferred)
                    ProductCameraFoundationTelemetry.log(
                        "SESSION_START_DEFERRED",
                        "reason=inactive_or_not_running configurationDepth=0"
                    )
                }
            }
        }
        if attempt == .alreadyRunning {
            ProductCameraFoundationTelemetry.log(
                "SESSION_STATE_SYNCHRONIZED",
                "lifecycle=\(lifecycle.state.rawValue) actualRunning=\(captureSession.isRunning) reason=\(reason)"
            )
            publishPreviewReady()
            resumeAdaptiveResearchIfNeeded()
        }
    }

    private func performReconciledStop(reason: String) {
        guard coordinator.configurationDepth == 0 else { return }
        runIntent.isStopInFlight = true
        let attempt = ProductCameraRunGate.performStop(
            apply: { apply($0) },
            sessionIsRunning: captureSession.isRunning
        ) { [self] in
            coordinator.stopRunning()
            runIntent.sessionRunning = false
            ProductCameraFoundationTelemetry.log("SESSION_STOP_END", "elapsedMs=0 reason=\(reason)")
        }
        runIntent.isStopInFlight = false
        _ = attempt
    }

    private func requestCloseOnSessionQueue(
        waiter: CheckedContinuation<Void, Never>,
        detachPreviewOnMain: @escaping @MainActor () -> Void
    ) {
        ProductCameraFoundationTelemetry.log("CLOSE_REQUESTED", "state=\(lifecycle.state.rawValue) activeDelegates=\(activeCaptures.count)")
        runIntent.wantsCameraOpen = false
        uiCleanupOnMain = detachPreviewOnMain
        cancelPendingFocusWork(reason: "close")
        cancelAdaptiveResearch(reason: "close")
        stopConstituentObservation()
        focusSession.handleClose()
        deviceAdapter.invalidate()
        let outcome = apply(.closeRequested)
        if outcome.closeDeferred || lifecycle.captureInFlight {
            ProductCameraFoundationTelemetry.log("CLOSE_DEFERRED", "captureInFlight=true")
            stopWaiters.append(waiter)
            return
        }
        if preparePending || coordinator.configurationDepth != 0 {
            ProductCameraFoundationTelemetry.log(
                "CLOSE_DEFERRED",
                "preparePending=\(preparePending) configurationDepth=\(coordinator.configurationDepth)"
            )
            pendingStopAfterPrepare = preparePending
            stopWaiters.append(waiter)
            return
        }
        stopWaiters.append(waiter)
        finishTeardownOnSessionQueue()
    }

    private func finishTeardownOnSessionQueue() {
        if lifecycle.captureInFlight {
            ProductCameraFoundationTelemetry.log("CLOSE_DEFERRED", "captureInFlight=true")
            return
        }
        if preparePending || coordinator.configurationDepth != 0 {
            pendingStopAfterPrepare = true
            ProductCameraFoundationTelemetry.log(
                "CLOSE_DEFERRED",
                "preparePending=\(preparePending) configurationDepth=\(coordinator.configurationDepth)"
            )
            return
        }
        guard !isStoppingSession else { return }
        isStoppingSession = true
        stopConstituentObservation()
        removeSubjectAreaObserver()
        let cleanup = uiCleanupOnMain
        uiCleanupOnMain = nil
        DispatchQueue.main.async { [weak self] in
            self?.detachPreviewLayerIfNeeded()
            cleanup?()
            self?.sessionQueue.async {
                self?.coordinator.recordDetachPreview()
                self?.performStopRunning()
            }
        }
    }

    private func performStopRunning() {
        apply(.stopRequested)
        let started = CFAbsoluteTimeGetCurrent()
        let signpostID = OSSignpostID(log: ProductCameraFoundationTelemetry.signpostLog)
        os_signpost(.begin, log: ProductCameraFoundationTelemetry.signpostLog, name: "stopRunning", signpostID: signpostID)
        coordinator.stopRunning()
        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        os_signpost(.end, log: ProductCameraFoundationTelemetry.signpostLog, name: "stopRunning", signpostID: signpostID)
        apply(.stopSucceeded)
        ProductCameraFoundationTelemetry.log("SESSION_STOP_END", "elapsedMs=\(elapsed)")
        ProductCameraFoundationTelemetry.logPerf("SESSION_STOP_END", elapsedMs: elapsed)
        isStoppingSession = false
        let waiters = stopWaiters
        stopWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    // MARK: - Capture

    private func requestShutterOnSessionQueue() {
        guard canMutateDevice() else {
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "rejected state=\(lifecycle.state.rawValue)")
            publishControls()
            return
        }
        let snapshot = deviceAdapter.snapshot
        switch focusSession.requestShutter(snapshot: snapshot) {
        case .rejected(let reason):
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "rejected reason=\(reason) state=\(lifecycle.state.rawValue)")
            publishControls()
        case .captureNow(let result, let settled):
            lastSettleForCapture = result
            lastSettleSnapshot = settled
            if focusSession.lastSettleReused {
                ProductCameraFoundationTelemetry.logFocus(
                    "SETTLE_REUSED",
                    "trigger=shutter source=tap generation=\(focusSession.tapGeneration)"
                )
            }
            captureOnSessionQueue()
        case .beginSettle:
            notifyStatus("Settling…")
            ProductCameraFoundationTelemetry.logMemory("BEFORE_SETTLE")
            publishControls()
            startSettle(purpose: .shutter)
        case .beginAdaptive:
#if DEBUG
            beginAdaptiveOnSessionQueue()
#else
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "rejected reason=adaptive_not_in_production")
            publishControls()
#endif
        }
    }

    private func captureOnSessionQueue() {
        let snapshot = deviceAdapter.snapshot
        if focusSession.isAEWBLocked, snapshot.exposureMode != "locked" || snapshot.whiteBalanceMode != "locked" {
            focusSession.markLockInvariantFailed()
            ProductCameraFoundationTelemetry.logExposure(
                "LOCK_INVARIANT_FAILED",
                "aeLockRequested=true actualExposureMode=\(snapshot.exposureMode) actualWhiteBalanceMode=\(snapshot.whiteBalanceMode)"
            )
            notifyStatus("AE/WB lock lost — lock again to capture.")
            publishControls()
            return
        }
        let outcome = apply(.captureRequested)
        guard outcome.accepted, let photoOutput else {
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "rejected state=\(lifecycle.state.rawValue)")
            publishControls()
            return
        }
        if preparePending {
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "preparePending=true proceeding")
        }
        if focusSession.isTapArmed {
            focusSession.markTapHeldForCapture()
        }
        let diagnostics = focusSession.diagnostics(from: snapshot, settleResult: lastSettleForCapture)
        let settings = makePhotoSettings()
        let capture = ProductPhotoCapture(settings: settings) { [weak self] id, result in
            self?.sessionQueue.async {
                self?.finishCapture(id: id, result: result)
            }
        }
        activeCaptures[capture.id] = capture
        captureDiagnostics[capture.id] = diagnostics
        let constituent = device.map { ProductCameraRearDeviceTelemetry.constituentName(for: $0) } ?? "none"
        ProductCameraFoundationTelemetry.log(
            "CAPTURE_BEGIN",
            "id=\(capture.id.uuidString) delegates=\(activeCaptures.count) settle=\(lastSettleForCapture.rawValue) constituent=\(constituent) videoZoom=\(device.map { String(format: "%.2f", $0.videoZoomFactor) } ?? "n/a") lens=\(ProductCameraFocusMath.formatLens(snapshot.lensPosition))"
        )
        notifyStatus("Capturing…")
        publishControls()
        photoOutput.capturePhoto(with: settings, delegate: capture)
    }

    private func finishCapture(id: UUID, result: Result<ProductEncodedPhoto, ProductPhotoCaptureError>) {
        activeCaptures[id] = nil
        ProductCameraFoundationTelemetry.log(
            "CAPTURE_RELEASED",
            "id=\(id.uuidString) delegates=\(activeCaptures.count)"
        )
        apply(.captureFinished)
        if let bracketCompletion = bracketPhotoCompletions.removeValue(forKey: id) {
            bracketCompletion(result)
            publishControls()
            if lifecycle.closeRequested || !stopWaiters.isEmpty {
                finishTeardownOnSessionQueue()
            } else {
                reconcileRunningState(reason: "capture_finished")
            }
            return
        }
        let diagnostics = captureDiagnostics[id]
        captureDiagnostics[id] = nil

        switch result {
        case .success(let photo):
            var stored = photo
            var enriched = diagnostics
            if var next = enriched {
                next.encodedPixelWidth = stored.pixelWidth
                next.encodedPixelHeight = stored.pixelHeight
                next.encodedByteSize = stored.data.count
#if DEBUG
                next.sha256 = ProductCameraFocusHash.sha256Hex(stored.data)
#endif
                enriched = next
            }
            stored.diagnostics = enriched
            publishEncoded(stored)
            makeThumbnail(from: stored)
#if DEBUG
            persistLabCaptureArtifacts(stored: stored, diagnostics: enriched)
#endif
            notifyStatus("Captured \(stored.pixelWidth)×\(stored.pixelHeight)")
        case .failure(let error):
            notifyStatus("Capture failed: \(error)")
        }
        restoreContinuousAfterTapCaptureIfNeeded()
        publishControls()

        if lifecycle.closeRequested || !stopWaiters.isEmpty {
            finishTeardownOnSessionQueue()
        } else {
            reconcileRunningState(reason: "capture_finished")
        }
    }

    private func restoreContinuousAfterTapCaptureIfNeeded() {
        guard focusSession.finishTapAfterCapture() else { return }
        ProductCameraFoundationTelemetry.logFocus(
            "TAP_CONSUMED",
            "generation=\(focusSession.lastConsumedTapGeneration)"
        )
        if canMutateDevice(), focusSession.labFocusMode != .manual {
            focusSession.recordMutationQueue(threadCategory())
            _ = deviceAdapter.resumeContinuous(
                resetPointToCenter: false,
                lockAEWB: focusSession.isAEWBLocked,
                keepManualFocus: false
            )
            ProductCameraFoundationTelemetry.logFocus("CONTINUOUS_AF_RESTORED")
        }
    }

    private func makeThumbnail(from photo: ProductEncodedPhoto) {
        let started = CFAbsoluteTimeGetCurrent()
        let signpostID = OSSignpostID(log: ProductCameraFoundationTelemetry.signpostLog)
        os_signpost(.begin, log: ProductCameraFoundationTelemetry.signpostLog, name: "thumbnail", signpostID: signpostID)
        let image = ProductCameraFoundationImageIO.boundedThumbnail(from: photo.data)
        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        os_signpost(.end, log: ProductCameraFoundationTelemetry.signpostLog, name: "thumbnail", signpostID: signpostID)
        guard let image else { return }
        let pixels = Int(image.size.width * image.scale) * Int(image.size.height * image.scale)
        ProductCameraFoundationTelemetry.log(
            "THUMBNAIL_READY",
            "id=\(photo.id.uuidString) pixels=\(Int(image.size.width))x\(Int(image.size.height)) elapsedMs=\(elapsed) approxThumbBytes=\(pixels * 4)"
        )
        ProductCameraFoundationTelemetry.logPerf("THUMBNAIL_READY", elapsedMs: elapsed, "id=\(photo.id.uuidString)")
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidProduceThumbnail(image, captureID: photo.id, elapsedMs: elapsed)
        }
    }

    private func makePhotoSettings() -> AVCapturePhotoSettings {
        let settings = AVCapturePhotoSettings()
        settings.flashMode = .off
        settings.photoQualityPrioritization = .quality
        settings.maxPhotoDimensions = selectedPhotoDimensions
        return settings
    }

    // MARK: - Focus / exposure

    private func canMutateDevice() -> Bool {
        !lifecycle.closeRequested && !focusSession.isClosed && didConfigure
    }

    private func applyInitialFocusConfiguration(_ camera: AVCaptureDevice) {
        deviceAdapter.bind(camera)
        let capabilities = ProductCameraDeviceCapabilities.audit(device: camera)
        focusSession.configure(capabilities: capabilities)
        ProductCameraFoundationTelemetry.logFocus("CAPABILITIES", capabilities.telemetryFields)
        let plan = ProductCameraFocusMath.initialConfigurationPlan(from: capabilities)
        focusSession.recordMutationQueue(threadCategory())
        _ = deviceAdapter.applyInitialConfiguration(plan)
        applyRearPolicyOptics(camera)
        ProductCameraFoundationTelemetry.logFocus(
            "SMOOTH_AF",
            "supported=\(plan.smoothAFSupported) enabled=\(plan.enableSmoothAF) reason=still_capture"
        )
        installSubjectAreaObserver(for: camera)
        publishControls()
    }

    private func applyTapOnSessionQueue(devicePoint: CGPoint, previewPoint: CGPoint) {
        guard canMutateDevice(), !focusSession.isAdaptiveSequenceActive else { return }
        settleCoordinator.cancel(reason: "tap")
        let plan = focusSession.requestTap(point: devicePoint, previewPoint: previewPoint)
        guard plan.accepted else { return }
        focusSession.recordMutationQueue(threadCategory())
        _ = deviceAdapter.applyTap(plan)
        ProductCameraFoundationTelemetry.logFocus(
            "TAP_APPLIED",
            "generation=\(focusSession.tapGeneration) focusMode=\(plan.focusMode ?? "unsupported") exposureMode=\(plan.exposureMode ?? "unsupported")"
        )
        let purpose = focusSession.settlePurpose ?? .tap
        notifyStatus(purpose == .adaptiveTarget ? "Focusing…" : "Focusing…")
        publishControls()
        startSettle(purpose: purpose)
    }

    func beginExposureBiasEdit() {
        sessionQueue.async { [weak self] in
            guard let self, self.canMutateDevice(), !self.focusSession.isAEWBLocked else { return }
            ProductCameraFoundationTelemetry.logExposure("BIAS_BEGIN")
        }
    }

    func endExposureBiasEdit(_ requested: Float) {
        sessionQueue.async { [weak self] in
            self?.setExposureBiasOnSessionQueue(requested, logEnd: true)
        }
    }

    private func setExposureBiasOnSessionQueue(_ requested: Float, logEnd: Bool = false) {
        guard canMutateDevice(), captureSession.isRunning, !focusSession.isAEWBLocked else { return }
        let actual = focusSession.applyExposureBias(requested)
        focusSession.recordMutationQueue(threadCategory())
        let applied = deviceAdapter.setExposureBias(actual) ?? actual
        ProductCameraFoundationTelemetry.logExposure(
            "BIAS_APPLIED",
            "requested=\(String(format: "%.2f", requested)) actual=\(String(format: "%.2f", applied))"
        )
        if logEnd {
            ProductCameraFoundationTelemetry.logExposure("BIAS_END", "final=\(String(format: "%.2f", applied))")
        }
        publishControls()
    }

    private func lockAEWBOnSessionQueue() {
        guard canMutateDevice() else { return }
        ProductCameraFoundationTelemetry.logExposure("LOCK_BEGIN")
        switch focusSession.requestLock(snapshot: deviceAdapter.snapshot) {
        case .rejected(let reason):
            ProductCameraFoundationTelemetry.logExposure("LOCK_END", "rejected=\(reason)")
            publishControls()
        case .lockNow:
            applyExposureLock()
        case .beginSettle:
            notifyStatus("Settling…")
            publishControls()
            startSettle(purpose: .lock)
        }
    }

    private func applyExposureLock(settleOutcome: ProductCameraSettleOutcome? = nil) {
        guard canMutateDevice() else { return }
        focusSession.recordMutationQueue(threadCategory())
        guard let snapshot = deviceAdapter.lockAEWB(bias: focusSession.exposureBias) else {
            _ = focusSession.requestUnlock()
            publishControls()
            return
        }
        _ = focusSession.finishLock(snapshot)
        let wbTimeout = settleOutcome?.result == .timeout
            && (settleOutcome?.focusExposureReady ?? false)
            && !(settleOutcome?.wbReady ?? true)
        if wbTimeout {
            ProductCameraFoundationTelemetry.logExposure(
                "LOCK_END",
                "result=wbTimeoutLockedCurrentGains iso=\(snapshot.iso) exposureMs=\(String(format: "%.3f", snapshot.exposureDurationSeconds * 1000)) gains=(\(String(format: "%.3f", snapshot.whiteBalanceGains.redGain)),\(String(format: "%.3f", snapshot.whiteBalanceGains.greenGain)),\(String(format: "%.3f", snapshot.whiteBalanceGains.blueGain))) bias=\(snapshot.exposureBias)"
            )
        } else {
            ProductCameraFoundationTelemetry.logExposure(
                "LOCK_END",
                "iso=\(snapshot.iso) exposureMs=\(String(format: "%.3f", snapshot.exposureDurationSeconds * 1000)) gains=(\(String(format: "%.3f", snapshot.whiteBalanceGains.redGain)),\(String(format: "%.3f", snapshot.whiteBalanceGains.greenGain)),\(String(format: "%.3f", snapshot.whiteBalanceGains.blueGain))) bias=\(snapshot.exposureBias)"
            )
        }
        notifyStatus("AE/WB locked")
        publishControls()
    }

    private func unlockAEWBOnSessionQueue() {
        guard canMutateDevice() else { return }
        guard focusSession.requestUnlock() else { return }
        focusSession.recordMutationQueue(threadCategory())
        _ = deviceAdapter.resumeContinuous(
            resetPointToCenter: false,
            lockAEWB: false,
            keepManualFocus: focusSession.labFocusMode == .manual || focusSession.isTapArmed
        )
        ProductCameraFoundationTelemetry.logExposure("UNLOCK", "continuousAE=true continuousAWB=true")
        notifyStatus("AE/WB unlocked")
        publishControls()
    }

    private func setManualFocusOnSessionQueue(position: Float, label: String) {
        guard canMutateDevice() else { return }
        settleCoordinator.cancel(reason: "manual")
        switch focusSession.requestManual(position: position, label: label) {
        case .unavailable:
            ProductCameraFoundationTelemetry.logFocus("MANUAL_END", "result=unavailable")
            publishControls()
        case .rejected(let reason):
            ProductCameraFoundationTelemetry.logFocus("MANUAL_END", "result=rejected reason=\(reason)")
            publishControls()
        case .apply(let clamped, let appliedLabel):
            ProductCameraFoundationTelemetry.logFocus(
                "MANUAL_BEGIN",
                "requested=\(ProductCameraFocusMath.formatLens(clamped)) label=\(appliedLabel)"
            )
            notifyStatus("Manual focus…")
            publishControls()
            let token = focusSession.manualTokenForTesting
            let started = CFAbsoluteTimeGetCurrent()
            focusSession.recordMutationQueue(threadCategory())
            let applied = deviceAdapter.setManualFocus(lensPosition: clamped, token: token) { [weak self] callbackToken, actual in
                self?.finishManualFocus(token: callbackToken, requested: clamped, actual: actual, started: started, result: .completed)
            }
            if applied {
                scheduleManualTimeout(token: token, requested: clamped, started: started)
            } else {
                finishManualFocus(token: token, requested: clamped, actual: deviceAdapter.snapshot.lensPosition, started: started, result: .unavailable)
            }
        }
    }

    private func scheduleManualTimeout(token: UInt64, requested: Float, started: CFAbsoluteTime) {
        manualTimeoutWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.finishManualFocus(
                token: token,
                requested: requested,
                actual: self.deviceAdapter.snapshot.lensPosition,
                started: started,
                result: .timeout
            )
        }
        manualTimeoutWork = work
        sessionQueue.asyncAfter(deadline: .now() + ProductCameraSettleCoordinator.timeout, execute: work)
    }

    private func finishManualFocus(
        token: UInt64,
        requested: Float,
        actual: Float,
        started: CFAbsoluteTime,
        result: ProductCameraManualFocusResult
    ) {
        guard focusSession.completeManual(token: token, actual: actual, result: result) else { return }
        manualTimeoutWork?.cancel()
        manualTimeoutWork = nil
        let elapsed = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        ProductCameraFoundationTelemetry.logFocus(
            "MANUAL_END",
            "requested=\(ProductCameraFocusMath.formatLens(requested)) actual=\(ProductCameraFocusMath.formatLens(actual)) elapsedMs=\(elapsed) result=\(result.rawValue)"
        )
        if result != .cancelled {
            notifyStatus("Manual focus \(result.rawValue)")
        }
        publishControls()
    }

    private func selectTapModeOnSessionQueue() {
        guard canMutateDevice() else { return }
        settleCoordinator.cancel(reason: "tap_mode")
        guard focusSession.requestTapMode() else { return }
        ProductCameraFoundationTelemetry.logFocus("TAP_MODE_SELECTED")
        notifyStatus("Tap the product, then shutter")
        publishControls()
    }

#if DEBUG
    private func selectAdaptiveModeOnSessionQueue() {
        guard canMutateDevice() else { return }
        settleCoordinator.cancel(reason: "adaptive")
        guard focusSession.requestAdaptive() else { return }
        ProductCameraFoundationTelemetry.logFocus("ADAPTIVE_MODE_SELECTED")
        notifyStatus("Adaptive — one shutter captures a focus bracket")
        publishControls()
    }

    private func beginAdaptiveOnSessionQueue() {
        guard canMutateDevice(),
              captureSession.isRunning,
              lifecycle.state == .running,
              !captureSession.isInterrupted,
              runIntent.isAppActive
        else {
            focusSession.endAdaptiveSequence()
            ProductCameraFoundationTelemetry.log("CAPTURE_BEGIN", "rejected reason=session_not_ready state=\(lifecycle.state.rawValue)")
            publishControls()
            return
        }
        notifyStatus("Finding focus…")
        publishControls()
        let tapArmed = focusSession.isTapArmed
        let tapLens = focusSession.tapReadyLensPosition
        let point = focusSession.lastTapPoint ?? CGPoint(x: 0.5, y: 0.5)
        _ = adaptiveCoordinator.begin(
            tapArmed: tapArmed,
            tapLensPosition: tapLens,
            focusPoint: point,
            deviceIdentifier: adaptiveDeviceIdentifier,
            deviceType: "builtInWideAngleCamera"
        )
    }
#endif

    private func beginProductionAdaptiveBestSingleOnSessionQueue() {
        guard canMutateDevice(),
              captureSession.isRunning,
              lifecycle.state == .running,
              !captureSession.isInterrupted,
              runIntent.isAppActive
        else {
            ProductCameraFoundationTelemetry.log(
                "PRODUCTION_ADAPTIVE_BEGIN",
                "rejected reason=session_not_ready state=\(lifecycle.state.rawValue)"
            )
            notifyProductionBestSingleFailed("session_not_ready")
            return
        }
        if bestSingleCoordinator.isActive {
            return
        }
#if DEBUG
        if adaptiveCoordinator.isActive {
            ProductCameraFoundationTelemetry.log("PRODUCTION_ADAPTIVE_BEGIN", "rejected reason=lab_adaptive_active")
            notifyProductionBestSingleFailed("lab_adaptive_active")
            return
        }
#endif
        notifyStatus("Capturing…")
        publishControls()
        let tapArmed = focusSession.isTapArmed
        let tapLens = focusSession.tapReadyLensPosition
        let point = focusSession.lastTapPoint ?? CGPoint(x: 0.5, y: 0.5)
        let started = bestSingleCoordinator.begin(
            tapArmed: tapArmed,
            tapLensPosition: tapLens,
            focusPoint: point,
            deviceIdentifier: adaptiveDeviceIdentifier,
            deviceType: "builtInWideAngleCamera"
        )
        if !started {
            notifyProductionBestSingleFailed("already_active")
        }
    }

    private func handleProductionBestSingle(_ result: Result<ProductEncodedPhoto, ProductPhotoCaptureError>) {
        switch result {
        case .success(let photo):
            ProductCameraFoundationTelemetry.logBracket(
                "PRODUCTION_BEST_SINGLE",
                "id=\(photo.id.uuidString) pixels=\(photo.pixelWidth)x\(photo.pixelHeight) bytes=\(photo.data.count) reason=\(bestSingleCoordinator.lastCommittedReason) retainedJPEG=\(bestSingleCoordinator.testingRetainedJPEGCount)"
            )
            publishEncoded(photo)
        case .failure(let error):
            notifyProductionBestSingleFailed(String(describing: error))
        }
        publishControls()
        if lifecycle.closeRequested || !stopWaiters.isEmpty {
            finishTeardownOnSessionQueue()
        } else {
            reconcileRunningState(reason: "adaptive_best_single_finished")
        }
    }

    private func notifyProductionBestSingleFailed(_ reason: String) {
        ProductCameraFoundationTelemetry.log("PRODUCTION_ADAPTIVE_FAILED", "reason=\(reason)")
        notifyStatus("Capture failed")
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidFailStill(reason)
        }
    }

    private func restoreAutoFocusOnSessionQueue() {
        guard canMutateDevice() else { return }
        settleCoordinator.cancel(reason: "auto")
        guard focusSession.requestAuto() else { return }
        focusSession.recordMutationQueue(threadCategory())
        _ = deviceAdapter.resumeContinuous(
            resetPointToCenter: false,
            lockAEWB: focusSession.isAEWBLocked,
            keepManualFocus: false
        )
        ProductCameraFoundationTelemetry.logFocus("AUTO_RESTORED", "mode=continuousAutoFocus")
        notifyStatus("Auto focus")
        publishControls()
    }

    private func startSettle(purpose: ProductCameraSettlePurpose) {
        let policy: ProductCameraSettlePolicy = purpose == .lock ? .lock : .still
        let token = settleCoordinator.begin(trigger: purpose.rawValue, policy: policy, sample: { [weak self] in
            self?.deviceAdapter.snapshot ?? .unknown
        }) { [weak self] outcome in
            self?.handleSettle(outcome)
        }
        focusSession.attachSettleToken(token)
    }

    private func handleSettle(_ outcome: ProductCameraSettleOutcome) {
        ProductCameraFoundationTelemetry.logMemory("AFTER_SETTLE", "result=\(outcome.result.rawValue)")
        guard let purpose = focusSession.completeSettle(
            token: outcome.token,
            result: outcome.result,
            snapshot: outcome.snapshot,
            elapsedMs: outcome.elapsedMs,
            stableMs: outcome.stableMs
        ) else {
            publishControls()
            return
        }
        lastSettleSnapshot = outcome.snapshot
        lastSettleForCapture = outcome.result == .cancelled ? lastSettleForCapture : outcome.result
        switch purpose {
        case .shutter:
            if outcome.result != .cancelled, focusSession.isAppActive, canMutateDevice() {
                captureOnSessionQueue()
            } else {
                publishControls()
            }
        case .tap, .adaptiveTarget:
            if outcome.result != .cancelled, focusSession.isTapArmed {
                ProductCameraFoundationTelemetry.logFocus(
                    "TAP_READY",
                    "generation=\(focusSession.tapGeneration) lensPosition=\(ProductCameraFocusMath.formatLens(outcome.snapshot.lensPosition)) elapsedMs=\(outcome.elapsedMs) focusExposureReady=\(outcome.focusExposureReady) \(outcome.wbReady ? "wbReady" : "wbStillAdjusting")"
                )
                ProductCameraFoundationTelemetry.logFocus(
                    "TAP_FOCUS_HELD",
                    "generation=\(focusSession.tapGeneration)"
                )
                if purpose == .adaptiveTarget, focusSession.adaptiveTarget != nil {
                    notifyStatus("Adaptive target set")
                } else {
                    notifyStatus("Tap Ready")
                }
            } else {
                notifyStatus("Running — rear wide 1×")
            }
            publishControls()
        case .lock:
            if outcome.result != .cancelled, canMutateDevice() {
                applyExposureLock(settleOutcome: outcome)
            } else {
                publishControls()
            }
        }
    }

    private func cancelPendingFocusWork(reason: String) {
        manualTimeoutWork?.cancel()
        manualTimeoutWork = nil
        if reason == "background" {
            focusSession.handleBackground()
        }
        settleCoordinator.cancel(reason: reason)
    }

    private func applyRearPolicyOptics(_ camera: AVCaptureDevice) {
        rearZoomMapping = ProductCameraVirtualZoomMapper.mapping(for: camera)
        _ = deviceAdapter.applyRearDeviceOptics(
            zoomFactor: CGFloat(rearZoomMapping.videoZoomFactor),
            enableAutoConstituentSwitching: rearSelection.enablesAutoConstituentSwitching && camera.isVirtualDevice
        )
        let constituent = ProductCameraRearDeviceTelemetry.constituentName(for: camera)
        ProductCameraFoundationTelemetry.log(
            "PRODUCTION_REAR_DEVICE_SELECTED",
            [
                "policy=\(rearSelection.policy.rawValue)",
                "type=\(camera.deviceType.rawValue)",
                "reason=\(rearSelection.reason)",
                "virtual=\(camera.isVirtualDevice)",
                "constituent=\(constituent)",
                "autoSwitch=\(rearSelection.enablesAutoConstituentSwitching)",
                "videoZoom=\(String(format: "%.2f", camera.videoZoomFactor))",
                "displayZoom=\(String(format: "%.2f", ProductCameraRearDeviceTelemetry.displayZoomFactor(videoZoom: Double(camera.videoZoomFactor), mapping: rearZoomMapping)))"
            ].joined(separator: " ")
        )
        startConstituentObservation(for: camera)
        publishRearDeviceSummary()
    }

    private func startConstituentObservation(for camera: AVCaptureDevice) {
        stopConstituentObservation()
        lastReportedConstituent = ProductCameraRearDeviceTelemetry.constituentName(for: camera)
        guard camera.isVirtualDevice else { return }
        constituentObservation = camera.observe(\.activePrimaryConstituent, options: [.old, .new]) { [weak self] device, _ in
            guard let self else { return }
            self.sessionQueue.async {
                self.handleConstituentChange(device, reason: "kvo")
            }
        }
    }

    private func stopConstituentObservation() {
        constituentObservation?.invalidate()
        constituentObservation = nil
    }

    private func handleConstituentChange(_ camera: AVCaptureDevice, reason: String) {
        let name = ProductCameraRearDeviceTelemetry.constituentName(for: camera)
        guard name != lastReportedConstituent else { return }
        let from = lastReportedConstituent
        let snapshot = deviceAdapter.snapshot
        ProductCameraFoundationTelemetry.log(
            "CONSTITUENT_SWITCH",
            [
                "reason=\(reason)",
                "from=\(from ?? "none")",
                "to=\(name)",
                "transition=\(ProductCameraRearDeviceTelemetry.constituentTransition(from: from, to: name))",
                "videoZoom=\(String(format: "%.2f", camera.videoZoomFactor))",
                "lensPosition=\(ProductCameraFocusMath.formatLens(snapshot.lensPosition))",
                "constituentMinFocusDistanceMm=\(ProductCameraRearDeviceTelemetry.constituentMinFocusDistanceMm(for: camera))"
            ].joined(separator: " ")
        )
        lastReportedConstituent = name
        publishRearDeviceSummary()
    }

    private func publishRearDeviceSummary() {
        let text = device.map { ProductCameraRearDeviceTelemetry.constituentName(for: $0) } ?? ""
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidUpdateRearDeviceSummary(text)
        }
    }

    private func installSubjectAreaObserver(for camera: AVCaptureDevice) {
        removeSubjectAreaObserver()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(subjectAreaDidChange(_:)),
            name: .AVCaptureDeviceSubjectAreaDidChange,
            object: camera
        )
        subjectAreaDevice = camera
        focusSession.setSubjectAreaObserverInstalled(true)
    }

    private func removeSubjectAreaObserver() {
        if let subjectAreaDevice {
            NotificationCenter.default.removeObserver(
                self,
                name: .AVCaptureDeviceSubjectAreaDidChange,
                object: subjectAreaDevice
            )
        }
        subjectAreaDevice = nil
        focusSession.setSubjectAreaObserverInstalled(false)
    }

    @objc private func subjectAreaDidChange(_ notification: Notification) {
        sessionQueue.async { [weak self] in
            guard let self, self.canMutateDevice() else { return }
            guard self.focusSession.handleSubjectAreaChange() else { return }
            self.settleCoordinator.cancel(reason: "subject_area")
            self.focusSession.recordMutationQueue(self.threadCategory())
            _ = self.deviceAdapter.resumeContinuous(
                resetPointToCenter: true,
                lockAEWB: self.focusSession.isAEWBLocked,
                keepManualFocus: self.focusSession.labFocusMode == .manual
            )
            ProductCameraFoundationTelemetry.logFocus("SUBJECT_AREA_CHANGED", "action=resume_continuous")
            self.publishControls()
        }
    }

    private func publishControls() {
        let snapshot = deviceAdapter.snapshot
        let controls = focusSession.labControls(
            isCapturing: lifecycle.captureInFlight,
            lensPosition: snapshot.lensPosition,
            snapshot: snapshot
        )
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidUpdateControls(controls)
        }
    }

#if DEBUG
    private func persistLabCaptureArtifacts(
        stored: ProductEncodedPhoto,
        diagnostics: ProductCameraCaptureDiagnostics?
    ) {
        do {
            try ProductCameraFoundationStore.replaceLatest(with: stored.data)
            if let diagnostics {
                let records = try ProductCameraFocusPlaneStore.append(
                    data: stored.data,
                    diagnostics: diagnostics,
                    photo: stored
                )
                publishFocusPlanes(records)
            }
        } catch {
            ProductCameraFoundationTelemetry.log("STORE", "replace_failed=\(error.localizedDescription)")
        }
    }

    private func publishFocusPlanes(_ records: [ProductCameraFocusPlaneRecord]) {
        let items = records.map { record in
            ProductCameraFocusPlaneItem(
                id: record.captureID,
                captureMode: ProductCameraCaptureMode.fromStored(record.captureMode) ?? .auto,
                actualLensPosition: record.actualLensPosition,
                thumbnail: ProductCameraFocusPlaneStore.boundedThumbnail(for: record)
            )
        }
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidUpdateFocusPlanes(items)
        }
    }
#endif

    private func cancelAdaptiveResearch(reason: String) {
        let mapped: ProductCameraAdaptiveBracketCancelReason
        switch reason {
        case "close": mapped = .close
        case "background": mapped = .background
        case "interruption": mapped = .interruption
        case "runtimeError": mapped = .runtimeError
        case "serviceDeinit": mapped = .serviceDeinit
        default: mapped = .superseded
        }
        bestSingleCoordinator.cancel(reason: mapped.rawValue)
#if DEBUG
        adaptiveCoordinator.cancel(reason: mapped.rawValue, retainWritten: false)
#endif
    }

    private func resumeAdaptiveResearchIfNeeded() {
        bestSingleCoordinator.resumeDeferredRestoreIfNeeded()
#if DEBUG
        adaptiveCoordinator.resumeDeferredRestoreIfNeeded()
#endif
    }

    private func handleAdaptiveMemoryWarning() {
        bestSingleCoordinator.handleMemoryWarning()
#if DEBUG
        adaptiveCoordinator.handleMemoryWarning()
#endif
    }

    // MARK: - Notifications

    private func installObserversIfNeeded() {
        guard !observersInstalled else { return }
        observersInstalled = true
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(sessionInterrupted(_:)), name: .AVCaptureSessionWasInterrupted, object: captureSession)
        center.addObserver(self, selector: #selector(sessionInterruptionEnded(_:)), name: .AVCaptureSessionInterruptionEnded, object: captureSession)
        center.addObserver(self, selector: #selector(sessionRuntimeError(_:)), name: .AVCaptureSessionRuntimeError, object: captureSession)
        center.addObserver(self, selector: #selector(appWillResignActive), name: UIApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(appDidEnterBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appWillEnterForeground), name: UIApplication.willEnterForegroundNotification, object: nil)
        center.addObserver(self, selector: #selector(appDidBecomeActive), name: UIApplication.didBecomeActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(memoryWarning), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }

    @objc private func sessionInterrupted(_ notification: Notification) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let reason = Self.interruptionReason(notification)
            ProductCameraFoundationTelemetry.log(
                "INTERRUPTION_BEGIN",
                "source=AVCaptureSessionWasInterrupted reason=\(reason)"
            )
            if self.runIntent.setInterrupted(true) {
                ProductCameraFoundationTelemetry.log(
                    "SESSION_INTERRUPTED",
                    "changed=true reason=\(reason) source=AVCaptureSessionWasInterrupted"
                )
            }
            self.apply(.interruptionBegan(reason))
            self.cancelAdaptiveResearch(reason: "interruption")
            self.notifyStatus("Interrupted — \(reason)")
            self.reconcileRunningState(reason: "interruption_begin")
        }
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            ProductCameraFoundationTelemetry.log(
                "INTERRUPTION_END",
                "source=AVCaptureSessionInterruptionEnded"
            )
            if self.runIntent.setInterrupted(false) {
                ProductCameraFoundationTelemetry.log(
                    "SESSION_INTERRUPTED",
                    "changed=false source=AVCaptureSessionInterruptionEnded"
                )
            }
            self.apply(.interruptionEnded)
            self.reconcileRunningState(reason: "interruption_end")
            self.resumeAdaptiveResearchIfNeeded()
        }
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? AVError
            let nsError = error as NSError?
            let code = error.map { String(describing: $0.code) } ?? "unknown"
            let domain = nsError?.domain ?? "none"
            let description = error?.localizedDescription ?? nsError?.localizedDescription ?? "none"
            let debug = String(describing: error ?? nsError as Any)
            ProductCameraFoundationTelemetry.log(
                "RUNTIME_ERROR",
                "code=\(code) domain=\(domain) description=\(description) debug=\(debug) state=\(self.lifecycle.state.rawValue) sessionRunning=\(self.captureSession.isRunning) appActive=\(self.runIntent.isAppActive)"
            )
            self.cancelAdaptiveResearch(reason: "runtimeError")
            if error?.code == .mediaServicesWereReset {
                if self.lifecycle.closeRequested {
                    self.finishTeardownOnSessionQueue()
                    return
                }
                self.didConfigure = false
                self.runIntent.isConfigured = false
                self.configureIfNeeded(reason: "reset")
                self.reconcileRunningState(reason: "media_reset")
            } else {
                let outcome = self.apply(.runtimeError(code))
                if outcome.to == .failed {
                    self.notifyStatus("Camera runtime error. \(code)")
                } else {
                    ProductCameraFoundationTelemetry.log(
                        "RUNTIME_ERROR",
                        "handled=inactive_noop note=\(outcome.note ?? "") code=\(code)"
                    )
                    self.notifyStatus("Runtime error while inactive — \(code)")
                }
            }
        }
    }

    @objc private func appWillResignActive() {
        sessionQueue.async { [weak self] in
            self?.cancelPendingFocusWork(reason: "background")
            self?.cancelAdaptiveResearch(reason: "background")
            self?.publishControls()
            self?.setAppActive(false, reason: "will_resign_active")
        }
    }

    @objc private func appDidEnterBackground() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            ProductCameraFoundationTelemetry.log(
                "BACKGROUND",
                "state=\(self.lifecycle.state.rawValue) activeDelegates=\(self.activeCaptures.count)"
            )
            self.cancelPendingFocusWork(reason: "background")
            self.cancelAdaptiveResearch(reason: "background")
            self.publishControls()
            self.setAppActive(false, reason: "background")
        }
    }

    @objc private func appWillEnterForeground() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            ProductCameraFoundationTelemetry.log(
                "FOREGROUND",
                "state=\(self.lifecycle.state.rawValue) note=wait_for_active"
            )
        }
    }

    @objc private func appDidBecomeActive() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.focusSession.handleForeground()
            if self.canMutateDevice() {
                self.focusSession.recordMutationQueue(self.threadCategory())
                _ = self.deviceAdapter.resumeContinuous(
                    resetPointToCenter: false,
                    lockAEWB: self.focusSession.isAEWBLocked,
                    keepManualFocus: self.focusSession.labFocusMode == .manual || self.focusSession.isTapArmed
                )
            }
            self.setAppActive(true, reason: "did_become_active")
            self.resumeAdaptiveResearchIfNeeded()
            self.publishControls()
        }
    }

    private func setAppActive(_ active: Bool, reason: String) {
        if runIntent.setAppActive(active) {
            ProductCameraFoundationTelemetry.log("APP_ACTIVE", "changed=\(active)")
        }
        if lifecycle.closeRequested, !active {
            finishTeardownOnSessionQueue()
            return
        }
        reconcileRunningState(reason: reason)
    }

    @objc private func memoryWarning() {
        ProductCameraFoundationTelemetry.log("MEMORY_WARNING")
        ProductCameraFoundationTelemetry.logMemory("MEMORY_WARNING")
        sessionQueue.async { [weak self] in
            self?.handleAdaptiveMemoryWarning()
        }
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidReceiveMemoryWarning()
        }
    }

    // MARK: - Lifecycle / UI hops

    @discardableResult
    private func apply(_ event: ProductCameraLifecycleEvent) -> ProductCameraLifecycleOutcome {
        let outcome = lifecycle.apply(event)
        if outcome.accepted {
            ProductCameraFoundationTelemetry.log(
                "STATE",
                "from=\(outcome.from.rawValue) to=\(outcome.to.rawValue)\(outcome.note.map { " note=\($0)" } ?? "")"
            )
        } else {
            ProductCameraFoundationTelemetry.log(
                "STATE",
                "rejected from=\(outcome.from.rawValue) event=\(String(describing: event)) note=\(outcome.note ?? "")"
            )
        }
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidTransition(outcome)
        }
        return outcome
    }

    private func publishAuthorization(_ status: AVAuthorizationStatus) {
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidUpdateAuthorization(status)
        }
    }

    private func publishPreviewReady() {
        guard !lifecycle.closeRequested else { return }
        let observer = self.observer
        let session = captureSession
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.didDetachPreview else { return }
            observer?.captureServiceDidBecomePreviewReady(session)
        }
    }

    private func publishEncoded(_ photo: ProductEncodedPhoto) {
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidProduceEncodedPhoto(photo)
        }
    }

    private func notifyStatus(_ text: String) {
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidUpdateStatus(text)
        }
    }

    private func threadCategory() -> String {
        ProductCameraFoundationTelemetry.threadCategory(sessionQueue: sessionQueue)
    }

    private static func authName(_ status: AVAuthorizationStatus) -> String {
        switch status {
        case .notDetermined: return "notDetermined"
        case .authorized: return "authorized"
        case .denied: return "denied"
        case .restricted: return "restricted"
        @unknown default: return "unknown"
        }
    }

    private static func interruptionReason(_ notification: Notification) -> String {
        guard
            let value = notification.userInfo?[AVCaptureSessionInterruptionReasonKey] as? NSNumber,
            let reason = AVCaptureSession.InterruptionReason(rawValue: value.intValue)
        else { return "unspecified" }
        switch reason {
        case .videoDeviceNotAvailableInBackground: return "background"
        case .audioDeviceInUseByAnotherClient: return "audioInUse"
        case .videoDeviceInUseByAnotherClient: return "videoInUse"
        case .videoDeviceNotAvailableWithMultipleForegroundApps: return "splitView"
        case .videoDeviceNotAvailableDueToSystemPressure: return "systemPressure"
        case .sensitiveContentMitigationActivated: return "sensitiveContent"
        @unknown default: return "other"
        }
    }

    /// Prefer 4032×3024. Never select 24MP/48MP dimensions.
    static func selectSafe12MPDimensions(from supported: [CMVideoDimensions]) -> CMVideoDimensions {
        let capPixels = 12_200_000
        let preferred = supported.first { $0.width == 4032 && $0.height == 3024 }
            ?? supported.first { $0.width == 3024 && $0.height == 4032 }
        if let preferred { return preferred }
        let safe = supported.filter { Int($0.width) * Int($0.height) <= capPixels }
        if let best = safe.max(by: { Int($0.width) * Int($0.height) < Int($1.width) * Int($1.height) }) {
            return best
        }
        return CMVideoDimensions(width: 4032, height: 3024)
    }

    static func describe(_ dimensions: [CMVideoDimensions]) -> String {
        dimensions.map { "\($0.width)x\($0.height)" }.joined(separator: ",")
    }
}

extension ProductCaptureService: ProductCameraAdaptiveBracketActing {
    func currentSnapshot() -> ProductCameraSettleSnapshot {
        deviceAdapter.snapshot
    }

    func restoreContinuousAutofocus(point: CGPoint) {
        focusSession.recordMutationQueue(threadCategory())
        _ = deviceAdapter.resumeContinuous(
            resetPointToCenter: false,
            lockAEWB: focusSession.isAEWBLocked,
            keepManualFocus: false
        )
        if deviceAdapter.device?.isFocusPointOfInterestSupported == true {
            _ = deviceAdapter.applyTap(
                ProductCameraTapPlan(
                    devicePoint: point,
                    accepted: true,
                    setFocusPoint: true,
                    setExposurePoint: !focusSession.isAEWBLocked,
                    focusMode: "continuousAutoFocus",
                    exposureMode: nil
                )
            )
        }
    }

    func lockFocus(position: Float, token: UInt64, completion: @escaping (UInt64, Float) -> Void) -> Bool {
        focusSession.recordMutationQueue(threadCategory())
        return deviceAdapter.setManualFocus(lensPosition: position, token: token, completion: completion)
    }

    func lockExposureWhiteBalance() -> ProductCameraExposureLockSnapshot? {
        focusSession.recordMutationQueue(threadCategory())
        guard let snapshot = deviceAdapter.lockAEWB(bias: focusSession.exposureBias) else { return nil }
        focusSession.adoptExternalAEWBLock(snapshot)
        return snapshot
    }

    func restoreNormalDeviceModes(
        sequenceID: UUID,
        reason: ProductCameraAdaptiveRestoreReason
    ) -> ProductCameraAdaptiveRestoreOutcome {
        _ = sequenceID
        _ = reason
        dispatchPrecondition(condition: .onQueue(sessionQueue))
        if lifecycle.closeRequested || focusSession.isClosed || deviceAdapter.isInvalidated || deviceAdapter.device == nil {
            return .skipped("unavailable")
        }
        if !activeCaptures.isEmpty {
            return .deferred("photoInFlight")
        }
        if captureSession.isInterrupted || lifecycle.state == .interrupted {
            return .deferred("interrupted")
        }
        if !captureSession.isRunning || !canMutateDevice() {
            return .deferred("sessionNotRunning")
        }
        focusSession.recordMutationQueue(threadCategory())
        _ = focusSession.requestUnlock()
        guard deviceAdapter.restoreAcceptedStillModes() else {
            return .deferred("deviceLockFailed")
        }
        let snapshot = deviceAdapter.snapshot
        let subjectArea = deviceAdapter.device?.isSubjectAreaChangeMonitoringEnabled ?? true
        return .restored(
            focus: snapshot.focusMode,
            exposure: snapshot.exposureMode,
            whiteBalance: snapshot.whiteBalanceMode,
            subjectAreaMonitoring: subjectArea
        )
    }

    func consumeAdaptiveTapArm() {
        focusSession.consumeTapArmAfterAdaptive()
    }

    func peekAdaptiveSubjectTarget() -> ProductCameraAdaptiveSubjectTarget? {
        focusSession.peekAdaptiveSubjectTarget()
    }

    func consumeAdaptiveSubjectTarget(reason: String, sequenceID: UUID) {
        focusSession.consumeAdaptiveSubjectTarget(reason: reason, sequenceID: sequenceID)
    }

    var canRestoreDeviceModes: Bool {
        canMutateDevice()
            && !deviceAdapter.isInvalidated
            && deviceAdapter.device != nil
            && captureSession.isRunning
            && !captureSession.isInterrupted
            && lifecycle.state != .interrupted
            && activeCaptures.isEmpty
    }

    func startSettle(
        trigger: String,
        policy: ProductCameraSettlePolicy,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) -> UInt64 {
        settleCoordinator.begin(
            trigger: trigger,
            policy: policy,
            sample: { [weak self] in self?.deviceAdapter.snapshot ?? .unknown },
            completion: completion
        )
    }

    func cancelSettle(reason: String) {
        settleCoordinator.cancel(reason: reason)
    }

    func requestPhoto(completion: @escaping (Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void) {
        let productionActive = bestSingleCoordinator.isActive && !bestSingleCoordinator.didComplete
#if DEBUG
        let labActive = adaptiveCoordinator.isActive && !adaptiveCoordinator.didComplete
        let allow = productionActive || labActive
#else
        let allow = productionActive
#endif
        guard allow else {
            completion(.failure(.processingFailed("adaptive_complete")))
            return
        }
        let outcome = apply(.captureRequested)
        guard outcome.accepted, let photoOutput else {
            completion(.failure(.processingFailed("capture_rejected")))
            return
        }
        let settings = makePhotoSettings()
        let capture = ProductPhotoCapture(settings: settings) { [weak self] id, result in
            self?.sessionQueue.async {
                self?.finishCapture(id: id, result: result)
            }
        }
        bracketPhotoCompletions[capture.id] = completion
        activeCaptures[capture.id] = capture
        ProductCameraFoundationTelemetry.log(
            "CAPTURE_BEGIN",
            "id=\(capture.id.uuidString) activeDelegates=\(activeCaptures.count) mode=adaptiveBestSingle"
        )
        photoOutput.capturePhoto(with: settings, delegate: capture)
    }

    var canCapture: Bool { lifecycle.canCapture && canMutateDevice() && captureSession.isRunning }
    var isAppActive: Bool { runIntent.isAppActive && focusSession.isAppActive }
    var isClosed: Bool { focusSession.isClosed || lifecycle.closeRequested }
    var isInterrupted: Bool { captureSession.isInterrupted || lifecycle.state == .interrupted }
}

#if DEBUG
extension ProductCaptureService: ProductCameraAdaptiveBracketObserving {
    func adaptiveBracketDidUpdate(_ progress: ProductCameraAdaptiveBracketProgress) {
        focusSession.updateAdaptiveProgress(progress)
        notifyStatus(progress.statusText)
        publishControls()
    }

    func adaptiveBracketDidFinish(_ result: ProductCameraAdaptiveBracketUIResult, thumbnail: UIImage?) {
        focusSession.endAdaptiveSequence()
        if let thumbnail {
            let observer = self.observer
            DispatchQueue.main.async {
                observer?.captureServiceDidProduceThumbnail(thumbnail, captureID: result.sequenceID, elapsedMs: 0)
            }
        }
        notifyStatus(result.statusText)
        publishControls()
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidFinishAdaptiveBracket(result)
        }
    }

    func adaptiveBracketDidFinishDiagnostics(sequenceID: UUID) {
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidFinishAdaptiveDiagnostics(sequenceID: sequenceID)
        }
    }

    func adaptiveBracketDidBecomeExportable(sequenceID: UUID) {
        let observer = self.observer
        DispatchQueue.main.async {
            observer?.captureServiceDidMarkAdaptiveExportable(sequenceID: sequenceID)
        }
    }
}
#endif
