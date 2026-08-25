import AVFoundation
import CoreMedia
import Foundation

/// Queue-confined Gate 2 focus/exposure state. All mutations must occur on `sessionQueue`.
final class ProductCameraFocusSession: @unchecked Sendable {
    private(set) var generation: UInt64 = 0
    private(set) var isSettling = false
    private(set) var settlePurpose: ProductCameraSettlePurpose?
    private(set) var settleToken: UInt64 = 0
    private(set) var isManualPending = false
    private(set) var manualToken: UInt64 = 0
    private(set) var isLockPending = false
    private(set) var isAEWBLocked = false
    private(set) var labFocusMode: ProductCameraLabFocusMode = .auto
    private(set) var closeRequested = false
    private(set) var isClosed = false
    private(set) var isAppActive = true
    private(set) var exposureBias: Float = 0
    private(set) var lastTapPoint: CGPoint?
    private(set) var adaptiveTarget: ProductCameraAdaptiveSubjectTarget?
    private(set) var lastRequestedLensPosition: Float?
    private(set) var lastActualLensPosition: Float?
    private(set) var lastSettleResult: ProductCameraSettleResult?
    private(set) var lastSettleElapsedMs: Int = 0
    private(set) var lastSettleStableMs: Int = 0
    private(set) var captureMode: ProductCameraCaptureMode = .auto
    private(set) var lastLockInvariantFailed = false
    private(set) var lastLockSnapshot: ProductCameraExposureLockSnapshot?
    private(set) var lastManualLabel: String?
    private(set) var subjectAreaObserverInstalled = false
    private(set) var capabilities = ProductCameraDeviceCapabilities.unsupported
    private(set) var mutationQueueCategories: [String] = []
    private(set) var lastManualResult: ProductCameraManualFocusResult?
    private(set) var tapGeneration: UInt64 = 0
    private(set) var isTapArmed = false
    private(set) var tapReadyLensPosition: Float?
    private(set) var lastTapLensDelta: Float = 0
    private(set) var lastSettleReused = false
    private(set) var pendingTapConsumeGeneration: UInt64 = 0
    private(set) var lastConsumedTapGeneration: UInt64 = 0
    private(set) var isAdaptiveSequenceActive = false
    private(set) var adaptiveProgress = ProductCameraAdaptiveBracketProgress.idle

    var isBusy: Bool { isSettling || isManualPending || isLockPending || isAdaptiveSequenceActive }

    func configure(capabilities: ProductCameraDeviceCapabilities) {
        self.capabilities = capabilities
        exposureBias = 0
        labFocusMode = .auto
        captureMode = .auto
        isAEWBLocked = false
        lastLockSnapshot = nil
    }

    func recordMutationQueue(_ category: String) {
        mutationQueueCategories.append(category)
    }

    var allMutationsOnSessionQueue: Bool {
        mutationQueueCategories.allSatisfy { $0 == "sessionQueue" }
    }

    @discardableResult
    func bumpGeneration() -> UInt64 {
        generation += 1
        return generation
    }

    func isCurrent(_ token: UInt64) -> Bool {
        token == generation && !isClosed
    }

    func setSubjectAreaObserverInstalled(_ installed: Bool) {
        subjectAreaObserverInstalled = installed
    }

    func requestShutter(snapshot: ProductCameraSettleSnapshot) -> ProductCameraShutterDecision {
        if isClosed || closeRequested { return .rejected("closed") }
        if !isAppActive { return .rejected("inactive") }
        if isAdaptiveSequenceActive { return .rejected("sequence_active") }
        if isSettling { return .rejected("settling") }
        if isManualPending { return .rejected("manual_pending") }
        if isLockPending { return .rejected("lock_pending") }
        if captureMode == .adaptive || labFocusMode == .adaptive {
            isAdaptiveSequenceActive = true
            adaptiveProgress = ProductCameraAdaptiveBracketProgress(
                isActive: true,
                stage: .findingFocus,
                capturedCount: 0,
                plannedCount: 3,
                progress: 0.08,
                statusText: "Finding focus…"
            )
            return .beginAdaptive
        }
        lastActualLensPosition = snapshot.lensPosition
        lastSettleReused = false
        if isTapArmed {
            let ready = tapReadyLensPosition ?? snapshot.lensPosition
            let delta = abs(snapshot.lensPosition - ready)
            lastTapLensDelta = delta
            if snapshot.isAdjustingFocus || snapshot.isAdjustingExposure || delta > ProductCameraFocusMath.tapLensDeltaLimit {
                isTapArmed = false
                tapReadyLensPosition = nil
            } else {
                lastSettleReused = true
                return .captureNow(result: lastSettleResult ?? .settled, snapshot: snapshot)
            }
        }
        isSettling = true
        settlePurpose = .shutter
        settleToken = bumpGeneration()
        return .beginSettle
    }

    func attachSettleToken(_ token: UInt64) {
        settleToken = token
    }

    func requestTap(point: CGPoint, previewPoint: CGPoint? = nil) -> ProductCameraTapPlan {
        let plan = ProductCameraFocusMath.tapPlan(
            point: point,
            capabilities: capabilities,
            aeLocked: isAEWBLocked
        )
        guard plan.accepted, !isClosed, !closeRequested, !isAdaptiveSequenceActive else {
            return ProductCameraTapPlan(
                devicePoint: plan.devicePoint,
                accepted: false,
                setFocusPoint: false,
                setExposurePoint: false,
                focusMode: nil,
                exposureMode: nil
            )
        }
        let keepAdaptive = labFocusMode == .adaptive || captureMode == .adaptive
        invalidatePendingOperations(reason: keepAdaptive ? "adaptive_target" : "tap")
        lastTapPoint = plan.devicePoint
        if !keepAdaptive {
            captureMode = .tap
            labFocusMode = .tap
            clearAdaptiveTarget(reason: "modeChanged")
        }
        isTapArmed = false
        tapReadyLensPosition = nil
        lastSettleReused = false
        isSettling = true
        settlePurpose = keepAdaptive ? .adaptiveTarget : .tap
        settleToken = bumpGeneration()
        tapGeneration = generation
        if keepAdaptive {
            setAdaptiveTarget(
                previewPoint: previewPoint ?? plan.devicePoint,
                devicePoint: plan.devicePoint,
                generation: generation
            )
        }
        return plan
    }

