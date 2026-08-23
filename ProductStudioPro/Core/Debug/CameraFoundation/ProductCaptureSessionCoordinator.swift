#if DEBUG
import AVFoundation
import Foundation

enum ProductCaptureSessionOp: Equatable {
    case beginConfiguration(String)
    case commitConfiguration(String)
    case startRunning
    case prepareBegin
    case prepareEnd
    case detachPreview
    case stopRunning
}

/// Serializes app-owned `AVCaptureSession` mutations and records ordering for tests.
final class ProductCaptureSessionCoordinator {
    private(set) var configurationDepth = 0
    private(set) var operations: [ProductCaptureSessionOp] = []
    private(set) var lastInvariant: String?
    private let session: AVCaptureSession?
    private let sessionQueue: DispatchQueue?

    init(session: AVCaptureSession? = nil, sessionQueue: DispatchQueue? = nil) {
        self.session = session
        self.sessionQueue = sessionQueue
    }

    func performConfiguration(reason: String, _ body: () -> Void) {
        if configurationDepth != 0 {
            lastInvariant = "nested_configuration"
            ProductCameraFoundationTelemetry.log(
                "CONFIG_TXN_BEGIN",
                "reason=\(reason) depth=\(configurationDepth) INVARIANT=nested_configuration thread=\(threadCategory())"
            )
            return
        }
        configurationDepth = 1
        operations.append(.beginConfiguration(reason))
        ProductCameraFoundationTelemetry.log(
            "CONFIG_TXN_BEGIN",
            "reason=\(reason) depth=1 thread=\(threadCategory())"
        )
        session?.beginConfiguration()
        defer {
            session?.commitConfiguration()
            configurationDepth = 0
            operations.append(.commitConfiguration(reason))
            ProductCameraFoundationTelemetry.log(
                "CONFIG_TXN_END",
                "reason=\(reason) depth=0 thread=\(threadCategory())"
            )
        }
        body()
    }

    func startRunning() {
        if configurationDepth != 0 {
            lastInvariant = "start_during_configuration"
            ProductCameraFoundationTelemetry.log(
                "SESSION_START_BEGIN",
                "INVARIANT=start_during_configuration configurationDepth=\(configurationDepth)"
            )
            return
        }
        operations.append(.startRunning)
        session?.startRunning()
    }

    func stopRunning() {
        if configurationDepth != 0 {
            lastInvariant = "stop_during_configuration"
            ProductCameraFoundationTelemetry.log(
                "SESSION_STOP_BEGIN",
                "INVARIANT=stop_during_configuration configurationDepth=\(configurationDepth) thread=\(threadCategory())"
            )
            return
        }
        operations.append(.stopRunning)
        ProductCameraFoundationTelemetry.log(
            "SESSION_STOP_BEGIN",
            "thread=\(threadCategory()) configurationDepth=0"
        )
        session?.stopRunning()
    }

    func recordPrepareBegin() {
        operations.append(.prepareBegin)
    }

    func recordPrepareEnd() {
        operations.append(.prepareEnd)
    }

    func recordDetachPreview() {
        operations.append(.detachPreview)
    }

    var startCount: Int { operations.filter { $0 == .startRunning }.count }
    var stopCount: Int { operations.filter { $0 == .stopRunning }.count }

    func stopNeverInterleavesConfiguration() -> Bool {
        var open = false
        for op in operations {
            switch op {
            case .beginConfiguration:
                if open { return false }
                open = true
            case .commitConfiguration:
                if !open { return false }
                open = false
            case .stopRunning, .startRunning:
                if open { return false }
            default:
                break
            }
        }
        return !open
    }

    private func threadCategory() -> String {
        ProductCameraFoundationTelemetry.threadCategory(sessionQueue: sessionQueue)
    }
}

/// Pure close-ordering helper. Stop is never emitted while configure/prepare/capture is open.
struct ProductCaptureCloseSequencer {
    var preparePending = false
    var captureInFlight = false
    var configurationDepth = 0
    var closeRequested = false
    private(set) var operations: [ProductCaptureSessionOp] = []
    private var didDetach = false
    private var didStop = false

    mutating func requestClose() {
        closeRequested = true
        pump()
    }

    mutating func configurationDidBegin(reason: String = "initial") {
        configurationDepth = 1
        operations.append(.beginConfiguration(reason))
    }

    mutating func configurationDidCommit(reason: String = "initial") {
        configurationDepth = 0
        operations.append(.commitConfiguration(reason))
        pump()
    }

    mutating func prepareDidBegin() {
        preparePending = true
        operations.append(.prepareBegin)
    }

    mutating func prepareDidEnd() {
        preparePending = false
        operations.append(.prepareEnd)
        pump()
    }

    mutating func captureDidFinish() {
        captureInFlight = false
        pump()
    }

    mutating func resetForReopen() {
        closeRequested = false
        didDetach = false
        didStop = false
        preparePending = false
        captureInFlight = false
        configurationDepth = 0
    }

    private mutating func pump() {
        guard closeRequested else { return }
        guard !captureInFlight, !preparePending, configurationDepth == 0 else { return }
        if !didDetach {
            didDetach = true
            operations.append(.detachPreview)
        }
        if !didStop {
            didStop = true
            operations.append(.stopRunning)
        }
    }
}
#endif
