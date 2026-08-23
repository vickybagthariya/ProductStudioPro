#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCaptureSessionCoordinatorTests: XCTestCase {

    func testCloseDuringInitialConfigurationWaitsForCommit() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin(reason: "initial")
        sequencer.requestClose()
        XCTAssertFalse(sequencer.operations.contains(.stopRunning))
        XCTAssertFalse(sequencer.operations.contains(.detachPreview))
        sequencer.configurationDidCommit(reason: "initial")
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
        XCTAssertTrue(containsStopInsideConfiguration(sequencer.operations) == false)
    }

    func testCloseWhilePreparedSettingsPending() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin()
        sequencer.configurationDidCommit()
        sequencer.prepareDidBegin()
        sequencer.requestClose()
        XCTAssertFalse(sequencer.operations.contains(.stopRunning))
        sequencer.prepareDidEnd()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testCloseImmediatelyAfterRunning() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin()
        sequencer.configurationDidCommit()
        sequencer.prepareDidBegin()
        sequencer.prepareDidEnd()
        sequencer.requestClose()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testCloseAfterCaptureDelegateFinishes() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.captureInFlight = true
        sequencer.requestClose()
        XCTAssertFalse(sequencer.operations.contains(.stopRunning))
        sequencer.captureDidFinish()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testReopenCaptureAndCloseAgain() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin()
        sequencer.configurationDidCommit()
        sequencer.requestClose()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
        sequencer.resetForReopen()
        sequencer.configurationDidBegin(reason: "initial")
        sequencer.configurationDidCommit(reason: "initial")
        sequencer.prepareDidBegin()
        sequencer.prepareDidEnd()
        sequencer.captureInFlight = true
        sequencer.captureDidFinish()
        sequencer.requestClose()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testDuplicateConfigureIsRejected() {
        let coordinator = ProductCaptureSessionCoordinator()
        var bodies = 0
        coordinator.performConfiguration(reason: "initial") {
            bodies += 1
            coordinator.performConfiguration(reason: "nested") {
                bodies += 1
            }
        }
        XCTAssertEqual(bodies, 1)
        XCTAssertEqual(coordinator.lastInvariant, "nested_configuration")
        XCTAssertEqual(coordinator.configurationDepth, 0)
        XCTAssertTrue(coordinator.stopNeverInterleavesConfiguration())
    }

    func testMediaServicesResetThenImmediateClose() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin(reason: "reset")
        sequencer.requestClose()
        XCTAssertFalse(sequencer.operations.contains(.stopRunning))
        sequencer.configurationDidCommit(reason: "reset")
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testBackgroundForegroundRecoveryThenClose() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.configurationDidBegin()
        sequencer.configurationDidCommit()
        sequencer.prepareDidBegin()
        sequencer.prepareDidEnd()
        sequencer.requestClose()
        XCTAssertEqual(closeTail(of: sequencer.operations), [.detachPreview, .stopRunning])
    }

    func testConfigurationEarlyReturnStillCommits() {
        let coordinator = ProductCaptureSessionCoordinator()
        coordinator.performConfiguration(reason: "initial") {
            return
        }
        XCTAssertEqual(coordinator.configurationDepth, 0)
        XCTAssertEqual(
            coordinator.operations,
            [.beginConfiguration("initial"), .commitConfiguration("initial")]
        )
        coordinator.performConfiguration(reason: "reset") {
            // simulate failed camera lookup
        }
        XCTAssertEqual(coordinator.configurationDepth, 0)
        XCTAssertTrue(coordinator.stopNeverInterleavesConfiguration())
    }

    func testPreviewDetachesOnceBeforeStop() {
        var sequencer = ProductCaptureCloseSequencer()
        sequencer.requestClose()
        sequencer.requestClose()
        let detaches = sequencer.operations.filter { $0 == .detachPreview }
        let stops = sequencer.operations.filter { $0 == .stopRunning }
        XCTAssertEqual(detaches.count, 1)
        XCTAssertEqual(stops.count, 1)
        XCTAssertEqual(sequencer.operations, [.detachPreview, .stopRunning])
    }

    func testStopNeverAppearsBetweenBeginAndCommit() {
        let coordinator = ProductCaptureSessionCoordinator()
        coordinator.performConfiguration(reason: "initial") {}
        coordinator.startRunning()
        coordinator.recordDetachPreview()
        coordinator.stopRunning()
        XCTAssertTrue(coordinator.stopNeverInterleavesConfiguration())
        XCTAssertEqual(
            coordinator.operations,
            [
                .beginConfiguration("initial"),
                .commitConfiguration("initial"),
                .startRunning,
                .detachPreview,
                .stopRunning
            ]
        )
    }

    func testCoordinatorRefusesStopDuringOpenTransaction() {
        let coordinator = ProductCaptureSessionCoordinator()
        coordinator.performConfiguration(reason: "initial") {
            coordinator.stopRunning()
        }
        XCTAssertEqual(coordinator.lastInvariant, "stop_during_configuration")
        XCTAssertFalse(coordinator.operations.contains(.stopRunning))
        XCTAssertEqual(coordinator.configurationDepth, 0)
    }

    private func closeTail(of operations: [ProductCaptureSessionOp]) -> [ProductCaptureSessionOp] {
        guard
            let detach = operations.lastIndex(of: .detachPreview),
            detach + 1 < operations.count
        else { return [] }
        return Array(operations[detach...])
    }

    private func containsStopInsideConfiguration(_ operations: [ProductCaptureSessionOp]) -> Bool {
        var open = false
        for op in operations {
            switch op {
            case .beginConfiguration: open = true
            case .commitConfiguration: open = false
            case .stopRunning where open: return true
            default: break
            }
        }
        return false
    }
}
#endif
