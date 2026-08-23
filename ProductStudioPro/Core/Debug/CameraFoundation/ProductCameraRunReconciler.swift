#if DEBUG
import Foundation

enum ProductCameraReconcileAction: String, Equatable {
    case start
    case stop
    case noop
}

enum ProductCameraStartAttempt: Equatable {
    case invoked
    case alreadyRunning
    case skipped
}

enum ProductCameraStopAttempt: Equatable {
    case invoked
    case alreadyStopped
    case skipped
}

/// Camera run intent. Notifications update flags; only `reconcileAction()` decides start/stop.
struct ProductCameraRunIntent: Equatable {
    var wantsCameraOpen = false
    var isAppActive = true
    var isSessionInterrupted = false
    var isStartInFlight = false
    var isStopInFlight = false
    var isConfigured = false
    var captureInFlight = false
    var sessionRunning = false
    var sessionIsInterrupted = false
    var configurationDepth = 0
    var lifecycleState: ProductCameraLifecycleState = .idle

    var effectiveInterrupted: Bool {
        isSessionInterrupted || sessionIsInterrupted
    }

    var shouldRun: Bool {
        wantsCameraOpen && isAppActive && !effectiveInterrupted && isConfigured
    }

    var needsAdoptRunning: Bool {
        switch lifecycleState {
        case .running, .capturing, .starting, .failed:
            return false
        default:
            return true
        }
    }

    var needsAdoptStopped: Bool {
        switch lifecycleState {
        case .running, .capturing:
            return true
        default:
            return false
        }
    }

    func reconcileAction() -> ProductCameraReconcileAction {
        if configurationDepth != 0 { return .noop }
        if shouldRun {
            if isStartInFlight || isStopInFlight { return .noop }
            if sessionRunning {
                return needsAdoptRunning ? .start : .noop
            }
            return .start
        }
        if captureInFlight || isStopInFlight { return .noop }
        if sessionRunning || isStartInFlight { return .stop }
        if needsAdoptStopped { return .stop }
        return .noop
    }

    mutating func setAppActive(_ active: Bool) -> Bool {
        guard isAppActive != active else { return false }
        isAppActive = active
        return true
    }

    mutating func setInterrupted(_ interrupted: Bool) -> Bool {
        guard isSessionInterrupted != interrupted else { return false }
        isSessionInterrupted = interrupted
        return true
    }

    func telemetry(reason: String, action: ProductCameraReconcileAction) -> String {
        "reason=\(reason) lifecycle=\(lifecycleState.rawValue) wantsOpen=\(wantsCameraOpen) appActive=\(isAppActive) interrupted=\(effectiveInterrupted) sessionRunning=\(sessionRunning) startInFlight=\(isStartInFlight) stopInFlight=\(isStopInFlight) desiredRun=\(shouldRun) action=\(action.rawValue)"
    }
}

/// Applies start/stop only after an accepted, non-idempotent lifecycle transition.
enum ProductCameraRunGate {
    @discardableResult
    static func performStart(
        apply: (ProductCameraLifecycleEvent) -> ProductCameraLifecycleOutcome,
        sessionIsRunning: Bool,
        startRunning: () -> Void
    ) -> ProductCameraStartAttempt {
        let outcome = apply(.startRequested)
        guard outcome.accepted, outcome.from != .starting, outcome.to == .starting else {
            return .skipped
        }
        if sessionIsRunning {
            _ = apply(.startSucceeded)
            return .alreadyRunning
        }
        startRunning()
        return .invoked
    }

    @discardableResult
    static func performStop(
        apply: (ProductCameraLifecycleEvent) -> ProductCameraLifecycleOutcome,
        sessionIsRunning: Bool,
        stopRunning: () -> Void
    ) -> ProductCameraStopAttempt {
        let outcome = apply(.stopRequested)
        guard outcome.accepted else { return .skipped }
        if sessionIsRunning {
            stopRunning()
            _ = apply(.stopSucceeded)
            return .invoked
        }
        if outcome.to == .stopping {
            _ = apply(.stopSucceeded)
        }
        return .alreadyStopped
    }
}

/// Deterministic start/stop owner for tests. Uses the same intent + gate as the service.
final class ProductCameraRunEngine {
    var intent = ProductCameraRunIntent()
    var lifecycle = ProductCameraLifecycle()
    let coordinator: ProductCaptureSessionCoordinator
    var assumeStartSucceeds = true
    private(set) var lastAction: ProductCameraReconcileAction = .noop

