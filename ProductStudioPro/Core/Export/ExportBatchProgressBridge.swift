import Foundation

@MainActor
final class ExportBatchProgressBridge: @unchecked Sendable {
    private weak var controller: ExportProgressController?

    init(controller: ExportProgressController) {
        self.controller = controller
    }

    func itemStarted(index: Int) async {
        await MainActor.run {
            controller?.recordItemStarted(index: index)
        }
    }

    func itemFinished(index: Int, bytes: Int, duration: TimeInterval, path: String?) async {
        await MainActor.run {
            controller?.recordItemFinished(bytes: bytes, duration: duration, path: path)
        }
    }

    func beginPackaging(_ message: String) async {
        await MainActor.run {
            controller?.beginPackaging(message)
        }
    }

    func addPackagedBytes(_ bytes: Int) async {
        await MainActor.run {
            controller?.addPackagedBytes(bytes)
        }
    }
}
