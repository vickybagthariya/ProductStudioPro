#if DEBUG
import Foundation

/// Authoritative Gate 1 camera-foundation lifecycle. Pure logic — no AVFoundation.
enum ProductCameraLifecycleState: String, Equatable {
    case idle
    case requestingAuthorization
    case configuring
    case ready
    case starting
    case running
    case capturing
    case stopping
    case stopped
    case interrupted
    case failed
}

enum ProductCameraLifecycleEvent: Equatable {
    case requestAuthorization
    case authorizationGranted
    case authorizationDenied(String)
    case configureBegin
    case configureSucceeded
    case configureFailed(String)
    case startRequested
    case startSucceeded
    case startFailed(String)
    case startDeferred
    case captureRequested
    case captureFinished
    case stopRequested
    case stopSucceeded
    case interruptionBegan(String)
    case interruptionEnded
    case runtimeError(String)
    case closeRequested
    case resetForReopen
}

struct ProductCameraLifecycleOutcome: Equatable {
    var accepted: Bool
    var from: ProductCameraLifecycleState
    var to: ProductCameraLifecycleState
    var closeDeferred: Bool
    var note: String?
}

struct ProductCameraLifecycle: Equatable {
    private(set) var state: ProductCameraLifecycleState = .idle
    private(set) var closeRequested = false
    private(set) var captureInFlight = false
    private(set) var interruptionReason: String?
    private(set) var failureReason: String?

    var canCapture: Bool { state == .running && !captureInFlight && !closeRequested }
    var isTerminalStopped: Bool { state == .stopped }
    var isSessionMutable: Bool {
        switch state {
        case .configuring, .ready, .starting, .running, .capturing, .stopping, .interrupted:
            return true
        default:
            return false
        }
    }

