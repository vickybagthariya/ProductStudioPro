#if DEBUG
import Foundation
import UIKit

protocol ProductCameraAdaptiveBracketActing: AnyObject {
    func currentSnapshot() -> ProductCameraSettleSnapshot
    func restoreContinuousAutofocus(point: CGPoint)
    func lockFocus(position: Float, token: UInt64, completion: @escaping (UInt64, Float) -> Void) -> Bool
    func lockExposureWhiteBalance() -> ProductCameraExposureLockSnapshot?
    func restoreNormalDeviceModes(
        sequenceID: UUID,
        reason: ProductCameraAdaptiveRestoreReason
    ) -> ProductCameraAdaptiveRestoreOutcome
    func consumeAdaptiveTapArm()
    func peekAdaptiveSubjectTarget() -> ProductCameraAdaptiveSubjectTarget?
    func consumeAdaptiveSubjectTarget(reason: String, sequenceID: UUID)
    func startSettle(
        trigger: String,
        policy: ProductCameraSettlePolicy,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) -> UInt64
    func cancelSettle(reason: String)
    func requestPhoto(completion: @escaping (Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void)
    var canCapture: Bool { get }
    var isAppActive: Bool { get }
    var isClosed: Bool { get }
    var isInterrupted: Bool { get }
    var canRestoreDeviceModes: Bool { get }
}

protocol ProductCameraAdaptiveBracketObserving: AnyObject {
    func adaptiveBracketDidUpdate(_ progress: ProductCameraAdaptiveBracketProgress)
    func adaptiveBracketDidFinish(_ result: ProductCameraAdaptiveBracketUIResult, thumbnail: UIImage?)
    func adaptiveBracketDidFinishDiagnostics(sequenceID: UUID)
    func adaptiveBracketDidBecomeExportable(sequenceID: UUID)
}

extension ProductCameraAdaptiveBracketObserving {
    func adaptiveBracketDidFinishDiagnostics(sequenceID: UUID) {
        _ = sequenceID
    }

    func adaptiveBracketDidBecomeExportable(sequenceID: UUID) {
        _ = sequenceID
    }
}

/// DEBUG Gate 3A sequence owner. One photo delegate at a time. Completes or cancels exactly once.
final class ProductCameraAdaptiveBracketCoordinator: @unchecked Sendable {
    weak var actor: ProductCameraAdaptiveBracketActing?
    weak var observer: ProductCameraAdaptiveBracketObserving?

    private(set) var sequenceID = UUID()
    private(set) var generation: UInt64 = 0
    private(set) var stage: ProductCameraAdaptiveBracketStage = .idle
    private(set) var isActive = false
    private(set) var didComplete = false
    private(set) var completionCount = 0
    private(set) var photoInFlight = false
    private(set) var frames: [ProductCameraBracketFrameRecord] = []
    private(set) var plan = ProductCameraBracketPlan(policyVersion: 1, baseline: 0, positions: [], skipped: [])
    private(set) var progress = ProductCameraAdaptiveBracketProgress.idle
    private(set) var lastResult: ProductCameraAdaptiveBracketUIResult?
    private(set) var peakResidentMB: Double = 0
    private(set) var beginResidentMB: Double = 0
    private(set) var preCleanupResidentMB: Double = 0
    private(set) var postCleanupResidentMB: Double = 0
    private(set) var endingResidentMB: Double = 0
    private(set) var fallbackReason: String?
    private(set) var cancelReason: String?
    private(set) var restoreContinuousCount = 0
    private(set) var restoreState: ProductCameraAdaptiveRestoreState = .idle
    private(set) var lastRestoreReason: ProductCameraAdaptiveRestoreReason?
    private(set) var lastPhotoSettingsGeneration = 0
    var testingForceExpansion = false
    var testingObservedResident: (() -> Double)?

    var planningPolicy = ProductCameraBracketPlanningPolicy.current
    var analysisPolicy = ProductCameraBracketAnalysisPolicy.v1
    var deviceIdentifier = "unknown"
    var deviceType = "builtInWideAngleCamera"
    var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }

    private var startedAt: TimeInterval = 0
    private var baselineSource: ProductCameraBracketBaselineSource = .auto
    private var focusPoint = CGPoint(x: 0.5, y: 0.5)
    private var tapPoint: CGPoint?
    private var lockedExposure: ProductCameraBracketExposureSample?
    private var currentIndex = 0
    private var currentRole: ProductCameraBracketRole = .baseline
    private var currentRequested: Float = 0
    private var lastSettle = ProductCameraSettleOutcome(
        result: .settled,
        snapshot: .unknown,
        elapsedMs: 0,
        stableMs: 0,
        token: 0,
        wbReady: true,
        focusExposureReady: true
    )
    private var lastFocusLockElapsedMs = 0
    /// 256px registration proxy only. 1024px analysis rasters stay inside `analyzeEncodedJPEG`'s autorelease pool.
    private var baselineRegistrationProxy: CGImage?
    private var stopScheduling = false
    private var retainWrittenOnCancel = false
    private var focusCallbackGeneration: UInt64 = 0
    private var settleCallbackGeneration: UInt64 = 0
    private var photoCallbackGeneration: UInt64 = 0
    private var pendingBestID: UUID?
    private var pendingBestReason = ""
    private var pendingContactSheet: Data?
    private var perf = ProductCameraBracketPerfAccumulator()
    private var userVisibleDurationMs = 0
    private(set) var pendingDiagnostics = 0
    private var diagnosticsGeneration: UInt64 = 0
    private(set) var analysisInFlightCount = 0
    private(set) var peakConcurrentAnalysis = 0
    private(set) var lastPerfSummary: ProductCameraBracketPerfSummary?
    var runsAnalysisInline = false
    var runsDiagnosticsInline = false
    var runsFusion = true
    var hopToSessionQueue: (@escaping () -> Void) -> Void = { $0() }
    var testingHoldAnalysis: (() -> Void)?
    var testingHoldDiagnostics: (() -> Void)?
    var timeoutPolicy = ProductCameraFusionTimeoutPolicy.current
    let analysisQueue = DispatchQueue(label: "com.productstudiopro.camera-foundation.analysis")
    let diagnosticsQueue = DispatchQueue(label: "com.productstudiopro.camera-foundation.diagnostics")
    private var prefetchIndex: Int?
    private var prefetchSettled = false

    private var packagingWatchdogGeneration: UInt64 = 0
    private var completedPackagingSequences: Set<UUID> = []
    private var didNotifyAdaptiveExportable = false

    var testingHasRegistrationProxy: Bool { baselineRegistrationProxy != nil }
    var testingHasContactSheetRaster: Bool { pendingContactSheet != nil }
    var testingTapPoint: CGPoint? { tapPoint }
    var testingFocusPoint: CGPoint { focusPoint }

    var plannedCount: Int { max(plan.positions.count, 1) }

    @discardableResult
    func begin(
        tapArmed: Bool,
        tapLensPosition: Float?,
        focusPoint: CGPoint,
        deviceIdentifier: String,
        deviceType: String
    ) -> Bool {
        if isActive { return false }
        resetForBegin()
        self.deviceIdentifier = deviceIdentifier
        self.deviceType = deviceType
        self.focusPoint = ProductCameraFocusMath.clampDevicePoint(focusPoint).point
        if let target = actor?.peekAdaptiveSubjectTarget() {
            self.focusPoint = ProductCameraFocusMath.clampDevicePoint(target.devicePoint).point
            self.tapPoint = self.focusPoint
        } else {
            self.tapPoint = tapArmed ? self.focusPoint : nil
        }
        isActive = true
        actor?.consumeAdaptiveTapArm()
        startedAt = now()
        beginResidentMB = recordResident("BEGIN")
        peakResidentMB = beginResidentMB
        perf.beginSequence(at: startedAt)
        if tapArmed, let tap = tapLensPosition, ProductCameraBracketMath.isValidLensPosition(tap) {
            baselineSource = .tap
            ProductCameraFoundationTelemetry.logBracket("BASELINE_BEGIN", "source=tap")
            lockBaseline(tap)
        } else {
            baselineSource = .auto
            ProductCameraFoundationTelemetry.logBracket("BASELINE_BEGIN", "source=auto")
            acquireAutoBaseline()
        }
        return true
    }