    func requestManual(position: Float, label: String) -> ProductCameraManualDecision {
        if isClosed || closeRequested { return .rejected("closed") }
        if !isAppActive { return .rejected("inactive") }
        if isAdaptiveSequenceActive { return .rejected("sequence_active") }
        guard capabilities.supportsLockedFocus else { return .unavailable }
        let clamped = ProductCameraFocusMath.clampLensPosition(position)
        let resolvedLabel = ProductCameraFocusMath.resolvedManualLabel(position: clamped, label: label)
        invalidatePendingOperations(reason: "manual")
        clearAdaptiveTarget(reason: "modeChanged")
        isManualPending = true
        lastRequestedLensPosition = clamped
        lastManualLabel = resolvedLabel
        lastManualResult = nil
        labFocusMode = .manual
        captureMode = ProductCameraFocusMath.manualCaptureMode(position: clamped, label: resolvedLabel)
        manualToken = bumpGeneration()
        return .apply(position: clamped, label: resolvedLabel)
    }

    func requestTapMode() -> Bool {
        if isClosed || closeRequested || isAdaptiveSequenceActive { return false }
        invalidatePendingOperations(reason: "tap_mode")
        labFocusMode = .tap
        captureMode = .tap
        lastRequestedLensPosition = nil
        clearAdaptiveTarget(reason: "modeChanged")
        bumpGeneration()
        return true
    }

    func requestAuto() -> Bool {
        if isClosed || closeRequested || isAdaptiveSequenceActive { return false }
        invalidatePendingOperations(reason: "auto")
        labFocusMode = .auto
        captureMode = .auto
        lastRequestedLensPosition = nil
        clearAdaptiveTarget(reason: "modeChanged")
        bumpGeneration()
        return true
    }

    func requestAdaptive() -> Bool {
        if isClosed || closeRequested || isAdaptiveSequenceActive { return false }
        let armed = isTapArmed
        let ready = tapReadyLensPosition
        let point = lastTapPoint
        let tapGen = tapGeneration
        invalidatePendingOperations(reason: "adaptive")
        if armed {
            isTapArmed = true
            tapReadyLensPosition = ready
            lastTapPoint = point
            tapGeneration = tapGen
        }
        labFocusMode = .adaptive
        captureMode = .adaptive
        lastRequestedLensPosition = nil
        bumpGeneration()
        return true
    }

    @discardableResult
    func requestAdaptiveShutter() -> Bool {
        if isClosed || closeRequested { return false }
        if !isAppActive { return false }
        if isAdaptiveSequenceActive { return false }
        if isSettling || isManualPending || isLockPending { return false }
        isAdaptiveSequenceActive = true
        adaptiveProgress = ProductCameraAdaptiveBracketProgress(
            isActive: true,
            stage: .findingFocus,
            capturedCount: 0,
            plannedCount: 3,
            progress: 0.08,
            statusText: "Finding focus…"
        )
        return true
    }

    func endAdaptiveSequence() {
        isAdaptiveSequenceActive = false
        adaptiveProgress.isActive = false
        isAEWBLocked = false
        lastLockSnapshot = nil
        isLockPending = false
        consumeTapArmAfterAdaptive()
    }

    func consumeTapArmAfterAdaptive() {
        if isTapArmed || pendingTapConsumeGeneration != 0 || tapGeneration != 0 {
            lastConsumedTapGeneration = tapGeneration != 0 ? tapGeneration : pendingTapConsumeGeneration
        }
        pendingTapConsumeGeneration = 0
        clearTapArm()
    }

    func updateAdaptiveProgress(_ progress: ProductCameraAdaptiveBracketProgress) {
        adaptiveProgress = progress
        isAdaptiveSequenceActive = progress.isActive
    }

    func adoptExternalAEWBLock(_ snapshot: ProductCameraExposureLockSnapshot) {
        isAEWBLocked = true
        lastLockSnapshot = snapshot
        isLockPending = false
    }

    func requestLock(snapshot: ProductCameraSettleSnapshot) -> ProductCameraLockDecision {
        if isClosed || closeRequested { return .rejected("closed") }
        if !isAppActive { return .rejected("inactive") }
        if isAdaptiveSequenceActive { return .rejected("sequence_active") }
        if isBusy { return .rejected("busy") }
        isLockPending = true
        lastLockInvariantFailed = false
        isSettling = true
        settlePurpose = .lock
        settleToken = bumpGeneration()
        return .beginSettle
    }

    func finishLock(_ snapshot: ProductCameraExposureLockSnapshot) -> Bool {
        guard isLockPending, !isClosed else { return false }
        isLockPending = false
        isSettling = false
        settlePurpose = nil
        isAEWBLocked = true
        lastLockSnapshot = snapshot
        return true
    }

    func requestUnlock() -> Bool {
        if isClosed || closeRequested { return false }
        isAEWBLocked = false
        lastLockSnapshot = nil
        isLockPending = false
        return true
    }

    func applyExposureBias(_ requested: Float) -> Float {
        if isAEWBLocked { return exposureBias }
        let actual = ProductCameraFocusMath.clampExposureBiasToDevice(
            requested,
            min: capabilities.minExposureBias,
            max: capabilities.maxExposureBias
        )
        if !isClosed, !closeRequested {
            exposureBias = actual
        }
        return actual
    }