    var startCount: Int { coordinator.startCount }
    var stopCount: Int { coordinator.stopCount }

    init(coordinator: ProductCaptureSessionCoordinator = ProductCaptureSessionCoordinator()) {
        self.coordinator = coordinator
    }

    @discardableResult
    func apply(_ event: ProductCameraLifecycleEvent) -> ProductCameraLifecycleOutcome {
        lifecycle.apply(event)
    }

    func configureAndStart() {
        intent.wantsCameraOpen = true
        intent.isAppActive = true
        intent.isSessionInterrupted = false
        intent.isConfigured = true
        _ = apply(.authorizationGranted)
        _ = apply(.configureSucceeded)
        reconcile(reason: "open")
    }

    func setAppActive(_ active: Bool) {
        if intent.setAppActive(active) {
            ProductCameraFoundationTelemetry.log("APP_ACTIVE", "changed=\(active)")
        }
    }

    func setInterrupted(_ interrupted: Bool, reason: String, source: String) {
        if intent.setInterrupted(interrupted) {
            ProductCameraFoundationTelemetry.log(
                "SESSION_INTERRUPTED",
                "changed=\(interrupted) reason=\(reason) source=\(source)"
            )
        }
        if interrupted {
            _ = apply(.interruptionBegan(reason))
        } else {
            _ = apply(.interruptionEnded)
        }
    }

    @discardableResult
    func reconcile(reason: String) -> ProductCameraReconcileAction {
        intent.captureInFlight = lifecycle.captureInFlight
        intent.configurationDepth = coordinator.configurationDepth
        intent.lifecycleState = lifecycle.state
        normalizeSessionTruthIfNeeded(reason: reason)
        intent.lifecycleState = lifecycle.state
        var action = intent.reconcileAction()
        if action == .start, lifecycle.state == .failed {
            action = .noop
        }
        lastAction = action
        ProductCameraFoundationTelemetry.log("RECONCILE", intent.telemetry(reason: reason, action: action))
        switch action {
        case .start:
            let attempt = performStart()
            if attempt == .alreadyRunning {
                ProductCameraFoundationTelemetry.log(
                    "SESSION_STATE_SYNCHRONIZED",
                    "lifecycle=\(lifecycle.state.rawValue) actualRunning=\(intent.sessionRunning) reason=\(reason)"
                )
            }
        case .stop:
            performStop()
        case .noop:
            break
        }
        return action
    }

    /// If the session is already running while lifecycle is `.stopped`, adopt `.running` before start/stop.
    private func normalizeSessionTruthIfNeeded(reason: String) {
        if intent.sessionRunning,
           !intent.shouldRun,
           !lifecycle.closeRequested,
           lifecycle.state == .stopped || lifecycle.state == .ready {
            _ = apply(.startRequested)
            if lifecycle.state == .starting {
                _ = apply(.startSucceeded)
                ProductCameraFoundationTelemetry.log(
                    "SESSION_STATE_SYNCHRONIZED",
                    "lifecycle=running actualRunning=true reason=\(reason)_normalize_before_stop"
                )
            }
        }
    }

    @discardableResult
    func performStart() -> ProductCameraStartAttempt {
        let attempt = ProductCameraRunGate.performStart(
            apply: { self.apply($0) },
            sessionIsRunning: intent.sessionRunning
        ) { [self] in
            intent.isStartInFlight = true
            coordinator.startRunning()
            intent.isStartInFlight = false
            intent.sessionRunning = assumeStartSucceeds
        }
        if attempt == .invoked {
            completeStartAttempt()
        }
        return attempt
    }

    /// Transient start failure (interrupted / inactive) returns to stopped or interrupted, never failed.
    func completeStartAttempt() {
        if intent.sessionRunning {
            _ = apply(.startSucceeded)
            return
        }
        if intent.effectiveInterrupted {
            _ = apply(.interruptionBegan("background"))
        } else {
            _ = apply(.startDeferred)
        }
        intent.sessionRunning = false
    }

    @discardableResult
    func performStop() -> ProductCameraStopAttempt {
        intent.isStopInFlight = true
        let attempt = ProductCameraRunGate.performStop(
            apply: { self.apply($0) },
            sessionIsRunning: intent.sessionRunning
        ) { [self] in
            coordinator.stopRunning()
            intent.sessionRunning = false
        }
        intent.isStopInFlight = false
        return attempt
    }
}
#endif