    func cancel(reason: String, retainWritten: Bool? = nil) {
        diagnosticsGeneration += 1
        pendingDiagnostics = 0
        packagingWatchdogGeneration += 1
        ProductCameraFusionEngine.cancelActive(reason: reason)
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: sequenceID, reason: reason)
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(false, sequenceID: sequenceID)
        if didComplete {
            let dropFiles = retainWritten == false
                || reason == ProductCameraAdaptiveBracketCancelReason.close.rawValue
                || reason == ProductCameraAdaptiveBracketCancelReason.serviceDeinit.rawValue
            if dropFiles {
                ProductCameraAdaptiveBracketStore.deleteSequence(sequenceID)
            }
            return
        }
        guard isActive else { return }
        stopScheduling = true
        cancelReason = reason
        retainWrittenOnCancel = retainWritten ?? (reason != ProductCameraAdaptiveBracketCancelReason.close.rawValue
            && reason != ProductCameraAdaptiveBracketCancelReason.serviceDeinit.rawValue)
        actor?.cancelSettle(reason: reason)
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        if !photoInFlight {
            finish(cancelled: true)
        }
    }

    func handleMemoryWarning() {
        cancel(reason: ProductCameraAdaptiveBracketCancelReason.memoryWarning.rawValue, retainWritten: true)
    }

    private func resetForBegin() {
        sequenceID = UUID()
        generation += 1
        stage = .idle
        didComplete = false
        completionCount = 0
        photoInFlight = false
        frames = []
        plan = ProductCameraBracketPlan(policyVersion: planningPolicy.version, baseline: 0, positions: [], skipped: [])
        fallbackReason = nil
        cancelReason = nil
        stopScheduling = false
        retainWrittenOnCancel = false
        currentIndex = 0
        lockedExposure = nil
        baselineRegistrationProxy = nil
        restoreContinuousCount = 0
        restoreState = .idle
        lastRestoreReason = nil
        lastPhotoSettingsGeneration = 0
        pendingBestID = nil
        pendingBestReason = ""
        pendingContactSheet = nil
        pendingDiagnostics = 0
        diagnosticsGeneration += 1
        analysisInFlightCount = 0
        peakConcurrentAnalysis = 0
        lastPerfSummary = nil
        prefetchIndex = nil
        prefetchSettled = false
        packagingWatchdogGeneration += 1
        didNotifyAdaptiveExportable = false
        userVisibleDurationMs = 0
        preCleanupResidentMB = 0
        postCleanupResidentMB = 0
        endingResidentMB = 0
        peakResidentMB = 0
        beginResidentMB = 0
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        photoCallbackGeneration += 1
        try? ProductCameraAdaptiveBracketStore.prepareSequence(sequenceID)
    }

    private func acquireAutoBaseline() {
        guard !stopScheduling else { return finish(cancelled: true) }
        setStage(.findingFocus)
        guard !didComplete, !stopScheduling else { return }
        perf.begin("baselineAFSettle", bucket: .focus, at: now())
        actor?.restoreContinuousAutofocus(point: focusPoint)
        waitSettle(trigger: "adaptiveBaseline", policy: .still) { [weak self] outcome in
            guard let self, self.isCurrentSettle() else { return }
            self.perf.end("baselineAFSettle", at: self.now())
            let position = outcome.snapshot.lensPosition
            ProductCameraFoundationTelemetry.logBracket(
                "BASELINE_AF_SETTLED",
                "position=\(ProductCameraFocusMath.formatLens(position)) settle=\(outcome.result.rawValue) focusPoint=\(ProductCameraFocusMath.formatPoint(self.focusPoint))"
            )
            self.lockBaseline(position)
        }
    }

    private func lockBaseline(_ position: Float) {
        guard !stopScheduling else { return finish(cancelled: true) }
        guard ProductCameraBracketMath.isValidLensPosition(position) else {
            fallbackReason = ProductCameraAdaptiveBracketCancelReason.invalidBaseline.rawValue
            finish(cancelled: true)
            return
        }
        setStage(.lockingBaseline)
        guard !didComplete, !stopScheduling else { return }
        perf.begin("baselineFocusLock", bucket: .focus, at: now())
        let started = now()
        let token = generation
        focusCallbackGeneration += 1
        let callbackGen = focusCallbackGeneration
        let applied = actor?.lockFocus(position: position, token: token) { [weak self] callbackToken, actual in
            guard let self, callbackToken == token, callbackGen == self.focusCallbackGeneration else { return }
            self.perf.end("baselineFocusLock", at: self.now())
            self.lastFocusLockElapsedMs = Int(((self.now() - started) * 1000).rounded())
            self.settleAfterBaselineLock(actual)
        } ?? false
        if !applied {
            fallbackReason = ProductCameraAdaptiveBracketCancelReason.invalidBaseline.rawValue
            finish(cancelled: true)
        }
    }

    private func settleAfterBaselineLock(_ actual: Float) {
        guard !stopScheduling else { return finish(cancelled: true) }
        setStage(.settlingBaseline)
        perf.begin("baselinePostLockSettle", bucket: .focus, at: now())
        waitSettle(trigger: "adaptiveBaselineLock", policy: .still) { [weak self] outcome in
            guard let self, self.isCurrentSettle() else { return }
            self.perf.end("baselinePostLockSettle", at: self.now())
            let position = ProductCameraBracketMath.isValidLensPosition(outcome.snapshot.lensPosition)
                ? outcome.snapshot.lensPosition
                : actual
            ProductCameraFoundationTelemetry.logBracket(
                "BASELINE_READY",
                "position=\(ProductCameraFocusMath.formatLens(position)) settle=\(outcome.result.rawValue) focusPoint=\(ProductCameraFocusMath.formatPoint(self.focusPoint))"
            )
            self.plan = ProductCameraBracketPlanner.initialPlan(baseline: position, policy: self.planningPolicy)
            self.lockExposureThenCapture()
        }
    }

    private func lockExposureThenCapture() {
        guard !stopScheduling else { return finish(cancelled: true) }
        setStage(.lockingExposure)
        guard !didComplete, !stopScheduling else { return }
        let alreadyStable = lastSettle.result == .settled
            && lastSettle.focusExposureReady
            && lastSettle.wbReady
        if alreadyStable {
            ProductCameraFoundationTelemetry.logBracketPerf(
                "STAGE",
                "name=aeawbLockSettle durationMs=0 bucket=focus critical=true skipped=alreadyStable"
            )
            applyExposureLockAndCapture()
            return
        }
        perf.begin("aeawbLockSettle", bucket: .focus, at: now())
        waitSettle(trigger: "adaptiveExposureLock", policy: .lock) { [weak self] _ in
            guard let self, self.isCurrentSettle() else { return }
            self.perf.end("aeawbLockSettle", at: self.now())
            self.applyExposureLockAndCapture()
        }
    }

    private func applyExposureLockAndCapture() {
        perf.begin("aeawbLock", bucket: .focus, at: now())
        if let snapshot = actor?.lockExposureWhiteBalance() {
            lockedExposure = ProductCameraBracketExposureSample(
                iso: snapshot.iso,
                exposureDurationSeconds: snapshot.exposureDurationSeconds,
                exposureBias: snapshot.exposureBias,
                whiteBalanceRed: snapshot.whiteBalanceGains.redGain,
                whiteBalanceGreen: snapshot.whiteBalanceGains.greenGain,
                whiteBalanceBlue: snapshot.whiteBalanceGains.blueGain,
                exposureMode: "locked",
                whiteBalanceMode: "locked"
            )
        } else {
            fallbackReason = ProductCameraAdaptiveBracketCancelReason.exposureLockUnavailable.rawValue
            plan.positions = plan.positions.filter { $0.role == .baseline }
            ProductCameraFoundationTelemetry.logBracket(
                "PLAN",
                "baseline=\(ProductCameraFocusMath.formatLens(plan.baseline)) positions=\(ProductCameraBracketMath.formatPositions(plan.positions.map(\.requestedPosition))) policyVersion=\(planningPolicy.version) fallback=exposureLockUnavailable"
            )
        }
        perf.end("aeawbLock", at: now())
        currentIndex = 0
        captureCurrentOrFinish()
    }

    private func captureCurrentOrFinish() {
        guard !didComplete else { return }
        guard !stopScheduling else { return finish(cancelled: true) }
        guard currentIndex < plan.positions.count else {
            finalizeAnalysis()
            return
        }
        let item = plan.positions[currentIndex]
        currentRole = item.role
        currentRequested = item.requestedPosition
        perf.noteFrame(index: currentIndex, role: item.role.rawValue)
        if currentIndex == 0 {
            captureCurrent()
            return
        }
        if prefetchIndex == currentIndex {
            if prefetchSettled {
                prefetchIndex = nil
                prefetchSettled = false
                captureCurrent()
            }
            return
        }
        moveFocusThenCapture(item)
    }

    private func moveFocusThenCapture(_ item: ProductCameraBracketPlannedPosition) {
        guard !stopScheduling else { return finish(cancelled: true) }
        setStage(.movingFocus)
        guard !didComplete, !stopScheduling else { return }
        lockAndSettle(position: item.requestedPosition, frameIndex: currentIndex) { [weak self] in
            guard let self, self.isCurrentSettle() else { return }
            self.captureCurrent()
        }
    }

    private func startPrefetchIfSafe() {
        guard !runsAnalysisInline, !stopScheduling, !didComplete else { return }
        let next = currentIndex + 1
        guard next < plan.positions.count else { return }
        guard prefetchIndex != next else { return }
        prefetchIndex = next
        prefetchSettled = false
        let item = plan.positions[next]
        setStage(.movingFocus)
        lockAndSettle(position: item.requestedPosition, frameIndex: next) { [weak self] in
            guard let self else { return }
            guard self.prefetchIndex == next, !self.didComplete, !self.stopScheduling else { return }
            self.prefetchSettled = true
            if self.analysisInFlightCount == 0, self.currentIndex == next {
                self.prefetchIndex = nil
                self.prefetchSettled = false
                self.captureCurrent()
            }
        }
    }

    private func lockAndSettle(position: Float, frameIndex: Int, completion: @escaping () -> Void) {
        perf.begin("focusMove", bucket: .focus, at: now(), frameIndex: frameIndex)
        let started = now()
        let token = generation
        focusCallbackGeneration += 1
        let callbackGen = focusCallbackGeneration
        let applied = actor?.lockFocus(position: position, token: token) { [weak self] callbackToken, _ in
            guard let self, callbackToken == token, callbackGen == self.focusCallbackGeneration else { return }
            self.lastFocusLockElapsedMs = Int(((self.now() - started) * 1000).rounded())
            self.perf.end("focusMove", at: self.now())
            self.setStage(.settlingProbe)
            self.perf.begin("postMoveSettle", bucket: .focus, at: self.now(), frameIndex: frameIndex)
            self.waitSettle(trigger: "adaptiveProbe", policy: .still) { [weak self] outcome in
                guard let self, self.isCurrentSettle() || self.prefetchIndex == frameIndex else { return }
                let settleMs = self.perf.end("postMoveSettle", at: self.now())
                self.perf.noteFrameSettle(index: frameIndex, durationMs: settleMs)
                _ = outcome
                completion()
            }
        } ?? false
        if !applied {
            if prefetchIndex == frameIndex {
                prefetchIndex = nil
                prefetchSettled = false
            } else {
                fallbackReason = "focusLockFailed"
                currentIndex += 1
                captureCurrentOrFinish()
            }
        }
    }

    func resumeDeferredRestoreIfNeeded() {
        guard restoreState == .pending else { return }
        applyRestore(reason: .resume)
    }

    private func captureCurrent() {
        guard !didComplete, !stopScheduling else { return finish(cancelled: true) }
        guard actor?.canCapture == true, actor?.isAppActive == true, actor?.isInterrupted != true else {
            cancel(reason: actor?.isInterrupted == true
                ? ProductCameraAdaptiveBracketCancelReason.interruption.rawValue
                : ProductCameraAdaptiveBracketCancelReason.background.rawValue)
            return
        }
        setStage(.capturing)
        guard !didComplete, !stopScheduling else { return }
        photoInFlight = true
        photoCallbackGeneration += 1
        lastPhotoSettingsGeneration += 1
        let photoGen = photoCallbackGeneration
        let role = currentRole
        ProductCameraFoundationTelemetry.logBracket(
            "FRAME_BEGIN",
            "index=\(currentIndex) role=\(role.rawValue) position=\(ProductCameraFocusMath.formatLens(currentRequested))"
        )
        perf.begin("capturePhoto", bucket: .capture, at: now(), frameIndex: currentIndex)
        actor?.requestPhoto { [weak self] result in
            guard let self else { return }
            self.photoInFlight = false
            self.perf.end("capturePhoto", at: self.now())
            guard photoGen == self.photoCallbackGeneration else { return }
            guard !self.didComplete else { return }
            switch result {
            case .success(let photo):
                self.perf.recordCompleted(
                    "photoProcessing",
                    bucket: .capture,
                    durationMs: photo.processingElapsedMs,
                    at: self.now(),
                    frameIndex: self.currentIndex,
                    nested: true
                )
                self.perf.recordCompleted(
                    "didFinishCapture",
                    bucket: .capture,
                    durationMs: max(0, photo.captureElapsedMs - photo.processingElapsedMs),
                    at: self.now(),
                    frameIndex: self.currentIndex,
                    nested: true
                )
                self.handleEncodedFrame(photo)
            case .failure:
                self.fallbackReason = ProductCameraAdaptiveBracketCancelReason.captureFailed.rawValue
                if self.frames.contains(where: { $0.role == .baseline }) {
                    self.finalizeAnalysis()
                } else {
                    self.finish(cancelled: true)
                }
            }
        }
    }

    private func handleEncodedFrame(_ photo: ProductEncodedPhoto) {
        guard !didComplete else { return }
        let snapshot = actor?.currentSnapshot() ?? .unknown
        let exposure = ProductCameraBracketExposureSample(snapshot: snapshot)
        let frameIndex = currentIndex
        let role = currentRole
        let requested = currentRequested
        let settle = lastSettle
        let focusLockMs = lastFocusLockElapsedMs
        perf.begin("jpegWrite", bucket: .diagnostics, at: now(), frameIndex: frameIndex, nested: true)
        do {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(
                sequenceID: sequenceID,
                role: role,
                data: photo.data
            )
        } catch {
            fallbackReason = "writeFailed"
        }
        perf.end("jpegWrite", at: now(), onCriticalPath: false)
        _ = recordResident("FRAME_WRITTEN")
        ProductCameraFoundationTelemetry.logBracket(
            "FRAME_END",
            "index=\(frameIndex) role=\(role.rawValue) bytes=\(photo.data.count) activeDelegates=0"
        )

        setStage(.analyzing)
        guard !didComplete, !stopScheduling else {
            if !didComplete { finish(cancelled: true) }
            return
        }
        startPrefetchIfSafe()
        let jpeg = photo.data
        let tap = tapPoint
        let policy = analysisPolicy
        let baselineProxy = baselineRegistrationProxy
        let sequence = sequenceID
        let gen = generation
        analysisInFlightCount += 1
        peakConcurrentAnalysis = max(peakConcurrentAnalysis, analysisInFlightCount)
        perf.begin("tileAnalysis", bucket: .analysis, at: now(), frameIndex: frameIndex)
        let analyze = { [weak self] in
            guard let self else { return }
            self.testingHoldAnalysis?()
            let decodeStarted = self.now()
            let metrics = ProductCameraBracketAnalyzer.analyzeEncodedJPEG(
                jpeg,
                tapPoint: tap,
                policy: policy
            )
            let decodeMs = max(0, Int(((self.now() - decodeStarted) * 1000).rounded()))
            var motion = ProductCameraBracketMotionEstimate.unavailable
            var newBaselineProxy: CGImage?
            let registrationStarted = self.now()
            if role != .baseline, metrics != nil, let baselineProxy {
                autoreleasepool {
                    if let candidate = ProductCameraFoundationImageIO.analysisProxyCGImage(
                        from: jpeg,
                        maxLongEdge: 256
                    ) {
                        motion = ProductCameraBracketAnalyzer.estimateMotion(
                            baselineProxy: baselineProxy,
                            candidateProxy: candidate,
                            policy: policy
                        )
                    }
                }
            } else if role == .baseline {
                newBaselineProxy = ProductCameraFoundationImageIO.analysisProxyCGImage(
                    from: jpeg,
                    maxLongEdge: 256
                )
            }
            let registrationMs = max(0, Int(((self.now() - registrationStarted) * 1000).rounded()))
            let apply = {
                guard sequence == self.sequenceID, gen == self.generation else { return }
                self.perf.recordCompleted(
                    "proxyDecode",
                    bucket: .analysis,
                    durationMs: decodeMs,
                    at: self.now(),
                    frameIndex: frameIndex,
                    nested: true
                )
                self.perf.recordCompleted(
                    "registration",
                    bucket: .analysis,
                    durationMs: registrationMs,
                    at: self.now(),
                    frameIndex: frameIndex,
                    nested: true
                )
                self.perf.end("tileAnalysis", at: self.now())
                _ = self.recordResident("ANALYSIS")
                if role == .baseline {
                    self.baselineRegistrationProxy = newBaselineProxy
                    _ = self.recordResident("REGISTRATION")
                } else if metrics != nil {
                    _ = self.recordResident("REGISTRATION")
                }
                self.perf.begin("planningDecision", bucket: .analysis, at: self.now(), frameIndex: frameIndex)
                let classification: ProductCameraBracketClassificationResult
                if let metrics {
                    classification = ProductCameraBracketAnalyzer.classify(
                        metrics: metrics,
                        role: role,
                        baseline: self.frames.first(where: { $0.role == .baseline })?.metrics,
                        exposure: exposure,
                        lockedExposure: self.lockedExposure,
                        motion: motion,
                        tapPoint: tap,
                        policy: policy
                    )
                    ProductCameraFoundationTelemetry.logBracket(
                        "ANALYSIS",
                        "role=\(role.rawValue) classification=\(classification.classification.rawValue) reasons=\(classification.reasons.joined(separator: ","))"
                    )
                } else {
                    classification = ProductCameraBracketClassificationResult(
                        classification: .analysisUnavailable,
                        reasons: ["proxyDecodeFailed"],
                        improvedProductTiles: 0,
                        largestContiguousImprovement: 0,
                        complementaryEdgeDetail: false
                    )
                }
                let record = ProductCameraBracketFrameRecord(
                    captureID: photo.id,
                    role: role,
                    requestedLensPosition: requested,
                    actualLensPosition: snapshot.lensPosition,
                    settleResult: settle.result.rawValue,
                    settleElapsedMs: settle.elapsedMs,
                    settleStableMs: settle.stableMs,
                    focusLockElapsedMs: focusLockMs,
                    exposure: exposure,
                    encodedPixelWidth: photo.pixelWidth,
                    encodedPixelHeight: photo.pixelHeight,
                    encodedByteSize: photo.data.count,
                    sha256: ProductCameraFocusHash.sha256Hex(photo.data),
                    fileName: role.fileName,
                    metrics: metrics,
                    motion: motion,
                    classification: classification.classification,
                    classificationReasons: classification.reasons
                )
                self.frames.append(record)
                self.considerExpansion(after: record, classification: classification)
                self.perf.end("planningDecision", at: self.now())
                self.currentIndex += 1
                self.analysisInFlightCount = max(0, self.analysisInFlightCount - 1)
                if self.stopScheduling {
                    self.finish(cancelled: true)
                    return
                }
                self.captureCurrentOrFinish()
            }
            if self.runsAnalysisInline {
                apply()
            } else {
                self.hopToSessionQueue(apply)
            }
        }
        if runsAnalysisInline {
            analyze()
        } else {
            analysisQueue.async(execute: analyze)
        }
    }

    private func considerExpansion(
        after record: ProductCameraBracketFrameRecord,
        classification: ProductCameraBracketClassificationResult
    ) {
        guard let direction = record.role.direction else { return }
        let motionValid = !(record.motion?.exceedsLimit ?? false)
        if testingForceExpansion, record.role.isInitialProbe {
            appendExpansion(direction: direction)
            return
        }
        if record.role.isInitialProbe,
           ProductCameraBracketPlanner.shouldExpand(
            boundaryClassification: classification.classification,
            complementaryEdgeDetail: classification.complementaryEdgeDetail,
            motionValid: motionValid,
            currentCount: plan.positions.count,
            policy: planningPolicy
           ) {
            appendExpansion(direction: direction)
            return
        }
        let discoveryCount = plan.positions.filter {
            $0.role.direction == direction && $0.reason == "boundaryDiscovery"
        }.count
        let achieved = frames.map(\.actualLensPosition)
        guard ProductCameraBracketPlanner.shouldDiscoverBoundary(
            classification: classification.classification,
            motionValid: motionValid,
            plan: plan,
            currentCount: plan.positions.count,
            discoveryCountInDirection: discoveryCount,
            achievedPositions: achieved,
            policy: planningPolicy
        ) else { return }
        if let extra = ProductCameraBracketPlanner.boundaryDiscoveryProbe(
            baseline: plan.baseline,
            direction: direction,
            existingRequested: plan.positions.map(\.requestedPosition),
            existingActual: achieved,
            discoveryIndex: discoveryCount,
            policy: planningPolicy
        ) {
            plan.positions.append(extra)
        }
    }

    private func appendExpansion(direction: ProductCameraBracketDirection) {
        if let extra = ProductCameraBracketPlanner.expansionProbe(
            baseline: plan.baseline,
            direction: direction,
            existing: plan.positions.map(\.requestedPosition),
            policy: planningPolicy
        ) {
            plan.positions.append(extra)
        }
    }

    private func finalizeAnalysis() {
        setStage(.selectingBest)
        perf.begin("bestSingleSelection", bucket: .analysis, at: now())
        let best = ProductCameraBracketAnalyzer.selectBestSingle(frames: frames, policy: analysisPolicy)
        pendingBestID = best.id
        pendingBestReason = best.reason
        perf.end("bestSingleSelection", at: now())
        _ = recordResident("SELECTING_BEST")
        finish(cancelled: stopScheduling)
    }

    private func finish(cancelled: Bool) {
        guard !didComplete else { return }
        didComplete = true
        isActive = false
        photoCallbackGeneration += 1
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        completionCount += 1
        actor?.consumeAdaptiveSubjectTarget(
            reason: cancelled ? "cancelled" : "completed",
            sequenceID: sequenceID
        )
        prefetchIndex = nil
        prefetchSettled = false
        setStage(cancelled ? .cancelled : .completed, publish: false)
        setStage(.restoring, publish: false)
        preCleanupResidentMB = recordResident("PRE_CLEANUP")
        perf.begin("restoration", bucket: .restore, at: now())
        applyRestore(reason: restoreReason(cancelled: cancelled))
        perf.end("restoration", at: now())
        baselineRegistrationProxy = nil
        pendingContactSheet = nil
        let shouldPersist = !cancelled || (retainWrittenOnCancel && !frames.isEmpty)
        if shouldPersist, pendingBestID == nil, !frames.isEmpty {
            let best = ProductCameraBracketAnalyzer.selectBestSingle(frames: frames, policy: analysisPolicy)
            pendingBestID = best.id
            pendingBestReason = best.reason
        }
        postCleanupResidentMB = recordResident("POST_CLEANUP")
        endingResidentMB = postCleanupResidentMB
        userVisibleDurationMs = Int(((now() - startedAt) * 1000).rounded())
        logSequenceReleased(pendingDiagnostics: shouldPersist ? 1 : 0)
        if cancelled, !retainWrittenOnCancel {
            diagnosticsGeneration += 1
            pendingDiagnostics = 0
            ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(false, sequenceID: sequenceID)
            ProductCameraAdaptiveBracketStore.deleteSequence(sequenceID)
            lastPerfSummary = perf.summary(userVisibleMs: userVisibleDurationMs, totalMs: userVisibleDurationMs)
        } else if shouldPersist {
            enqueueDiagnostics(completed: !cancelled || frames.contains(where: { $0.role == .baseline }))
        } else {
            lastPerfSummary = perf.summary(userVisibleMs: userVisibleDurationMs, totalMs: userVisibleDurationMs)
        }
        ProductCameraFoundationTelemetry.logBracket(
            "SEQUENCE_END",
            "cancelled=\(cancelled) frames=\(frames.count) durationMs=\(userVisibleDurationMs)"
        )
        let result = ProductCameraAdaptiveBracketUIResult(
            sequenceID: sequenceID,
            completed: !cancelled || frames.contains(where: { $0.role == .baseline && retainWrittenOnCancel }),
            cancelled: cancelled,
            bestSingleCaptureID: frames.first(where: { $0.classification == .baseline })?.captureID
                ?? frames.first?.captureID,
            fallbackReason: fallbackReason ?? cancelReason,
            statusText: cancelled && !retainWrittenOnCancel ? "Adaptive cancelled" : "Best frame selected"
        )
        lastResult = result
        progress = ProductCameraAdaptiveBracketProgress(
            isActive: false,
            stage: cancelled ? .cancelled : .completed,
            capturedCount: frames.count,
            plannedCount: plannedCount,
            progress: cancelled ? progress.progress : 1,
            statusText: result.statusText
        )
        let thumbnail: UIImage?
        if let best = frames.first(where: { $0.captureID == result.bestSingleCaptureID }) {
            thumbnail = ProductCameraAdaptiveBracketStore.boundedThumbnail(sequenceID: sequenceID, role: best.role)
        } else {
            thumbnail = nil
        }
        observer?.adaptiveBracketDidUpdate(progress)
        observer?.adaptiveBracketDidFinish(result, thumbnail: thumbnail)
        stage = cancelled ? .cancelled : .completed
    }

    private func enqueueDiagnostics(completed: Bool) {
        pendingDiagnostics = 1
        let sequence = sequenceID
        let framesSnapshot = frames
        let tapSnapshot = tapPoint
        let document = makeDocument(
            bestID: pendingBestID,
            bestReason: pendingBestReason,
            completed: completed,
            diagnosticMs: 0,
            totalMs: userVisibleDurationMs
        )
        let userVisible = userVisibleDurationMs
        let started = startedAt
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(true, sequenceID: sequence)
        let work = { [weak self] in
            guard let self else { return }
            guard ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) else { return }
            self.testingHoldDiagnostics?()
            guard ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) else { return }
            ProductCameraFoundationTelemetry.logFusion(
                "COMPARE_PACKAGE_BEGIN",
                "sequence=\(sequence.uuidString)"
            )
            let sheetStarted = self.now()
            var sheetItems: [(String, UIImage)] = []
            var compareOutcome = "success"
            for frame in framesSnapshot {
                if let thumb = ProductCameraAdaptiveBracketStore.boundedThumbnail(sequenceID: sequence, role: frame.role) {
                    sheetItems.append((frame.role.contactSheetLabel, thumb))
                }
            }
            let sheet = ProductCameraBracketAnalyzer.makeContactSheet(proxies: sheetItems)
            sheetItems.removeAll()
            let sheetDuration = max(0, Int(((self.now() - sheetStarted) * 1000).rounded()))
            if !ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) {
                compareOutcome = "cancelled"
            }
            ProductCameraFoundationTelemetry.logFusion(
                "COMPARE_PACKAGE_END",
                "sequence=\(sequence.uuidString) outcome=\(compareOutcome)"
            )
            guard ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) else { return }
            self.persistArtifacts(
                sequence: sequence,
                document: document,
                contactSheet: sheet,
                framesSnapshot: framesSnapshot
            )
            self.startPackagingWatchdog(sequence: sequence)
            if self.runsFusion {
                _ = ProductCameraFusionEngine.run(
                    sequenceID: sequence,
                    frames: framesSnapshot,
                    bestSingleID: document.bestSingleCaptureID,
                    tapPoint: tapSnapshot,
                    timeoutPolicy: self.timeoutPolicy,
                    shouldContinue: { ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) }
                )
            }
            self.completePackaging(
                sequence: sequence,
                document: document,
                sheetDuration: sheetDuration,
                userVisible: userVisible,
                started: started,
                outcome: "success"
            )
        }
        if runsDiagnosticsInline {
            work()
        } else {
            diagnosticsQueue.async(execute: work)
        }
    }

    private func startPackagingWatchdog(sequence: UUID) {
        let seconds = timeoutPolicy.packagingSeconds
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) { [weak self] in
            guard let self else { return }
            guard ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) else { return }
            ProductCameraFusionEngine.completeTimeoutIfNeeded(
                sequenceID: sequence,
                reason: "validationTimeout"
            )
            self.hopToSessionQueue {
                guard ProductCameraAdaptiveBracketStore.shouldContinuePackaging(sequence) else { return }
                self.completePackaging(
                    sequence: sequence,
                    document: nil,
                    sheetDuration: 0,
                    userVisible: self.userVisibleDurationMs,
                    started: self.startedAt,
                    outcome: "timeout"
                )
            }
        }
    }

    private func notifyAdaptiveExportable(sequence: UUID) {
        let notify = {
            guard !self.didNotifyAdaptiveExportable else { return }
            self.didNotifyAdaptiveExportable = true
            self.observer?.adaptiveBracketDidBecomeExportable(sequenceID: sequence)
        }
        if self.runsDiagnosticsInline {
            notify()
        } else {
            self.hopToSessionQueue(notify)
        }
    }

    private func completePackaging(
        sequence: UUID,
        document: ProductCameraBracketAnalysisDocument?,
        sheetDuration: Int,
        userVisible: Int,
        started: TimeInterval,
        outcome: String
    ) {
        let finish = {
            if self.completedPackagingSequences.contains(sequence) { return }
            if self.runsFusion,
               !ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequence),
               ProductCameraFusionEngine.hasActiveJob() || ProductCameraFusionEngine.isFinalizingFallbackPackage() {
                return
            }
            self.completedPackagingSequences.insert(sequence)
            let fusionContractOK: Bool
            if self.runsFusion {
                fusionContractOK = ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequence)
            } else {
                fusionContractOK = true
            }
            if fusionContractOK {
                ProductCameraAdaptiveBracketStore.markCompleted(sequence)
                ProductCameraFoundationTelemetry.logFusion(
                    "PACKAGING_READY",
                    "sequence=\(sequence.uuidString) adaptiveExportable=true"
                )
                self.notifyAdaptiveExportable(sequence: sequence)
            } else {
                ProductCameraFoundationTelemetry.logFusion(
                    "PACKAGING_READY",
                    "sequence=\(sequence.uuidString) adaptiveExportable=false reason=fallbackPackageIncomplete"
                )
            }
            if var document {
                self.perf.recordCompleted(
                    "contactSheet",
                    bucket: .diagnostics,
                    durationMs: sheetDuration,
                    at: self.now()
                )
                self.perf.begin("jsonWrite", bucket: .diagnostics, at: self.now())
                let totalMs = Int(((self.now() - started) * 1000).rounded())
                document.totalDurationMs = totalMs
                document.diagnosticCompletionDurationMs = max(0, totalMs - userVisible)
                document.sequenceID = sequence
                try? ProductCameraAdaptiveBracketStore.writeAnalysis(document)
                self.perf.end("jsonWrite", at: self.now())
            }
            ProductCameraAdaptiveBracketStore.finishPackaging(
                sequence,
                completed: fusionContractOK && (document?.completed ?? true)
            )
            ProductCameraFoundationTelemetry.logFusion(
                "TERMINAL_COMPLETION",
                "sequence=\(sequence.uuidString) outcome=\(fusionContractOK ? outcome : "failure") exactOnce=true"
            )
            if self.sequenceID == sequence {
                self.pendingDiagnostics = 0
                self.pendingContactSheet = nil
                let totalMs = Int(((self.now() - started) * 1000).rounded())
                self.lastPerfSummary = self.perf.summary(
                    userVisibleMs: userVisible,
                    totalMs: totalMs
                )
                self.logSequenceReleased(pendingDiagnostics: 0)
            }
            self.observer?.adaptiveBracketDidFinishDiagnostics(sequenceID: sequence)
        }
        if runsDiagnosticsInline {
            finish()
        } else {
            hopToSessionQueue(finish)
        }
    }

    private func persistArtifacts(
        sequence: UUID,
        document: ProductCameraBracketAnalysisDocument,
        contactSheet: Data?,
        framesSnapshot: [ProductCameraBracketFrameRecord]
    ) {
        if let contactSheet {
            try? ProductCameraAdaptiveBracketStore.writeContactSheet(sequenceID: sequence, data: contactSheet)
        }
        for frame in framesSnapshot {
            if let metrics = frame.metrics, let tileJSON = ProductCameraBracketAnalyzer.tileMapJSON(metrics) {
                try? ProductCameraAdaptiveBracketStore.writeTileMap(
                    sequenceID: sequence,
                    role: frame.role,
                    data: tileJSON
                )
            }
        }
        var document = document
        document.sequenceID = sequence
        try? ProductCameraAdaptiveBracketStore.writeAnalysis(document)
        ProductCameraFoundationTelemetry.logBracket(
            "MEMORY",
            "phase=ANALYSIS_END peakResidentMB=\(String(format: "%.1f", document.peakResidentMB)) beginResidentMB=\(String(format: "%.1f", document.beginResidentMB)) endingResidentMB=\(String(format: "%.1f", document.endingResidentMB))"
        )
    }

    private func logSequenceReleased(pendingDiagnostics: Int) {
        ProductCameraFoundationTelemetry.logBracket(
            "SEQUENCE_RELEASED",
            "registrationProxy=\(baselineRegistrationProxy != nil) analysisRasterCount=0 contactSheetRaster=\(pendingContactSheet != nil) activeDelegates=0 pendingDiagnostics=\(pendingDiagnostics)"
        )
    }

    private func restoreReason(cancelled: Bool) -> ProductCameraAdaptiveRestoreReason {
        if let cancelReason {
            switch ProductCameraAdaptiveBracketCancelReason(rawValue: cancelReason) {
            case .background: return .background
            case .interruption: return .interruption
            case .runtimeError: return .error
            case .exposureLockUnavailable, .invalidBaseline, .captureFailed: return .fallback
            default: return .cancelled
            }
        }
        if fallbackReason != nil { return .fallback }
        return cancelled ? .cancelled : .completed
    }

    private func applyRestore(reason: ProductCameraAdaptiveRestoreReason) {
        if restoreState == .restored || restoreState == .skipped { return }
        let isResume = restoreState == .pending
        lastRestoreReason = isResume ? .resume : reason
        if !isResume {
            actor?.consumeAdaptiveTapArm()
            ProductCameraFoundationTelemetry.logBracket(
                "ADAPTIVE_RESTORE_BEGIN",
                "sequence=\(sequenceID.uuidString) reason=\(reason.rawValue)"
            )
        }
        let outcome = actor?.restoreNormalDeviceModes(sequenceID: sequenceID, reason: lastRestoreReason ?? reason)
            ?? .skipped("noActor")
        switch outcome {
        case .restored(let focus, let exposure, let whiteBalance, let subjectArea):
            restoreState = .restored
            restoreContinuousCount += 1
            if isResume {
                ProductCameraFoundationTelemetry.logBracket(
                    "ADAPTIVE_RESTORE_END",
                    "sequence=\(sequenceID.uuidString) reason=resume focus=\(focus) exposure=\(exposure) wb=\(whiteBalance) subjectAreaMonitoring=\(subjectArea)"
                )
            } else {
                ProductCameraFoundationTelemetry.logBracket(
                    "ADAPTIVE_RESTORE_END",
                    "sequence=\(sequenceID.uuidString) focus=\(focus) exposure=\(exposure) wb=\(whiteBalance) subjectAreaMonitoring=\(subjectArea)"
                )
            }
        case .deferred(let deferredReason):
            restoreState = .pending
            if !isResume {
                ProductCameraFoundationTelemetry.logBracket(
                    "ADAPTIVE_RESTORE_DEFERRED",
                    "sequence=\(sequenceID.uuidString) reason=\(deferredReason)"
                )
            }
        case .skipped(let skippedReason):
            restoreState = .skipped
            if !isResume {
                ProductCameraFoundationTelemetry.logBracket(
                    "ADAPTIVE_RESTORE_DEFERRED",
                    "sequence=\(sequenceID.uuidString) reason=\(skippedReason)"
                )
            }
        }
    }

    private func makeDocument(bestID: UUID?, bestReason: String, completed: Bool, diagnosticMs: Int, totalMs: Int) -> ProductCameraBracketAnalysisDocument {
        ProductCameraBracketAnalysisDocument(
            schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
            policyVersion: analysisPolicy.version,
            planningPolicyVersion: planningPolicy.version,
            sequenceID: sequenceID,
            deviceIdentifier: deviceIdentifier,
            deviceType: deviceType,
            baselineSource: baselineSource,
            baselinePosition: plan.baseline,
            focusPoint: ProductCameraFocusMath.formatPoint(focusPoint),
            plannedPositions: plan.positions.map(\.requestedPosition),
            actualPositions: frames.map(\.actualLensPosition),
            frames: frames,
            bestSingleCaptureID: bestID,
            bestSingleReason: bestReason,
            beginResidentMB: beginResidentMB,
            peakResidentMB: peakResidentMB,
            preCleanupResidentMB: preCleanupResidentMB,
            postCleanupResidentMB: postCleanupResidentMB,
            endingResidentMB: endingResidentMB,
            residentDeltaFromBeginMB: peakResidentMB - beginResidentMB,
            userVisibleDurationMs: userVisibleDurationMs,
            diagnosticCompletionDurationMs: diagnosticMs,
            totalDurationMs: totalMs,
            cancellationReason: cancelReason,
            fallbackReason: fallbackReason,
            completed: completed
        )
    }

    @discardableResult
    private func recordResident(_ phase: String) -> Double {
        let observed = testingObservedResident?() ?? ProductCameraFoundationTelemetry.observedResidentMegabytes()
        peakResidentMB = max(peakResidentMB, observed)
        ProductCameraFoundationTelemetry.logBracket(
            "MEMORY",
            "phase=\(phase) residentMB=\(String(format: "%.1f", observed)) peakResidentMB=\(String(format: "%.1f", peakResidentMB))"
        )
        return observed
    }

    private func waitSettle(
        trigger: String,
        policy: ProductCameraSettlePolicy,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) {
        settleCallbackGeneration += 1
        let gen = settleCallbackGeneration
        _ = actor?.startSettle(trigger: trigger, policy: policy) { [weak self] outcome in
            guard let self, gen == self.settleCallbackGeneration else { return }
            self.lastSettle = outcome
            if outcome.result == .cancelled {
                if self.stopScheduling {
                    self.finish(cancelled: true)
                }
                return
            }
            completion(outcome)
        }
    }

    private func isCurrentSettle() -> Bool {
        !didComplete && !stopScheduling
    }

    private func setStage(_ stage: ProductCameraAdaptiveBracketStage, publish: Bool = true) {
        self.stage = stage
        progress = ProductCameraAdaptiveBracketProgress(
            isActive: isActive && stage != .completed && stage != .cancelled,
            stage: stage,
            capturedCount: frames.count,
            plannedCount: plannedCount,
            progress: ProductCameraAdaptiveBracketProgress.progressValue(
                stage: stage,
                captured: frames.count,
                planned: plannedCount
            ),
            statusText: ProductCameraAdaptiveBracketProgress.status(
                for: stage,
                captured: frames.count,
                planned: plannedCount
            )
        )
        if publish {
            observer?.adaptiveBracketDidUpdate(progress)
        }
    }
}