    func completeSettle(
        token: UInt64,
        result: ProductCameraSettleResult,
        snapshot: ProductCameraSettleSnapshot,
        elapsedMs: Int = 0,
        stableMs: Int = 0
    ) -> ProductCameraSettlePurpose? {
        guard isSettling, settleToken == token, !isClosed else { return nil }
        let purpose = settlePurpose
        isSettling = false
        settlePurpose = nil
        lastSettleResult = result
        lastSettleElapsedMs = elapsedMs
        lastSettleStableMs = stableMs
        lastActualLensPosition = snapshot.lensPosition
        if purpose == .lock, result == .cancelled {
            isLockPending = false
        }
        if purpose == .tap || purpose == .adaptiveTarget, result != .cancelled, snapshot.focusExposureReady {
            isTapArmed = true
            tapReadyLensPosition = snapshot.lensPosition
            lastTapLensDelta = 0
        }
        return purpose
    }

    func completeManual(token: UInt64, actual: Float, result: ProductCameraManualFocusResult) -> Bool {
        guard isManualPending, token == manualToken, !isClosed else { return false }
        isManualPending = false
        lastActualLensPosition = actual
        lastManualResult = result
        return true
    }

    func handleSubjectAreaChange() -> Bool {
        if isClosed || closeRequested { return false }
        if isAdaptiveSequenceActive { return false }
        if labFocusMode == .manual { return false }
        if isTapArmed { return false }
        if isSettling, settlePurpose == .tap || settlePurpose == .adaptiveTarget { return false }
        if isLockPending { return false }
        if settlePurpose == .shutter || settlePurpose == .lock { return false }
        lastTapPoint = CGPoint(x: 0.5, y: 0.5)
        if labFocusMode != .tap {
            captureMode = .auto
            labFocusMode = .auto
        }
        return true
    }

    func handleBackground() {
        isAppActive = false
        if isSettling {
            isSettling = false
            if settlePurpose == .lock {
                isLockPending = false
            }
            settlePurpose = nil
            bumpGeneration()
        }
        if isManualPending {
            isManualPending = false
            lastManualResult = .cancelled
            bumpGeneration()
        }
        clearTapArm()
        clearAdaptiveTarget(reason: "background")
    }

    func handleForeground() {
        isAppActive = true
    }

    func handleClose() {
        closeRequested = true
        isClosed = true
        isSettling = false
        isManualPending = false
        isLockPending = false
        isAdaptiveSequenceActive = false
        settlePurpose = nil
        subjectAreaObserverInstalled = false
        clearTapArm()
        clearAdaptiveTarget(reason: "close")
        bumpGeneration()
    }

    func markLockInvariantFailed() {
        lastLockInvariantFailed = true
    }

    func diagnostics(
        from snapshot: ProductCameraSettleSnapshot,
        settleResult: ProductCameraSettleResult,
        encodedWidth: Int = 0,
        encodedHeight: Int = 0,
        encodedByteSize: Int = 0,
        sha256: String = ""
    ) -> ProductCameraCaptureDiagnostics {
        ProductCameraCaptureDiagnostics(
            captureMode: captureMode,
            requestedLensPosition: labFocusMode == .manual ? lastRequestedLensPosition : nil,
            actualLensPosition: snapshot.lensPosition,
            settleResult: settleResult,
            settleElapsedMs: lastSettleElapsedMs,
            settleStableMs: lastSettleStableMs,
            aeLockRequested: isAEWBLocked,
            actualExposureMode: snapshot.exposureMode,
            actualWhiteBalanceMode: snapshot.whiteBalanceMode,
            iso: snapshot.iso,
            exposureDurationSeconds: snapshot.exposureDurationSeconds,
            whiteBalanceRed: snapshot.whiteBalanceRed,
            whiteBalanceGreen: snapshot.whiteBalanceGreen,
            whiteBalanceBlue: snapshot.whiteBalanceBlue,
            exposureBias: snapshot.exposureBias,
            focusMode: snapshot.focusMode,
            encodedPixelWidth: encodedWidth,
            encodedPixelHeight: encodedHeight,
            encodedByteSize: encodedByteSize,
            sha256: sha256
        )
    }

    func labControls(isCapturing: Bool, lensPosition: Float, snapshot: ProductCameraSettleSnapshot? = nil) -> ProductCameraLabControls {
        let display = ProductCameraFocusMath.displayBiasRange(
            deviceMin: capabilities.minExposureBias,
            deviceMax: capabilities.maxExposureBias
        )
        return ProductCameraLabControls(
            isSettling: isSettling,
            isManualFocusPending: isManualPending,
            isLockPending: isLockPending,
            isCapturing: isCapturing,
            isTapArmed: isTapArmed,
            isAdaptiveSequenceActive: isAdaptiveSequenceActive,
            adaptiveProgress: adaptiveProgress.progress,
            adaptiveStatusText: adaptiveProgress.statusText,
            adaptiveCapturedCount: adaptiveProgress.capturedCount,
            adaptivePlannedCount: adaptiveProgress.plannedCount,
            labFocusMode: labFocusMode,
            captureMode: captureMode,
            isAEWBLocked: isAEWBLocked,
            requestedLensPosition: lastRequestedLensPosition,
            exposureBias: exposureBias,
            minExposureBias: capabilities.minExposureBias,
            maxExposureBias: capabilities.maxExposureBias,
            displayMinExposureBias: display.lowerBound,
            displayMaxExposureBias: display.upperBound,
            lensPosition: lensPosition,
            supportsLockedFocus: capabilities.supportsLockedFocus,
            supportsExposureBias: capabilities.maxExposureBias > capabilities.minExposureBias && !isAEWBLocked,
            supportsAELock: capabilities.supportsLockedExposure,
            supportsWBLock: capabilities.supportsLockedWhiteBalance,
            iso: snapshot?.iso ?? 0,
            exposureDurationSeconds: snapshot?.exposureDurationSeconds ?? 0,
            whiteBalanceRed: snapshot?.whiteBalanceRed ?? 1,
            whiteBalanceGreen: snapshot?.whiteBalanceGreen ?? 1,
            whiteBalanceBlue: snapshot?.whiteBalanceBlue ?? 1,
            deviceFocusMode: snapshot?.focusMode ?? "",
            deviceExposureMode: snapshot?.exposureMode ?? "",
            deviceWhiteBalanceMode: snapshot?.whiteBalanceMode ?? "",
            hasAdaptiveTarget: adaptiveTarget != nil
        )
    }

