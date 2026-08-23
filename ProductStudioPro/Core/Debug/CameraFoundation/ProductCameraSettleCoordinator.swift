#if DEBUG
import Foundation

/// Queue-confined settle monitor. Never polls on the main thread.
final class ProductCameraSettleCoordinator: @unchecked Sendable {
    static let stableDuration: TimeInterval = 0.150
    static let timeout: TimeInterval = 1.200
    static let pollInterval: TimeInterval = 0.050

    private let queue: DispatchQueue?
    private let now: () -> TimeInterval
    private var token: UInt64 = 0
    private var startedAt: TimeInterval = 0
    private var stableSince: TimeInterval?
    private var sample: (() -> ProductCameraSettleSnapshot)?
    private var onComplete: ((ProductCameraSettleOutcome) -> Void)?
    private var timer: DispatchSourceTimer?
    private var didComplete = false
    private var trigger = "shutter"
    private var policy: ProductCameraSettlePolicy = .still

    var isSettling: Bool { onComplete != nil && !didComplete }
    var currentToken: UInt64 { token }

    init(queue: DispatchQueue? = nil, now: @escaping () -> TimeInterval = { CFAbsoluteTimeGetCurrent() }) {
        self.queue = queue
        self.now = now
    }

    @discardableResult
    func begin(
        trigger: String,
        policy: ProductCameraSettlePolicy = .still,
        sample: @escaping () -> ProductCameraSettleSnapshot,
        completion: @escaping (ProductCameraSettleOutcome) -> Void
    ) -> UInt64 {
        cancel(reason: "superseded")
        self.trigger = trigger
        self.policy = policy
        self.sample = sample
        self.onComplete = completion
        didComplete = false
        token += 1
        startedAt = now()
        stableSince = nil
        ProductCameraFoundationTelemetry.logFocus("SETTLE_BEGIN", "trigger=\(trigger) policy=\(policy == .lock ? "lock" : "still")")
        startTimerIfNeeded()
        evaluate(sample())
        return token
    }

    func ingestForTesting(_ snapshot: ProductCameraSettleSnapshot) {
        evaluate(snapshot)
    }

    func cancel(reason: String) {
        guard !didComplete, onComplete != nil else {
            invalidateTimer()
            onComplete = nil
            sample = nil
            return
        }
        let snapshot = sample?() ?? .unknown
        finish(.cancelled, snapshot: snapshot, cancelReason: reason)
    }

    private func isBlocking(_ snapshot: ProductCameraSettleSnapshot) -> Bool {
        if snapshot.isAdjustingFocus || snapshot.isAdjustingExposure {
            return true
        }
        if policy == .lock, snapshot.isAdjustingWhiteBalance {
            return true
        }
        return false
    }

    private func evaluate(_ snapshot: ProductCameraSettleSnapshot) {
        guard !didComplete, onComplete != nil else { return }
        let timestamp = now()
        let elapsed = timestamp - startedAt
        if elapsed >= Self.timeout {
            finish(.timeout, snapshot: snapshot, stableMs: 0)
            return
        }
        if isBlocking(snapshot) {
            stableSince = nil
        } else if stableSince == nil {
            stableSince = timestamp
        } else {
            let stable = timestamp - (stableSince ?? timestamp)
            let stableMs = Int((stable * 1000).rounded())
            if stableMs >= Int((Self.stableDuration * 1000).rounded()) {
                finish(.settled, snapshot: snapshot, stableMs: max(stableMs, 150))
            }
        }
    }

    private func finish(
        _ result: ProductCameraSettleResult,
        snapshot: ProductCameraSettleSnapshot,
        stableMs: Int = 0,
        cancelReason: String? = nil
    ) {
        guard !didComplete else { return }
        didComplete = true
        invalidateTimer()
        let elapsedMs = Int(((now() - startedAt) * 1000).rounded())
        let wbReady = snapshot.whiteBalanceReady
        let focusExposureReady = snapshot.focusExposureReady
        let outcome = ProductCameraSettleOutcome(
            result: result,
            snapshot: snapshot,
            elapsedMs: elapsedMs,
            stableMs: stableMs,
            token: token,
            wbReady: wbReady,
            focusExposureReady: focusExposureReady
        )
        let wbField = wbReady ? "wbReady" : "wbStillAdjusting"
        switch result {
        case .settled:
            ProductCameraFoundationTelemetry.logFocus(
                "SETTLE_END",
                "result=settled elapsedMs=\(elapsedMs) stableMs=\(stableMs) lensPosition=\(ProductCameraFocusMath.formatLens(snapshot.lensPosition)) iso=\(snapshot.iso) exposureMs=\(String(format: "%.3f", snapshot.exposureMs)) focusExposureReady=\(focusExposureReady) \(wbField)"
            )
        case .timeout:
            ProductCameraFoundationTelemetry.logFocus(
                "SETTLE_END",
                "result=timeout elapsedMs=\(elapsedMs) focusAdjusting=\(snapshot.isAdjustingFocus) exposureAdjusting=\(snapshot.isAdjustingExposure) wbAdjusting=\(snapshot.isAdjustingWhiteBalance) focusExposureReady=\(focusExposureReady) \(wbField)"
            )
        case .cancelled:
            ProductCameraFoundationTelemetry.logFocus(
                "SETTLE_END",
                "result=cancelled elapsedMs=\(elapsedMs) reason=\(cancelReason ?? "unknown")"
            )
        }
        let completion = onComplete
        onComplete = nil
        sample = nil
        completion?(outcome)
    }

    private func startTimerIfNeeded() {
        guard let queue else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + Self.pollInterval, repeating: Self.pollInterval)
        timer.setEventHandler { [weak self] in
            guard let self, let sample = self.sample else { return }
            self.evaluate(sample())
        }
        self.timer = timer
        timer.resume()
    }

    private func invalidateTimer() {
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
    }
}
#endif