// MARK: - Test engine

final class ProductCameraAdaptiveBracketEngine: ProductCameraAdaptiveBracketActing {
    let sessionQueue: DispatchQueue
    let session = ProductCameraFocusSession()
    let device = ProductCameraDeviceSpy()
    let settle: ProductCameraSettleCoordinator
    let time = ProductCameraTimeSource()
    let coordinator = ProductCameraAdaptiveBracketCoordinator()
    var lifecycle = ProductCameraLifecycle()
    private(set) var captureCount = 0
    private(set) var activePhotoDelegates = 0
    private(set) var photoSettingsGenerations: [Int] = []
    private(set) var restoreContinuousCount = 0
    private(set) var finishCount = 0
    private(set) var diagnosticsFinishCount = 0
    private(set) var lastDiagnosticsSequenceID: UUID?
    private(set) var lastThumbnail: UIImage?
    private(set) var lastUIResult: ProductCameraAdaptiveBracketUIResult?
    private(set) var didCaptureAfterCancel = false
    var onDiagnosticsFinished: ((UUID) -> Void)?
    private var pendingPhotos: [(Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void] = []
    private var fixtureJPEG: Data
    var cancelOnStage: ProductCameraAdaptiveBracketStage?
    var testingForceExpansion: Bool {
        get { coordinator.testingForceExpansion }
        set { coordinator.testingForceExpansion = newValue }
    }
    var isInterrupted = false
    var lockExposureSucceeds = true
    var nextPhotoData: Data?

    init() {
        let queue = DispatchQueue(label: "com.productstudiopro.camera-foundation.session")
        sessionQueue = queue
        let time = self.time
        settle = ProductCameraSettleCoordinator(queue: nil, now: { time.now })
        device.sessionQueue = queue
        session.configure(capabilities: device.capabilities)
        _ = lifecycle.apply(.authorizationGranted)
        _ = lifecycle.apply(.configureSucceeded)
        _ = lifecycle.apply(.startRequested)
        _ = lifecycle.apply(.startSucceeded)
        fixtureJPEG = ProductCameraBracketFixture.sharpJPEG()
        coordinator.actor = self
        coordinator.observer = self
        coordinator.now = { time.now }
        coordinator.deviceIdentifier = "test-device"
        coordinator.runsAnalysisInline = true
        coordinator.runsDiagnosticsInline = true
        coordinator.runsFusion = false
        coordinator.hopToSessionQueue = { [sessionQueue] work in
            sessionQueue.async(execute: work)
        }
    }

    var canCapture: Bool { lifecycle.canCapture && !session.isClosed && isAppActive && !isInterrupted }
    var isAppActive: Bool { session.isAppActive }
    var isClosed: Bool { session.isClosed }

    func currentSnapshot() -> ProductCameraSettleSnapshot { device.snapshot }

    func restoreContinuousAutofocus(point: CGPoint) {
        device.resumeContinuous(resetPointToCenter: false, lockAEWB: session.isAEWBLocked, keepManualFocus: false)
        device.focusPoint = point
    }

    func lockFocus(position: Float, token: UInt64, completion: @escaping (UInt64, Float) -> Void) -> Bool {
        device.setManualFocus(position: position, token: token, completion: completion)
        return true
    }

    func lockExposureWhiteBalance() -> ProductCameraExposureLockSnapshot? {
        guard lockExposureSucceeds else { return nil }
        let snapshot = device.lockAEWB(bias: session.exposureBias)
        session.adoptExternalAEWBLock(snapshot)
        return snapshot
    }

    func consumeAdaptiveTapArm() {
        session.consumeTapArmAfterAdaptive()
    }

    func peekAdaptiveSubjectTarget() -> ProductCameraAdaptiveSubjectTarget? {
        session.peekAdaptiveSubjectTarget()
    }

    func consumeAdaptiveSubjectTarget(reason: String, sequenceID: UUID) {
        session.consumeAdaptiveSubjectTarget(reason: reason, sequenceID: sequenceID)
    }

    var canRestoreDeviceModes: Bool {
        !session.isClosed && !device.isInvalidated && !isInterrupted
    }

    func restoreNormalDeviceModes(
        sequenceID: UUID,
        reason: ProductCameraAdaptiveRestoreReason
    ) -> ProductCameraAdaptiveRestoreOutcome {
        _ = sequenceID
        _ = reason
        guard canRestoreDeviceModes else {
            return session.isClosed || device.isInvalidated ? .skipped("unavailable") : .deferred("interrupted")
        }
        restoreContinuousCount += 1
        _ = session.requestUnlock()
        device.restoreAcceptedStillModes()
        return .restored(
            focus: device.focusMode,
            exposure: device.exposureMode,
            whiteBalance: device.whiteBalanceMode,
            subjectAreaMonitoring: device.subjectAreaMonitoring
        )
    }

    func startSettle(
        trigger: String,
        policy: ProductCameraSettlePolicy,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) -> UInt64 {
        settle.begin(trigger: trigger, policy: policy, sample: { [device] in device.snapshot }, completion: completion)
    }

    func cancelSettle(reason: String) {
        settle.cancel(reason: reason)
    }

    func requestPhoto(completion: @escaping (Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void) {
        if coordinator.didComplete || session.isClosed || !session.isAppActive || isInterrupted {
            didCaptureAfterCancel = true
            completion(.failure(.processingFailed("cancelled")))
            return
        }
        let outcome = lifecycle.apply(.captureRequested)
        guard outcome.accepted else {
            completion(.failure(.processingFailed("lifecycle")))
            return
        }
        activePhotoDelegates += 1
        captureCount += 1
        photoSettingsGenerations.append(coordinator.lastPhotoSettingsGeneration)
        pendingPhotos.append(completion)
    }

    @discardableResult
    func beginAdaptive(tapArmed: Bool = false, tapLens: Float? = nil, point: CGPoint = CGPoint(x: 0.5, y: 0.5)) -> Bool {
        sessionQueue.sync {
            session.labFocusModeForTesting(.adaptive)
            session.captureModeForTesting(.adaptive)
            if tapArmed {
                session.armTapForTesting(lens: tapLens ?? device.snapshot.lensPosition, point: point)
            }
            guard session.requestAdaptiveShutter() else { return false }
            return coordinator.begin(
                tapArmed: tapArmed,
                tapLensPosition: tapLens ?? session.tapReadyLensPosition,
                focusPoint: point,
                deviceIdentifier: "test-device",
                deviceType: "builtInWideAngleCamera"
            )
        }
    }

    @discardableResult
    func beginAdaptiveWithSubjectTarget(point: CGPoint, tapLens: Float = 0.33) -> Bool {
        sessionQueue.sync {
            session.setAdaptiveTargetForTesting(point: point)
        }
        return beginAdaptive(tapArmed: true, tapLens: tapLens, point: point)
    }

    func settleNow(lens: Float? = nil) {
        sessionQueue.sync {
            if let lens {
                device.snapshot.lensPosition = lens
            }
            device.snapshot.isAdjustingFocus = false
            device.snapshot.isAdjustingExposure = false
            device.snapshot.isAdjustingWhiteBalance = false
            settle.ingestForTesting(device.snapshot)
            time.now += ProductCameraSettleCoordinator.stableDuration
            settle.ingestForTesting(device.snapshot)
        }
        sessionQueue.sync {}
    }

    func fireFocus(actual: Float? = nil) {
        sessionQueue.sync {
            device.fireManual(actual: actual ?? device.lastLockedLensPosition ?? device.snapshot.lensPosition)
            if let actual {
                device.snapshot.lensPosition = actual
            }
        }
        sessionQueue.sync {}
    }

    func finishPhoto(data: Data? = nil, width: Int = 64, height: Int = 48) {
        sessionQueue.sync {
            guard !pendingPhotos.isEmpty else { return }
            let completion = pendingPhotos.removeFirst()
            activePhotoDelegates = max(0, activePhotoDelegates - 1)
            let payload = data ?? nextPhotoData ?? fixtureJPEG
            completion(
                .success(
                    ProductEncodedPhoto(
                        id: UUID(),
                        data: payload,
                        pixelWidth: width,
                        pixelHeight: height,
                        processingElapsedMs: 1,
                        captureElapsedMs: 1
                    )
                )
            )
            _ = lifecycle.apply(.captureFinished)
        }
        sessionQueue.sync {}
    }

    func failPhoto() {
        sessionQueue.sync {
            guard !pendingPhotos.isEmpty else { return }
            let completion = pendingPhotos.removeFirst()
            activePhotoDelegates = max(0, activePhotoDelegates - 1)
            completion(.failure(.missingEncodedData))
            _ = lifecycle.apply(.captureFinished)
        }
        sessionQueue.sync {}
    }

    func shutterWhileActive() -> ProductCameraShutterDecision {
        sessionQueue.sync {
            session.requestShutter(snapshot: device.snapshot)
        }
    }

    func background() {
        sessionQueue.sync {
            session.handleBackground()
            coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.background.rawValue)
            if lifecycle.state == .running {
                _ = lifecycle.apply(.interruptionBegan("background"))
            }
        }
        sessionQueue.sync {}
    }

    func interrupt() {
        sessionQueue.sync {
            isInterrupted = true
            coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.interruption.rawValue)
            if lifecycle.state == .running || lifecycle.state == .capturing {
                _ = lifecycle.apply(.interruptionBegan("videoInUse"))
            }
        }
        sessionQueue.sync {}
    }