    private func invalidatePendingOperations(reason: String) {
        _ = reason
        if isSettling || isManualPending || isLockPending {
            isSettling = false
            isManualPending = false
            isLockPending = false
            settlePurpose = nil
            bumpGeneration()
        }
        if reason != "shutter" && reason != "adaptive_target" {
            clearTapArm()
        }
    }

    func peekAdaptiveSubjectTarget() -> ProductCameraAdaptiveSubjectTarget? {
        adaptiveTarget
    }

    @discardableResult
    func consumeAdaptiveSubjectTarget(reason: String, sequenceID: UUID? = nil) -> ProductCameraAdaptiveSubjectTarget? {
        guard let target = adaptiveTarget else { return nil }
        adaptiveTarget = nil
        let sequence = sequenceID?.uuidString ?? "none"
        ProductCameraFoundationTelemetry.logBracket(
            "ADAPTIVE_TARGET_CONSUMED",
            "sequence=\(sequence) generation=\(target.generation) reason=\(reason)"
        )
        return target
    }

    func clearAdaptiveTarget(reason: String) {
        guard adaptiveTarget != nil else { return }
        adaptiveTarget = nil
        ProductCameraFoundationTelemetry.logBracket(
            "ADAPTIVE_TARGET_CLEARED",
            "reason=\(reason)"
        )
    }

    private func setAdaptiveTarget(previewPoint: CGPoint, devicePoint: CGPoint, generation: UInt64) {
        let preview = ProductCameraFocusMath.clampDevicePoint(previewPoint).point
        let device = ProductCameraFocusMath.clampDevicePoint(devicePoint).point
        adaptiveTarget = ProductCameraAdaptiveSubjectTarget(
            previewPoint: preview,
            devicePoint: device,
            generation: generation
        )
        ProductCameraFoundationTelemetry.logBracket(
            "ADAPTIVE_TARGET_SET",
            "previewPoint=\(ProductCameraFocusMath.formatPoint(preview)) devicePoint=\(ProductCameraFocusMath.formatPoint(device)) generation=\(generation)"
        )
    }

    func markTapHeldForCapture() {
        guard isTapArmed, tapGeneration != 0 else { return }
        pendingTapConsumeGeneration = tapGeneration
    }

    @discardableResult
    func finishTapAfterCapture() -> Bool {
        guard pendingTapConsumeGeneration != 0 else { return false }
        lastConsumedTapGeneration = pendingTapConsumeGeneration
        pendingTapConsumeGeneration = 0
        clearTapArm()
        return true
    }

    private func clearTapArm() {
        isTapArmed = false
        tapReadyLensPosition = nil
        tapGeneration = 0
        lastSettleReused = false
    }

}

// MARK: - Device adapter

final class ProductCameraDeviceAdapter: @unchecked Sendable {
    private(set) weak var device: AVCaptureDevice?
    private let sessionQueue: DispatchQueue
    private(set) var isInvalidated = false
    private(set) var lastMutationQueueCategory = ""
    private var pendingManualToken: UInt64 = 0

    init(sessionQueue: DispatchQueue) {
        self.sessionQueue = sessionQueue
    }

    func bind(_ device: AVCaptureDevice?) {
        dispatchPrecondition(condition: .onQueue(sessionQueue))
        self.device = device
        isInvalidated = device == nil
    }

    func invalidate() {
        dispatchPrecondition(condition: .onQueue(sessionQueue))
        isInvalidated = true
        pendingManualToken += 1
        device = nil
    }

    var snapshot: ProductCameraSettleSnapshot {
        dispatchPrecondition(condition: .onQueue(sessionQueue))
        guard let device else { return .unknown }
        let gains = device.deviceWhiteBalanceGains
        return ProductCameraSettleSnapshot(
            isAdjustingFocus: device.isAdjustingFocus,
            isAdjustingExposure: device.isAdjustingExposure,
            isAdjustingWhiteBalance: device.isAdjustingWhiteBalance,
            lensPosition: device.lensPosition,
            iso: device.iso,
            exposureDurationSeconds: CMTimeGetSeconds(device.exposureDuration),
            exposureTargetOffset: device.exposureTargetOffset,
            exposureBias: device.exposureTargetBias,
            focusMode: Self.focusModeName(device.focusMode),
            exposureMode: Self.exposureModeName(device.exposureMode),
            whiteBalanceMode: Self.whiteBalanceModeName(device.whiteBalanceMode),
            whiteBalanceRed: gains.redGain,
            whiteBalanceGreen: gains.greenGain,
            whiteBalanceBlue: gains.blueGain
        )
    }

    @discardableResult
    func applyInitialConfiguration(_ plan: ProductCameraInitialConfigurationPlan) -> Bool {
        mutate { device in
            if let focus = plan.focusMode, focus == "continuousAutoFocus", device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if let exposure = plan.exposureMode, exposure == "continuousAutoExposure", device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if let whiteBalance = plan.whiteBalanceMode, whiteBalance == "continuousAutoWhiteBalance", device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.isSubjectAreaChangeMonitoringEnabled = plan.enableSubjectAreaMonitoring
            if device.isSmoothAutoFocusSupported {
                device.isSmoothAutoFocusEnabled = plan.enableSmoothAF
            }
        }
    }

