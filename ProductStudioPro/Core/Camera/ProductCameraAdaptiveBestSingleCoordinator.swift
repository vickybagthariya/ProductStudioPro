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

/// In-memory Adaptive candidate used only until Best Single is committed.
struct ProductCameraAdaptiveBestSingleCandidate: Equatable {
    var captureID: UUID
    var data: Data?
    var pixelWidth: Int
    var pixelHeight: Int
    var processingElapsedMs: Int
    var captureElapsedMs: Int
}

enum ProductCameraAdaptiveBestSingleCommit {
    static func selectAndReleaseLosers(
        frames: [ProductCameraBracketFrameRecord],
        candidates: inout [ProductCameraAdaptiveBestSingleCandidate],
        policy: ProductCameraBracketAnalysisPolicy = .v1
    ) -> (winner: ProductCameraAdaptiveBestSingleCandidate?, reason: String) {
        let best = ProductCameraBracketAnalyzer.selectBestSingle(frames: frames, policy: policy)
        guard let id = best.id else {
            for index in candidates.indices {
                candidates[index].data = nil
            }
            candidates.removeAll()
            return (nil, best.reason)
        }
        var winner: ProductCameraAdaptiveBestSingleCandidate?
        for index in candidates.indices {
            if candidates[index].captureID == id {
                winner = candidates[index]
            } else {
                candidates[index].data = nil
            }
        }
        candidates.removeAll { $0.captureID != id }
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_RELEASE_LOSERS",
            "winner=\(id.uuidString) retained=\(candidates.count) reason=\(best.reason)"
        )
        return (winner, best.reason)
    }
}

/// Production Adaptive Best-Single owner. Captures the Lab focus-probe sequence,
/// selects one native JPEG, and drops every losing candidate in memory.
/// Does not persist Lab sequences or fuse frames.
/// Parked from the default production shutter as of Gate 4B.2; kept for a later
/// explicit or depth-triggered feature.
final class ProductCameraAdaptiveBestSingleCoordinator: @unchecked Sendable {
    weak var actor: ProductCameraAdaptiveBracketActing?
    var onComplete: ((Result<ProductEncodedPhoto, ProductPhotoCaptureError>) -> Void)?

    private(set) var sequenceID = UUID()
    private(set) var generation: UInt64 = 0
    private(set) var stage: ProductCameraAdaptiveBracketStage = .idle
    private(set) var isActive = false
    private(set) var didComplete = false
    private(set) var completionCount = 0
    private(set) var photoInFlight = false
    private(set) var frames: [ProductCameraBracketFrameRecord] = []
    private(set) var plan = ProductCameraBracketPlan(policyVersion: 1, baseline: 0, positions: [], skipped: [])
    private(set) var fallbackReason: String?
    private(set) var cancelReason: String?
    private(set) var restoreContinuousCount = 0
    private(set) var restoreState: ProductCameraAdaptiveRestoreState = .idle
    private(set) var lastRestoreReason: ProductCameraAdaptiveRestoreReason?
    private(set) var lastPhotoSettingsGeneration = 0
    private(set) var lastCommittedCaptureID: UUID?
    private(set) var lastCommittedReason = ""
    private(set) var lastCommittedByteSize = 0
    private(set) var testingRetainedJPEGCount = 0
    var testingForceExpansion = false