    func memoryWarning() {
        sessionQueue.sync {
            coordinator.handleMemoryWarning()
        }
        sessionQueue.sync {}
    }

    func close() {
        sessionQueue.sync {
            coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.close.rawValue, retainWritten: false)
            session.handleClose()
            device.invalidate()
            if lifecycle.captureInFlight {
                _ = lifecycle.apply(.closeRequested)
            } else {
                _ = lifecycle.apply(.closeRequested)
                if lifecycle.state == .stopping {
                    _ = lifecycle.apply(.stopSucceeded)
                }
            }
        }
        sessionQueue.sync {}
    }

    func foreground() {
        sessionQueue.sync {
            session.handleForeground()
            isInterrupted = false
            if lifecycle.state == .interrupted {
                _ = lifecycle.apply(.interruptionEnded)
            }
            if lifecycle.state == .stopped {
                _ = lifecycle.apply(.startRequested)
                _ = lifecycle.apply(.startSucceeded)
            }
            coordinator.resumeDeferredRestoreIfNeeded()
        }
        sessionQueue.sync {}
    }

    func selectAuto() {
        sessionQueue.sync {
            _ = session.requestAuto()
            device.restoreAcceptedStillModes()
        }
    }

    func shutterAfterAdaptive() -> ProductCameraShutterDecision {
        sessionQueue.sync {
            session.requestShutter(snapshot: device.snapshot)
        }
    }

    func runThreeFrameSequence(baseline: Float = 0.42) {
        device.snapshot.lensPosition = baseline
        XCTAssertEngineBegin()
        settleNow(lens: baseline)
        fireFocus(actual: baseline)
        settleNow(lens: baseline)
        settleNow(lens: baseline)
        finishPhoto()
        fireFocus(actual: baseline - 0.06)
        settleNow(lens: baseline - 0.06)
        finishPhoto()
        fireFocus(actual: baseline + 0.06)
        settleNow(lens: baseline + 0.06)
        finishPhoto()
    }

    func driveUntilComplete(maxSteps: Int = 40, actualOverride: ((Float) -> Float)? = nil) {
        var steps = 0
        while !coordinator.didComplete, steps < maxSteps {
            switch coordinator.stage {
            case .findingFocus, .settlingBaseline, .lockingExposure, .settlingProbe:
                settleNow(lens: device.snapshot.lensPosition)
            case .lockingBaseline, .movingFocus:
                let requested = device.lastLockedLensPosition ?? device.snapshot.lensPosition
                fireFocus(actual: actualOverride?(requested) ?? requested)
            case .capturing:
                finishPhoto()
            case .analyzing, .selectingBest, .restoring, .completed, .cancelled, .idle:
                break
            }
            steps += 1
        }
    }

    func runFiveFrameSequence(baseline: Float = 0.42) {
        testingForceExpansion = true
        device.snapshot.lensPosition = baseline
        XCTAssertEngineBegin()
        settleNow(lens: baseline)
        fireFocus(actual: baseline)
        settleNow(lens: baseline)
        settleNow(lens: baseline)
        finishPhoto()
        fireFocus(actual: baseline - 0.06)
        settleNow(lens: baseline - 0.06)
        finishPhoto()
        fireFocus(actual: baseline + 0.06)
        settleNow(lens: baseline + 0.06)
        finishPhoto()
        fireFocus(actual: baseline - 0.11)
        settleNow(lens: baseline - 0.11)
        finishPhoto()
        fireFocus(actual: baseline + 0.11)
        settleNow(lens: baseline + 0.11)
        finishPhoto()
    }

    private func XCTAssertEngineBegin() {
        _ = beginAdaptive()
    }
}