    @discardableResult
    func applyTap(_ plan: ProductCameraTapPlan) -> Bool {
        guard plan.accepted else { return false }
        return mutate { device in
            if plan.setFocusPoint, device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = plan.devicePoint
            }
            if plan.setExposurePoint, device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = plan.devicePoint
            }
            if plan.focusMode == "autoFocus", device.isFocusModeSupported(.autoFocus) {
                device.focusMode = .autoFocus
            }
            if plan.exposureMode == "autoExpose", device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
    }

    /// Gate 2 still-capture defaults after Adaptive: CAF + continuous AE/AWB, center POI, subject-area on.
    @discardableResult
    func restoreAcceptedStillModes() -> Bool {
        mutate { device in
            if device.isFocusPointOfInterestSupported {
                device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            if device.isExposurePointOfInterestSupported {
                device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
            }
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
            if device.isSmoothAutoFocusSupported {
                device.isSmoothAutoFocusEnabled = false
            }
        }
    }

    @discardableResult
    func applyRearDeviceOptics(zoomFactor: CGFloat, enableAutoConstituentSwitching: Bool) -> Bool {
        mutate { device in
            let minZoom = device.minAvailableVideoZoomFactor
            let maxZoom = device.maxAvailableVideoZoomFactor
            device.videoZoomFactor = min(max(zoomFactor, minZoom), maxZoom)
            if enableAutoConstituentSwitching, device.isVirtualDevice {
                device.setPrimaryConstituentDeviceSwitchingBehavior(
                    .auto,
                    restrictedSwitchingBehaviorConditions: []
                )
            }
        }
    }

    func resumeContinuous(resetPointToCenter: Bool, lockAEWB: Bool, keepManualFocus: Bool) -> Bool {
        mutate { device in
            if resetPointToCenter {
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = CGPoint(x: 0.5, y: 0.5)
                }
                if !lockAEWB, device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = CGPoint(x: 0.5, y: 0.5)
                }
            }
            if !keepManualFocus, device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if !lockAEWB {
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
            }
        }
    }

    @discardableResult
    func setExposureBias(_ value: Float) -> Float? {
        var applied: Float?
        mutate { device in
            device.setExposureTargetBias(value, completionHandler: nil)
            applied = device.exposureTargetBias
        }
        return applied
    }

    @discardableResult
    func lockAEWB(bias: Float) -> ProductCameraExposureLockSnapshot? {
        var snapshot: ProductCameraExposureLockSnapshot?
        mutate { device in
            if device.isExposureModeSupported(.locked) {
                device.exposureMode = .locked
            }
            let maxGain = device.maxWhiteBalanceGain
            let gains = ProductCameraFocusMath.clampWhiteBalanceGains(device.deviceWhiteBalanceGains, maxGain: maxGain)
            if device.isLockingWhiteBalanceWithCustomDeviceGainsSupported {
                device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
            } else if device.isWhiteBalanceModeSupported(.locked) {
                device.whiteBalanceMode = .locked
            }
            snapshot = ProductCameraExposureLockSnapshot(
                iso: device.iso,
                exposureDurationSeconds: CMTimeGetSeconds(device.exposureDuration),
                whiteBalanceGains: gains,
                exposureBias: bias
            )
        }
        return snapshot
    }

    func setManualFocus(
        lensPosition: Float,
        token: UInt64,
        completion: @escaping (UInt64, Float) -> Void
    ) -> Bool {
        pendingManualToken = token
        return mutate { device in
            guard device.isLockingFocusWithCustomLensPositionSupported else { return }
            device.setFocusModeLocked(lensPosition: lensPosition) { [weak self] _ in
                guard let self else { return }
                self.sessionQueue.async {
                    guard self.pendingManualToken == token, !self.isInvalidated else { return }
                    let actual = self.device?.lensPosition ?? lensPosition
                    completion(token, actual)
                }
            }
        }
    }

    @discardableResult
    private func mutate(_ body: (AVCaptureDevice) -> Void) -> Bool {
        dispatchPrecondition(condition: .onQueue(sessionQueue))
        lastMutationQueueCategory = ProductCameraFoundationTelemetry.threadCategory(sessionQueue: sessionQueue)
        guard !isInvalidated, let device else { return false }
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            body(device)
            return true
        } catch {
            ProductCameraFoundationTelemetry.logFocus("DEVICE_LOCK_FAILED", "error=\(error.localizedDescription)")
            return false
        }
    }

    static func focusModeName(_ mode: AVCaptureDevice.FocusMode) -> String {
        switch mode {
        case .locked: return "locked"
        case .autoFocus: return "autoFocus"
        case .continuousAutoFocus: return "continuousAutoFocus"
        @unknown default: return "unknown"
        }
    }

    static func exposureModeName(_ mode: AVCaptureDevice.ExposureMode) -> String {
        switch mode {
        case .locked: return "locked"
        case .autoExpose: return "autoExpose"
        case .continuousAutoExposure: return "continuousAutoExposure"
        case .custom: return "custom"
        @unknown default: return "unknown"
        }
    }

    static func whiteBalanceModeName(_ mode: AVCaptureDevice.WhiteBalanceMode) -> String {
        switch mode {
        case .locked: return "locked"
        case .autoWhiteBalance: return "autoWhiteBalance"
        case .continuousAutoWhiteBalance: return "continuousAutoWhiteBalance"
        @unknown default: return "unknown"
        }
    }

    var isExposureLocked: Bool { device?.exposureMode == .locked }
    var isWhiteBalanceLocked: Bool { device?.whiteBalanceMode == .locked }
}

// MARK: - Test seams

final class ProductCameraDeviceSpy {
    var capabilities = ProductCameraDeviceCapabilities.typical
    var snapshot = ProductCameraSettleSnapshot(
        isAdjustingFocus: false,
        isAdjustingExposure: false,
        isAdjustingWhiteBalance: false,
        lensPosition: 0.42,
        iso: 64,
        exposureDurationSeconds: 0.01,
        exposureTargetOffset: 0,
        exposureBias: 0,
        focusMode: "continuousAutoFocus"
    )
    var focusMode = "continuousAutoFocus"
    var exposureMode = "continuousAutoExposure"
    var whiteBalanceMode = "continuousAutoWhiteBalance"
    var focusPoint: CGPoint?
    var exposurePoint: CGPoint?
    var appliedBias: Float = 0
    var lockedGains: AVCaptureDevice.WhiteBalanceGains?
    var lastLockedLensPosition: Float?
    var mutationQueueCategories: [String] = []
    var pendingManualCompletions: [(UInt64, (UInt64, Float) -> Void)] = []
    var isInvalidated = false
    var sessionQueue: DispatchQueue?