    @discardableResult
    mutating func apply(_ event: ProductCameraLifecycleEvent) -> ProductCameraLifecycleOutcome {
        let from = state
        var accepted = true
        var closeDeferred = false
        var note: String?

        switch (state, event) {
        case (.idle, .requestAuthorization):
            state = .requestingAuthorization

        case (.idle, .authorizationGranted):
            state = .configuring

        case (.idle, .closeRequested), (.stopped, .closeRequested):
            state = .stopped
            closeRequested = true
            note = "close_idempotent"

        case (.idle, .resetForReopen), (.stopped, .resetForReopen), (.failed, .resetForReopen):
            reset()
            note = "reset_for_reopen"

        case (.requestingAuthorization, .authorizationGranted):
            state = .configuring

        case (.requestingAuthorization, .authorizationDenied(let reason)):
            fail(reason)

        case (.requestingAuthorization, .closeRequested):
            closeRequested = true
            state = .stopped
            note = "close_before_session"

        case (.configuring, .configureBegin):
            note = "configure_idempotent"

        case (.configuring, .configureSucceeded):
            state = .ready

        case (.configuring, .configureFailed(let reason)):
            fail(reason)

        case (.configuring, .closeRequested):
            closeRequested = true
            state = .stopping

        case (.ready, .startRequested):
            state = .starting

        case (.ready, .closeRequested):
            closeRequested = true
            state = .stopping

        case (.ready, .stopRequested):
            note = "stop_while_ready"

        case (.starting, .startRequested):
            note = "start_idempotent"

        case (.starting, .startSucceeded):
            if closeRequested {
                state = .stopping
                note = "start_then_stop"
            } else {
                state = .running
            }

        case (.starting, .startFailed(let reason)):
            fail(reason)

        case (.starting, .startDeferred):
            state = .stopped
            note = "start_deferred"

        case (.starting, .closeRequested):
            closeRequested = true
            note = "close_while_starting"

        case (.starting, .stopRequested):
            state = .stopping
            note = "stop_while_starting"

        case (.starting, .interruptionBegan(let reason)):
            interruptionReason = reason
            state = .interrupted
            note = "interrupt_while_starting"

        case (.starting, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_end_idempotent"

        case (.starting, .runtimeError):
            note = "runtime_error_while_inactive"

        case (.running, .startRequested):
            note = "start_idempotent"

        case (.running, .captureRequested):
            state = .capturing
            captureInFlight = true

        case (.running, .stopRequested):
            state = .stopping
            note = "stop_requested"

        case (.running, .closeRequested):
            closeRequested = true
            state = .stopping

        case (.running, .interruptionBegan(let reason)):
            interruptionReason = reason
            state = .interrupted

        case (.running, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_end_idempotent"

        case (.running, .runtimeError(let reason)):
            fail(reason)

        case (.capturing, .captureRequested):
            accepted = false
            note = "double_shutter"

        case (.capturing, .captureFinished):
            captureInFlight = false
            if closeRequested {
                state = .stopping
                note = "close_after_capture"
            } else if interruptionReason != nil {
                state = .interrupted
            } else {
                state = .running
            }

        case (.capturing, .closeRequested):
            closeRequested = true
            closeDeferred = true
            note = "close_deferred"

        case (.capturing, .stopRequested):
            note = "stop_deferred"

        case (.capturing, .interruptionBegan(let reason)):
            interruptionReason = reason
            note = "interrupt_while_capturing"

        case (.capturing, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_cleared_while_capturing"

        case (.capturing, .runtimeError(let reason)):
            failureReason = reason
            note = "runtime_error_while_capturing"

        case (.stopping, .stopSucceeded):
            state = .stopped
            captureInFlight = false

        case (.stopping, .stopRequested):
            note = "stop_idempotent"

        case (.stopping, .closeRequested):
            closeRequested = true
            note = "stop_idempotent"

        case (.stopping, .interruptionBegan(let reason)):
            interruptionReason = reason
            note = "interrupt_while_stopping"

        case (.stopping, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_cleared_while_stopping"

        case (.stopping, .captureFinished):
            captureInFlight = false
            note = "capture_finished_while_stopping"

        case (.stopping, .runtimeError):
            note = "runtime_error_while_inactive"

        case (.stopped, .startRequested):
            if closeRequested {
                accepted = false
                note = "start_after_close"
            } else {
                state = .starting
                note = "restart_after_stopped"
            }

        case (.stopped, .interruptionBegan(let reason)):
            interruptionReason = reason
            note = "interrupt_while_stopped"

        case (.stopped, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_cleared_while_stopped"

        case (.stopped, .runtimeError),
             (.idle, .runtimeError),
             (.requestingAuthorization, .runtimeError),
             (.configuring, .runtimeError),
             (.ready, .runtimeError):
            note = "runtime_error_while_inactive"

        case (.idle, .interruptionEnded),
             (.requestingAuthorization, .interruptionEnded),
             (.configuring, .interruptionEnded),
             (.ready, .interruptionEnded):
            interruptionReason = nil
            note = "interrupt_end_idempotent"

        case (.interrupted, .interruptionBegan(let reason)):
            interruptionReason = reason
            note = "interrupt_idempotent"

        case (.interrupted, .interruptionEnded):
            interruptionReason = nil
            if closeRequested {
                state = .stopping
            } else {
                state = .stopped
                note = "interrupt_cleared"
            }

        case (.interrupted, .stopRequested):
            state = .stopping
            note = "stop_while_interrupted"

        case (.interrupted, .closeRequested):
            closeRequested = true
            state = .stopping

        case (.interrupted, .startRequested):
            note = "start_while_interrupted"

        case (.interrupted, .runtimeError):
            note = "runtime_error_while_inactive"

        case (.failed, .closeRequested):
            closeRequested = true
            state = .stopped
            note = "close_from_failed"

        case (.failed, .stopRequested):
            note = "stop_while_failed"

        case (.failed, .startRequested):
            accepted = false
            note = "start_while_failed"

        case (.failed, .interruptionBegan), (.failed, .interruptionEnded):
            note = "interrupt_while_failed"

        case (.failed, .runtimeError):
            note = "runtime_error_while_inactive"

        default:
            if matchesIdempotentNoOp(event) {
                note = "noop"
            } else {
                accepted = false
                note = "invalid_transition"
            }
        }

        if case .authorizationDenied(let reason) = event, accepted {
            failureReason = reason
        }

        return ProductCameraLifecycleOutcome(
            accepted: accepted,
            from: from,
            to: state,
            closeDeferred: closeDeferred,
            note: note
        )
    }

    private mutating func fail(_ reason: String) {
        failureReason = reason
        captureInFlight = false
        state = .failed
    }

    private mutating func reset() {
        state = .idle
        closeRequested = false
        captureInFlight = false
        interruptionReason = nil
        failureReason = nil
    }

    private func matchesIdempotentNoOp(_ event: ProductCameraLifecycleEvent) -> Bool {
        switch (state, event) {
        case (.stopped, .stopRequested),
             (.stopped, .stopSucceeded),
             (.idle, .stopRequested),
             (.idle, .stopSucceeded),
             (.ready, .configureBegin),
             (.ready, .configureSucceeded):
            return true
        default:
            return false
        }
    }
}
#endif