extension ProductCameraAdaptiveBracketEngine: ProductCameraAdaptiveBracketObserving {
    func adaptiveBracketDidUpdate(_ progress: ProductCameraAdaptiveBracketProgress) {
        if let cancelOnStage, progress.stage == cancelOnStage {
            coordinator.cancel(reason: ProductCameraAdaptiveBracketCancelReason.close.rawValue, retainWritten: false)
        }
    }

    func adaptiveBracketDidFinish(_ result: ProductCameraAdaptiveBracketUIResult, thumbnail: UIImage?) {
        finishCount += 1
        lastUIResult = result
        lastThumbnail = thumbnail
        session.endAdaptiveSequence()
    }

    func adaptiveBracketDidFinishDiagnostics(sequenceID: UUID) {
        diagnosticsFinishCount += 1
        lastDiagnosticsSequenceID = sequenceID
        onDiagnosticsFinished?(sequenceID)
    }
}

enum ProductCameraBracketFixture {
    static func jpeg(width: Int, height: Int, draw: (CGContext, Int, Int) -> Void) -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        )!
        draw(ctx, width, height)
        let image = ctx.makeImage()!
        let dest = NSMutableData()
        let uti: CFString = "public.jpeg" as CFString
        if let destination = CGImageDestinationCreateWithData(dest, uti, 1, nil) {
            CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            CGImageDestinationFinalize(destination)
        }
        return dest as Data
    }

    static func sharpJPEG(width: Int = 96, height: Int = 72) -> Data {
        jpeg(width: width, height: height) { ctx, w, h in
            for y in 0..<h {
                for x in 0..<w {
                    let on = ((x / 2) + (y / 2)) % 2 == 0
                    ctx.setFillColor(on ? UIColor.white.cgColor : UIColor.black.cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }

    static func blurredJPEG(width: Int = 96, height: Int = 72) -> Data {
        jpeg(width: width, height: height) { ctx, w, h in
            ctx.setFillColor(UIColor(white: 0.45, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
        }
    }

    static func complementaryJPEG(region: CGRect, width: Int = 96, height: Int = 72) -> Data {
        jpeg(width: width, height: height) { ctx, w, h in
            ctx.setFillColor(UIColor(white: 0.42, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let rx = Int(region.minX * CGFloat(w))
            let ry = Int(region.minY * CGFloat(h))
            let rw = Int(region.width * CGFloat(w))
            let rh = Int(region.height * CGFloat(h))
            for y in ry..<(ry + rh) {
                for x in rx..<(rx + rw) {
                    let on = ((x / 2) + (y / 2)) % 2 == 0
                    ctx.setFillColor(on ? UIColor.white.cgColor : UIColor.black.cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }

    static func texturedBorderJPEG(width: Int = 96, height: Int = 72) -> Data {
        jpeg(width: width, height: height) { ctx, w, h in
            ctx.setFillColor(UIColor(white: 0.4, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            let border = max(4, w / 8)
            for y in 0..<h {
                for x in 0..<w {
                    let edge = x < border || y < border || x >= w - border || y >= h - border
                    guard edge else { continue }
                    let on = ((x / 2) + (y / 2)) % 2 == 0
                    ctx.setFillColor(on ? UIColor.white.cgColor : UIColor.black.cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }

    static func shiftedJPEG(dx: Int, dy: Int, width: Int = 96, height: Int = 72) -> Data {
        jpeg(width: width, height: height) { ctx, w, h in
            ctx.setFillColor(UIColor(white: 0.2, alpha: 1).cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            for y in 0..<h {
                for x in 0..<w {
                    let sx = x - dx
                    let sy = y - dy
                    let on = ((sx / 3) + (sy / 3)) % 2 == 0
                    ctx.setFillColor(on ? UIColor.white.cgColor : UIColor.black.cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
        }
    }
}
#endif