    func recordQueue() {
        if let sessionQueue {
            dispatchPrecondition(condition: .onQueue(sessionQueue))
            mutationQueueCategories.append("sessionQueue")
        } else {
            mutationQueueCategories.append(
                ProductCameraFoundationTelemetry.threadCategory(sessionQueue: sessionQueue)
            )
        }
    }

    func applyTap(_ plan: ProductCameraTapPlan) {
        recordQueue()
        if plan.setFocusPoint { focusPoint = plan.devicePoint }
        if plan.setExposurePoint { exposurePoint = plan.devicePoint }
        if let focusMode = plan.focusMode { self.focusMode = focusMode }
        if let exposureMode = plan.exposureMode { self.exposureMode = exposureMode }
        snapshot.focusMode = self.focusMode
    }

    func resumeContinuous(resetPointToCenter: Bool, lockAEWB: Bool, keepManualFocus: Bool) {
        recordQueue()
        if resetPointToCenter {
            focusPoint = CGPoint(x: 0.5, y: 0.5)
            if !lockAEWB {
                exposurePoint = CGPoint(x: 0.5, y: 0.5)
            }
        }
        if !keepManualFocus {
            focusMode = "continuousAutoFocus"
            snapshot.focusMode = focusMode
        }
        if !lockAEWB {
            exposureMode = "continuousAutoExposure"
            whiteBalanceMode = "continuousAutoWhiteBalance"
            snapshot.exposureMode = exposureMode
            snapshot.whiteBalanceMode = whiteBalanceMode
        }
    }

    var subjectAreaMonitoring = true
    var didRestoreAcceptedStillModes = false

    func restoreAcceptedStillModes() {
        recordQueue()
        didRestoreAcceptedStillModes = true
        subjectAreaMonitoring = true
        focusPoint = CGPoint(x: 0.5, y: 0.5)
        exposurePoint = CGPoint(x: 0.5, y: 0.5)
        focusMode = "continuousAutoFocus"
        exposureMode = "continuousAutoExposure"
        whiteBalanceMode = "continuousAutoWhiteBalance"
        snapshot.focusMode = focusMode
        snapshot.exposureMode = exposureMode
        snapshot.whiteBalanceMode = whiteBalanceMode
        lastLockedLensPosition = nil
    }

    func setExposureBias(_ value: Float) {
        recordQueue()
        appliedBias = value
        snapshot.exposureBias = value
    }

    func lockAEWB(bias: Float) -> ProductCameraExposureLockSnapshot {
        recordQueue()
        let raw = lockedGains ?? AVCaptureDevice.WhiteBalanceGains(redGain: 2.5, greenGain: 1.0, blueGain: 8.0)
        let gains = ProductCameraFocusMath.clampWhiteBalanceGains(raw, maxGain: capabilities.maxWhiteBalanceGain)
        lockedGains = gains
        exposureMode = "locked"
        whiteBalanceMode = "locked"
        snapshot.exposureMode = "locked"
        snapshot.whiteBalanceMode = "locked"
        snapshot.whiteBalanceRed = gains.redGain
        snapshot.whiteBalanceGreen = gains.greenGain
        snapshot.whiteBalanceBlue = gains.blueGain
        snapshot.exposureBias = bias
        return ProductCameraExposureLockSnapshot(
            iso: snapshot.iso,
            exposureDurationSeconds: snapshot.exposureDurationSeconds,
            whiteBalanceGains: gains,
            exposureBias: bias
        )
    }

    func unlockAEWB() {
        recordQueue()
        exposureMode = "continuousAutoExposure"
        whiteBalanceMode = "continuousAutoWhiteBalance"
    }

    func setManualFocus(position: Float, token: UInt64, completion: @escaping (UInt64, Float) -> Void) {
        recordQueue()
        lastLockedLensPosition = position
        focusMode = "locked"
        snapshot.focusMode = "locked"
        pendingManualCompletions.append((token, completion))
    }

    func fireManual(actual: Float) {
        let pending = pendingManualCompletions
        pendingManualCompletions.removeAll()
        pending.forEach { $0.1($0.0, actual) }
    }

    func fireOldestManual(actual: Float) {
        guard !pendingManualCompletions.isEmpty else { return }
        let first = pendingManualCompletions.removeFirst()
        first.1(first.0, actual)
    }

    func invalidate() {
        isInvalidated = true
        pendingManualCompletions.removeAll()
    }
}

final class ProductCameraTimeSource {
    var now: TimeInterval = 0
}

/// Deterministic Gate 2 engine for unit tests. Uses the same session-queue contract as the service.
final class ProductCameraFocusEngine {
    let sessionQueue: DispatchQueue
    let session = ProductCameraFocusSession()
    let device = ProductCameraDeviceSpy()
    let settle: ProductCameraSettleCoordinator
    let time = ProductCameraTimeSource()
    var lifecycle = ProductCameraLifecycle()
    private(set) var captureCount = 0
    private(set) var lastCaptureSettle: ProductCameraSettleResult?
    private(set) var lastRejectedReason: String?
    private(set) var lastManualElapsedMs: Int?
    private(set) var activePhotoDelegates = 0
    private(set) var didCaptureAfterBackground = false
    private(set) var lastLockInvariantFailed = false
    private(set) var lastSettleOutcome: ProductCameraSettleOutcome?
    private(set) var lastSettleReused = false
    private(set) var lastConsumedTapGeneration: UInt64 = 0
    private(set) var didRestoreContinuousAfterCapture = false
    private(set) var lastLockEndResult: String?
    private var lastManualStartedAt: TimeInterval = 0

    init() {
        let queue = DispatchQueue(label: "com.productstudiopro.camera-foundation.session")
        sessionQueue = queue
        let time = self.time
        settle = ProductCameraSettleCoordinator(queue: nil, now: { time.now })
        device.sessionQueue = queue
        session.configure(capabilities: device.capabilities)
        session.setSubjectAreaObserverInstalled(true)
        _ = lifecycle.apply(.authorizationGranted)
        _ = lifecycle.apply(.configureSucceeded)
        _ = lifecycle.apply(.startRequested)
        _ = lifecycle.apply(.startSucceeded)
    }