    var planningPolicy = ProductCameraBracketPlanningPolicy.current
    var analysisPolicy = ProductCameraBracketAnalysisPolicy.v1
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
    private var baselineRegistrationProxy: CGImage?
    private var stopScheduling = false
    private var focusCallbackGeneration: UInt64 = 0
    private var settleCallbackGeneration: UInt64 = 0
    private var photoCallbackGeneration: UInt64 = 0
    private var candidates: [ProductCameraAdaptiveBestSingleCandidate] = []
    private var beginResidentMB: Double = 0
    private var peakResidentMB: Double = 0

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
        _ = deviceIdentifier
        _ = deviceType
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
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_BEGIN",
            "sequence=\(sequenceID.uuidString) tapArmed=\(tapArmed)"
        )
        if tapArmed, let tap = tapLensPosition, ProductCameraBracketMath.isValidLensPosition(tap) {
            baselineSource = .tap
            lockBaseline(tap)
        } else {
            baselineSource = .auto
            acquireAutoBaseline()
        }
        return true
    }

    func cancel(reason: String) {
        if didComplete { return }
        guard isActive else { return }
        stopScheduling = true
        cancelReason = reason
        actor?.cancelSettle(reason: reason)
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        if !photoInFlight {
            finishAfterCancel()
        }
    }

    func handleMemoryWarning() {
        cancel(reason: ProductCameraAdaptiveBracketCancelReason.memoryWarning.rawValue)
    }

    func resumeDeferredRestoreIfNeeded() {
        guard restoreState == .pending else { return }
        applyRestore(reason: .resume)
    }

    private func resetForBegin() {
        sequenceID = UUID()
        generation += 1
        stage = .idle
        didComplete = false
        completionCount = 0
        photoInFlight = false
        frames = []
        candidates = []
        plan = ProductCameraBracketPlan(policyVersion: planningPolicy.version, baseline: 0, positions: [], skipped: [])
        fallbackReason = nil
        cancelReason = nil
        stopScheduling = false
        currentIndex = 0
        lockedExposure = nil
        baselineRegistrationProxy = nil
        restoreContinuousCount = 0
        restoreState = .idle
        lastRestoreReason = nil
        lastPhotoSettingsGeneration = 0
        lastCommittedCaptureID = nil
        lastCommittedReason = ""
        lastCommittedByteSize = 0
        testingRetainedJPEGCount = 0
        beginResidentMB = 0
        peakResidentMB = 0
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        photoCallbackGeneration += 1
    }

    private func acquireAutoBaseline() {
        guard !stopScheduling else { return finishAfterCancel() }
        stage = .findingFocus
        actor?.restoreContinuousAutofocus(point: focusPoint)
        waitSettle(trigger: "adaptiveBaseline", policy: .still) { [weak self] outcome in
            guard let self, self.isCurrentSettle() else { return }
            self.lockBaseline(outcome.snapshot.lensPosition)
        }
    }

    private func lockBaseline(_ position: Float) {
        guard !stopScheduling else { return finishAfterCancel() }
        guard ProductCameraBracketMath.isValidLensPosition(position) else {
            fallbackReason = ProductCameraAdaptiveBracketCancelReason.invalidBaseline.rawValue
            finishAfterCancel()
            return
        }
        stage = .lockingBaseline
        let started = now()
        let token = generation
        focusCallbackGeneration += 1
        let callbackGen = focusCallbackGeneration
        let applied = actor?.lockFocus(position: position, token: token) { [weak self] callbackToken, actual in
            guard let self, callbackToken == token, callbackGen == self.focusCallbackGeneration else { return }
            self.lastFocusLockElapsedMs = Int(((self.now() - started) * 1000).rounded())
            self.settleAfterBaselineLock(actual)
        } ?? false
        if !applied {
            fallbackReason = ProductCameraAdaptiveBracketCancelReason.invalidBaseline.rawValue
            finishAfterCancel()
        }
    }

    private func settleAfterBaselineLock(_ actual: Float) {
        guard !stopScheduling else { return finishAfterCancel() }
        stage = .settlingBaseline
        waitSettle(trigger: "adaptiveBaselineLock", policy: .still) { [weak self] outcome in
            guard let self, self.isCurrentSettle() else { return }
            let position = ProductCameraBracketMath.isValidLensPosition(outcome.snapshot.lensPosition)
                ? outcome.snapshot.lensPosition
                : actual
            self.plan = ProductCameraBracketPlanner.initialPlan(baseline: position, policy: self.planningPolicy)
            ProductCameraFoundationTelemetry.logBracket(
                "PRODUCTION_ADAPTIVE_PLAN",
                "baseline=\(ProductCameraFocusMath.formatLens(self.plan.baseline)) count=\(self.plan.positions.count)"
            )
            self.lockExposureThenCapture()
        }
    }

    private func lockExposureThenCapture() {
        guard !stopScheduling else { return finishAfterCancel() }
        stage = .lockingExposure
        let alreadyStable = lastSettle.result == .settled
            && lastSettle.focusExposureReady
            && lastSettle.wbReady
        if alreadyStable {
            applyExposureLockAndCapture()
            return
        }
        waitSettle(trigger: "adaptiveExposureLock", policy: .lock) { [weak self] _ in
            guard let self, self.isCurrentSettle() else { return }
            self.applyExposureLockAndCapture()
        }
    }

    private func applyExposureLockAndCapture() {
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
                "PRODUCTION_ADAPTIVE_PLAN",
                "fallback=exposureLockUnavailable count=\(plan.positions.count)"
            )
        }
        currentIndex = 0
        captureCurrentOrFinish()
    }

    private func captureCurrentOrFinish() {
        guard !didComplete else { return }
        guard !stopScheduling else { return finishAfterCancel() }
        guard currentIndex < plan.positions.count else {
            finalizeAnalysis()
            return
        }
        let item = plan.positions[currentIndex]
        currentRole = item.role
        currentRequested = item.requestedPosition
        if currentIndex == 0 {
            captureCurrent()
            return
        }
        moveFocusThenCapture(item)
    }

    private func moveFocusThenCapture(_ item: ProductCameraBracketPlannedPosition) {
        guard !stopScheduling else { return finishAfterCancel() }
        stage = .movingFocus
        lockAndSettle(position: item.requestedPosition) { [weak self] in
            guard let self, self.isCurrentSettle() else { return }
            self.captureCurrent()
        }
    }

    private func lockAndSettle(position: Float, completion: @escaping () -> Void) {
        let started = now()
        let token = generation
        focusCallbackGeneration += 1
        let callbackGen = focusCallbackGeneration
        let applied = actor?.lockFocus(position: position, token: token) { [weak self] callbackToken, _ in
            guard let self, callbackToken == token, callbackGen == self.focusCallbackGeneration else { return }
            self.lastFocusLockElapsedMs = Int(((self.now() - started) * 1000).rounded())
            self.stage = .settlingProbe
            self.waitSettle(trigger: "adaptiveProbe", policy: .still) { [weak self] _ in
                guard let self, self.isCurrentSettle() else { return }
                completion()
            }
        } ?? false
        if !applied {
            fallbackReason = "focusLockFailed"
            currentIndex += 1
            captureCurrentOrFinish()
        }
    }

    private func captureCurrent() {
        guard !didComplete, !stopScheduling else { return finishAfterCancel() }
        guard actor?.canCapture == true, actor?.isAppActive == true, actor?.isInterrupted != true else {
            cancel(reason: actor?.isInterrupted == true
                ? ProductCameraAdaptiveBracketCancelReason.interruption.rawValue
                : ProductCameraAdaptiveBracketCancelReason.background.rawValue)
            return
        }
        stage = .capturing
        photoInFlight = true
        photoCallbackGeneration += 1
        lastPhotoSettingsGeneration += 1
        let photoGen = photoCallbackGeneration
        let role = currentRole
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_FRAME_BEGIN",
            "index=\(currentIndex) role=\(role.rawValue) position=\(ProductCameraFocusMath.formatLens(currentRequested))"
        )
        actor?.requestPhoto { [weak self] result in
            guard let self else { return }
            self.photoInFlight = false
            guard photoGen == self.photoCallbackGeneration else { return }
            guard !self.didComplete else { return }
            switch result {
            case .success(let photo):
                self.handleEncodedFrame(photo)
            case .failure:
                self.fallbackReason = ProductCameraAdaptiveBracketCancelReason.captureFailed.rawValue
                if self.frames.contains(where: { $0.role == .baseline }) || !self.candidates.isEmpty {
                    self.finalizeAnalysis()
                } else {
                    self.finish(commit: false)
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
        candidates.append(
            ProductCameraAdaptiveBestSingleCandidate(
                captureID: photo.id,
                data: photo.data,
                pixelWidth: photo.pixelWidth,
                pixelHeight: photo.pixelHeight,
                processingElapsedMs: photo.processingElapsedMs,
                captureElapsedMs: photo.captureElapsedMs
            )
        )
        testingRetainedJPEGCount = candidates.filter { $0.data != nil }.count
        _ = recordResident("FRAME_HELD")
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_FRAME_END",
            "index=\(frameIndex) role=\(role.rawValue) bytes=\(photo.data.count) retained=\(testingRetainedJPEGCount)"
        )
        stage = .analyzing
        guard !didComplete, !stopScheduling else {
            finishAfterCancel()
            return
        }
        let jpeg = photo.data
        let tap = tapPoint
        let policy = analysisPolicy
        let baselineProxy = baselineRegistrationProxy
        let metrics = ProductCameraBracketAnalyzer.analyzeEncodedJPEG(jpeg, tapPoint: tap, policy: policy)
        var motion = ProductCameraBracketMotionEstimate.unavailable
        var newBaselineProxy: CGImage?
        if role != .baseline, metrics != nil, let baselineProxy {
            autoreleasepool {
                if let candidate = ProductCameraFoundationImageIO.analysisProxyCGImage(from: jpeg, maxLongEdge: 256) {
                    motion = ProductCameraBracketAnalyzer.estimateMotion(
                        baselineProxy: baselineProxy,
                        candidateProxy: candidate,
                        policy: policy
                    )
                }
            }
        } else if role == .baseline {
            newBaselineProxy = ProductCameraFoundationImageIO.analysisProxyCGImage(from: jpeg, maxLongEdge: 256)
        }
        if role == .baseline {
            baselineRegistrationProxy = newBaselineProxy
        }
        let classification: ProductCameraBracketClassificationResult
        if let metrics {
            classification = ProductCameraBracketAnalyzer.classify(
                metrics: metrics,
                role: role,
                baseline: frames.first(where: { $0.role == .baseline })?.metrics,
                exposure: exposure,
                lockedExposure: lockedExposure,
                motion: motion,
                tapPoint: tap,
                policy: policy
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
            sha256: "",
            fileName: role.fileName,
            metrics: metrics,
            motion: motion,
            classification: classification.classification,
            classificationReasons: classification.reasons
        )
        frames.append(record)
        considerExpansion(after: record, classification: classification)
        currentIndex += 1
        if stopScheduling {
            finishAfterCancel()
            return
        }
        captureCurrentOrFinish()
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
        stage = .selectingBest
        _ = recordResident("SELECTING_BEST")
        finish(commit: true)
    }

    private func finishAfterCancel() {
        if shouldCommitUsableFallback {
            finalizeAnalysis()
        } else {
            finish(commit: false)
        }
    }

    private var shouldCommitUsableFallback: Bool {
        let reason = cancelReason ?? ""
        if reason == ProductCameraAdaptiveBracketCancelReason.close.rawValue
            || reason == ProductCameraAdaptiveBracketCancelReason.serviceDeinit.rawValue {
            return false
        }
        return candidates.contains(where: { $0.data != nil })
    }

    private func finish(commit: Bool) {
        guard !didComplete else { return }
        didComplete = true
        isActive = false
        photoCallbackGeneration += 1
        focusCallbackGeneration += 1
        settleCallbackGeneration += 1
        completionCount += 1
        actor?.consumeAdaptiveSubjectTarget(
            reason: commit ? "completed" : "cancelled",
            sequenceID: sequenceID
        )
        stage = .restoring
        applyRestore(reason: restoreReason(commit: commit))
        baselineRegistrationProxy = nil
        var committed: ProductEncodedPhoto?
        if commit {
            let selection = ProductCameraAdaptiveBestSingleCommit.selectAndReleaseLosers(
                frames: frames,
                candidates: &candidates,
                policy: analysisPolicy
            )
            lastCommittedCaptureID = selection.winner?.captureID
            lastCommittedReason = selection.reason
            if let winner = selection.winner, let data = winner.data {
                lastCommittedByteSize = data.count
                committed = ProductEncodedPhoto(
                    id: winner.captureID,
                    data: data,
                    pixelWidth: winner.pixelWidth,
                    pixelHeight: winner.pixelHeight,
                    processingElapsedMs: winner.processingElapsedMs,
                    captureElapsedMs: winner.captureElapsedMs
                )
            } else if fallbackReason == nil {
                fallbackReason = selection.reason
            }
        } else {
            for index in candidates.indices {
                candidates[index].data = nil
            }
        }
        candidates.removeAll()
        frames.removeAll()
        testingRetainedJPEGCount = 0
        _ = recordResident("POST_CLEANUP")
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_SEQUENCE_END",
            "commit=\(commit) winner=\(lastCommittedCaptureID?.uuidString ?? "none") reason=\(lastCommittedReason) retainedJPEG=0 durationMs=\(Int(((now() - startedAt) * 1000).rounded()))"
        )
        ProductCameraFoundationTelemetry.logMemory(
            "PRODUCTION_ADAPTIVE_CLEANUP",
            "peakResidentMB=\(String(format: "%.1f", peakResidentMB)) beginResidentMB=\(String(format: "%.1f", beginResidentMB))"
        )
        if let committed {
            onComplete?(.success(committed))
        } else {
            onComplete?(
                .failure(
                    .processingFailed(cancelReason ?? fallbackReason ?? "adaptive_failed")
                )
            )
        }
    }

    private func restoreReason(commit: Bool) -> ProductCameraAdaptiveRestoreReason {
        if let cancelReason {
            switch ProductCameraAdaptiveBracketCancelReason(rawValue: cancelReason) {
            case .background: return .background
            case .interruption: return .interruption
            case .runtimeError: return .error
            case .exposureLockUnavailable, .invalidBaseline, .captureFailed, .memoryWarning:
                return .fallback
            default: return .cancelled
            }
        }
        if fallbackReason != nil { return .fallback }
        return commit ? .completed : .cancelled
    }

    private func applyRestore(reason: ProductCameraAdaptiveRestoreReason) {
        if restoreState == .restored || restoreState == .skipped { return }
        let isResume = restoreState == .pending
        lastRestoreReason = isResume ? .resume : reason
        if !isResume {
            actor?.consumeAdaptiveTapArm()
        }
        let outcome = actor?.restoreNormalDeviceModes(sequenceID: sequenceID, reason: lastRestoreReason ?? reason)
            ?? .skipped("noActor")
        switch outcome {
        case .restored:
            restoreState = .restored
            restoreContinuousCount += 1
        case .deferred:
            restoreState = .pending
        case .skipped:
            restoreState = .skipped
        }
    }

    @discardableResult
    private func recordResident(_ phase: String) -> Double {
        let observed = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        peakResidentMB = max(peakResidentMB, observed)
        ProductCameraFoundationTelemetry.logBracket(
            "PRODUCTION_ADAPTIVE_MEMORY",
            "phase=\(phase) residentMB=\(String(format: "%.1f", observed)) peakResidentMB=\(String(format: "%.1f", peakResidentMB)) retainedJPEG=\(candidates.filter { $0.data != nil }.count)"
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
                    self.finishAfterCancel()
                }
                return
            }
            completion(outcome)
        }
    }

    private func isCurrentSettle() -> Bool {
        !didComplete && !stopScheduling
    }
}