    func tap(devicePoint: CGPoint, previewPoint: CGPoint? = nil) -> ProductCameraTapPlan {
        sessionQueue.sync {
            let plan = session.requestTap(point: devicePoint, previewPoint: previewPoint)
            dispatchPrecondition(condition: .onQueue(sessionQueue))
            session.recordMutationQueue("sessionQueue")
            if plan.accepted {
                device.applyTap(plan)
                startSettleIfNeeded(purpose: session.settlePurpose ?? .tap)
            }
            return plan
        }
    }

    func selectAdaptiveMode() -> Bool {
        sessionQueue.sync {
            session.requestAdaptive()
        }
    }

    func shutter() -> ProductCameraShutterDecision {
        sessionQueue.sync {
            shutterOnQueue()
        }
    }

    func ingestSettle(_ snapshot: ProductCameraSettleSnapshot) {
        sessionQueue.sync {
            device.snapshot = snapshot
            settle.ingestForTesting(snapshot)
        }
    }

    func advanceAndIngest(_ delta: TimeInterval, snapshot: ProductCameraSettleSnapshot) {
        sessionQueue.sync {
            time.now += delta
            device.snapshot = snapshot
            settle.ingestForTesting(snapshot)
        }
    }

    func requestManual(position: Float, label: String) -> ProductCameraManualDecision {
        sessionQueue.sync {
            let decision = session.requestManual(position: position, label: label)
            session.recordMutationQueue("sessionQueue")
            if case .apply(let clamped, _) = decision {
                lastManualStartedAt = time.now
                device.setManualFocus(position: clamped, token: session.manualTokenForTesting) { [weak self] token, actual in
                    self?.sessionQueue.async {
                        self?.finishManual(token: token, actual: actual, result: .completed)
                    }
                }
            }
            return decision
        }
    }

    func fireManual(actual: Float) {
        sessionQueue.sync {
            device.fireManual(actual: actual)
        }
        sessionQueue.sync {}
    }

    func fireOldestManual(actual: Float) {
        sessionQueue.sync {
            device.fireOldestManual(actual: actual)
        }
        sessionQueue.sync {}
    }

    func expireManual() {
        sessionQueue.sync {
            time.now += ProductCameraSettleCoordinator.timeout
            finishManual(token: session.manualTokenForTesting, actual: device.snapshot.lensPosition, result: .timeout)
        }
    }

    func selectTapMode() -> Bool {
        sessionQueue.sync {
            session.requestTapMode()
        }
    }

    func restoreAuto() -> Bool {
        sessionQueue.sync {
            let ok = session.requestAuto()
            if ok {
                session.recordMutationQueue("sessionQueue")
                device.resumeContinuous(resetPointToCenter: false, lockAEWB: session.isAEWBLocked, keepManualFocus: false)
            }
            return ok
        }
    }

    func requestLock() -> ProductCameraLockDecision {
        sessionQueue.sync {
            ProductCameraFoundationTelemetry.logExposure("LOCK_BEGIN")
            let decision = session.requestLock(snapshot: device.snapshot)
            switch decision {
            case .lockNow:
                applyLockOnQueue(settleOutcome: nil)
            case .beginSettle:
                startSettleIfNeeded(purpose: .lock)
            case .rejected:
                break
            }
            return decision
        }
    }

    func requestUnlock() {
        sessionQueue.sync {
            if session.requestUnlock() {
                session.recordMutationQueue("sessionQueue")
                device.unlockAEWB()
                ProductCameraFoundationTelemetry.logExposure("UNLOCK", "continuousAE=true continuousAWB=true")
            }
        }
    }

    func setBias(_ requested: Float) -> Float {
        sessionQueue.sync {
            ProductCameraFoundationTelemetry.logExposure("BIAS_REQUEST", "requested=\(requested)")
            let actual = session.applyExposureBias(requested)
            if !session.isClosed {
                session.recordMutationQueue("sessionQueue")
                device.setExposureBias(actual)
                ProductCameraFoundationTelemetry.logExposure("BIAS_APPLIED", "actual=\(actual)")
            }
            return actual
        }
    }

    func subjectAreaChanged() {
        sessionQueue.sync {
            if session.handleSubjectAreaChange() {
                settle.cancel(reason: "subject_area")
                device.resumeContinuous(resetPointToCenter: true, lockAEWB: session.isAEWBLocked, keepManualFocus: session.labFocusMode == .manual)
            }
        }
    }

    func background() {
        sessionQueue.sync {
            session.handleBackground()
            settle.cancel(reason: "background")
            if lifecycle.state == .running {
                _ = lifecycle.apply(.interruptionBegan("background"))
            }
        }
    }

    func foreground() {
        sessionQueue.sync {
            session.handleForeground()
            if lifecycle.state == .interrupted {
                _ = lifecycle.apply(.interruptionEnded)
            }
            if lifecycle.state == .stopped, !lifecycle.closeRequested {
                _ = lifecycle.apply(.startRequested)
                _ = lifecycle.apply(.startSucceeded)
            }
            if session.labFocusMode != .manual && !session.isTapArmed {
                device.resumeContinuous(resetPointToCenter: false, lockAEWB: session.isAEWBLocked, keepManualFocus: false)
            }
        }
    }

    func close() {
        sessionQueue.sync {
            session.handleClose()
            settle.cancel(reason: "close")
            device.invalidate()
            session.setSubjectAreaObserverInstalled(false)
            activePhotoDelegates = 0
            if lifecycle.captureInFlight {
                _ = lifecycle.apply(.closeRequested)
            } else {
                _ = lifecycle.apply(.closeRequested)
                if lifecycle.state == .stopping {
                    _ = lifecycle.apply(.stopSucceeded)
                }
            }
        }
    }

    func beginFakeCapture() {
        sessionQueue.sync {
            _ = lifecycle.apply(.captureRequested)
            activePhotoDelegates += 1
        }
    }

    func finishFakeCapture() {
        sessionQueue.sync {
            activePhotoDelegates = max(0, activePhotoDelegates - 1)
            _ = lifecycle.apply(.captureFinished)
        }
    }

    var mutationsStayOnSessionQueue: Bool {
        session.allMutationsOnSessionQueue && device.mutationQueueCategories.allSatisfy { $0 == "sessionQueue" }
    }

    private func startSettleIfNeeded(purpose: ProductCameraSettlePurpose) {
        let policy: ProductCameraSettlePolicy = purpose == .lock ? .lock : .still
        let token = settle.begin(trigger: purpose.rawValue, policy: policy, sample: { [device] in device.snapshot }) { [weak self] outcome in
            self?.handleSettleOnQueue(outcome)
        }
        session.attachSettleToken(token)
    }

    private func handleSettleOnQueue(_ outcome: ProductCameraSettleOutcome) {
        lastSettleOutcome = outcome
        guard let purpose = session.completeSettle(
            token: outcome.token,
            result: outcome.result,
            snapshot: outcome.snapshot,
            elapsedMs: outcome.elapsedMs,
            stableMs: outcome.stableMs
        ) else {
            return
        }
        switch purpose {
        case .shutter:
            if outcome.result != .cancelled, session.isAppActive, !session.isClosed {
                captureOnQueue(result: outcome.result)
            } else if !session.isAppActive {
                didCaptureAfterBackground = captureCount > 0 && false
            }
        case .tap, .adaptiveTarget:
            break
        case .lock:
            if outcome.result != .cancelled, !session.isClosed {
                applyLockOnQueue(settleOutcome: outcome)
            }
        }
    }

    private func shutterOnQueue() -> ProductCameraShutterDecision {
        let decision = session.requestShutter(snapshot: device.snapshot)
        lastSettleReused = session.lastSettleReused
        switch decision {
        case .rejected(let reason):
            lastRejectedReason = reason
        case .captureNow(let result, _):
            captureOnQueue(result: result)
        case .beginSettle:
            startSettleIfNeeded(purpose: .shutter)
        case .beginAdaptive:
            lastRejectedReason = "adaptive_not_in_focus_engine"
        }
        return decision
    }

    private func captureOnQueue(result: ProductCameraSettleResult) {
        if !session.isAppActive || session.isClosed {
            didCaptureAfterBackground = false
            return
        }
        if session.isAEWBLocked, device.exposureMode != "locked" || device.whiteBalanceMode != "locked" {
            lastLockInvariantFailed = true
            session.markLockInvariantFailed()
            ProductCameraFoundationTelemetry.logExposure(
                "LOCK_INVARIANT_FAILED",
                "aeLockRequested=true actualExposureMode=\(device.exposureMode) actualWhiteBalanceMode=\(device.whiteBalanceMode)"
            )
            return
        }
        let outcome = lifecycle.apply(.captureRequested)
        guard outcome.accepted else { return }
        lastCaptureSettle = result
        captureCount += 1
        activePhotoDelegates += 1
        activePhotoDelegates -= 1
        _ = lifecycle.apply(.captureFinished)
        session.markTapHeldForCapture()
        if session.finishTapAfterCapture() {
            lastConsumedTapGeneration = session.lastConsumedTapGeneration
        }
        if session.captureMode == .tap {
            device.resumeContinuous(resetPointToCenter: false, lockAEWB: session.isAEWBLocked, keepManualFocus: false)
            didRestoreContinuousAfterCapture = true
        }
    }

    private func applyLockOnQueue(settleOutcome: ProductCameraSettleOutcome?) {
        session.recordMutationQueue("sessionQueue")
        let snapshot = device.lockAEWB(bias: session.exposureBias)
        if session.finishLock(snapshot) {
            let wbTimeout = settleOutcome?.result == .timeout
                && (settleOutcome?.focusExposureReady ?? false)
                && !(settleOutcome?.wbReady ?? true)
            lastLockEndResult = wbTimeout ? "wbTimeoutLockedCurrentGains" : "locked"
            ProductCameraFoundationTelemetry.logExposure(
                "LOCK_END",
                wbTimeout
                    ? "result=wbTimeoutLockedCurrentGains iso=\(snapshot.iso) exposureMs=\(String(format: "%.3f", snapshot.exposureDurationSeconds * 1000))"
                    : "iso=\(snapshot.iso) exposureMs=\(String(format: "%.3f", snapshot.exposureDurationSeconds * 1000)) gains=(\(snapshot.whiteBalanceGains.redGain),\(snapshot.whiteBalanceGains.greenGain),\(snapshot.whiteBalanceGains.blueGain)) bias=\(snapshot.exposureBias)"
            )
        }
    }

    private func finishManual(token: UInt64, actual: Float, result: ProductCameraManualFocusResult) {
        guard session.completeManual(token: token, actual: actual, result: result) else { return }
        lastManualElapsedMs = Int(((time.now - lastManualStartedAt) * 1000).rounded())
        device.snapshot.lensPosition = actual
    }
}

extension ProductCameraFocusSession {
    var manualTokenForTesting: UInt64 { manualToken }

    func labFocusModeForTesting(_ mode: ProductCameraLabFocusMode) {
        labFocusMode = mode
    }

    func captureModeForTesting(_ mode: ProductCameraCaptureMode) {
        captureMode = mode
    }

    func armTapForTesting(lens: Float, point: CGPoint) {
        isTapArmed = true
        tapReadyLensPosition = lens
        lastTapPoint = point
        tapGeneration = max(1, generation)
    }

    func setAdaptiveTargetForTesting(point: CGPoint) {
        labFocusMode = .adaptive
        captureMode = .adaptive
        lastTapPoint = point
        let generation = bumpGeneration()
        adaptiveTarget = ProductCameraAdaptiveSubjectTarget(
            previewPoint: point,
            devicePoint: point,
            generation: generation
        )
    }
}
