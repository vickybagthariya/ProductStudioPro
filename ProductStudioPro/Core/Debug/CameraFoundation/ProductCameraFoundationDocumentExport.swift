#if DEBUG
import UIKit

enum ProductCameraFoundationExportError: Error, Equatable {
    case overlapping
    case missingHost
    case unreadable
    case cancelled
    case osStatus(domain: String, code: Int, message: String)

    var telemetry: String {
        switch self {
        case .overlapping:
            return "stage=present domain=ProductCameraFoundationExportError code=overlapping message=Save already in progress."
        case .missingHost:
            return "stage=present domain=ProductCameraFoundationExportError code=missingHost message=No presenter."
        case .unreadable:
            return "stage=stage domain=ProductCameraFoundationExportError code=unreadable message=Staged ZIP is not readable."
        case .cancelled:
            return "stage=picker domain=ProductCameraFoundationExportError code=cancelled message=cancelled"
        case .osStatus(let domain, let code, let message):
            return "stage=picker domain=\(domain) code=\(code) message=\(message)"
        }
    }
}

/// UIKit document picker presenter. Retains the picker until the delegate callback.
@MainActor
final class ProductCameraFoundationExportPresenter: NSObject, UIDocumentPickerDelegate {
    private(set) var isPresenting = false
    private var picker: UIDocumentPickerViewController?
    private var completion: ((Result<[URL], ProductCameraFoundationExportError>) -> Void)?

    func present(
        url: URL,
        from host: UIViewController,
        completion: @escaping (Result<[URL], ProductCameraFoundationExportError>) -> Void
    ) {
        if isPresenting {
            completion(.failure(.overlapping))
            return
        }
        guard FileManager.default.fileExists(atPath: url.path),
              FileManager.default.isReadableFile(atPath: url.path) else {
            completion(.failure(.unreadable))
            return
        }
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        picker.delegate = self
        picker.shouldShowFileExtensions = true
        picker.allowsMultipleSelection = false
        self.picker = picker
        self.completion = completion
        isPresenting = true
        Self.topmostViewController(from: host).present(picker, animated: true) {
            ProductCameraFoundationTelemetry.logExport("DOCUMENT_PICKER_PRESENTED")
        }
    }

    func dismissIfNeeded() {
        picker?.dismiss(animated: false)
        finish(.failure(.cancelled))
    }

    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        finish(.success(urls))
    }

    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        finish(.failure(.cancelled))
    }

    func completeForTests(_ result: Result<[URL], ProductCameraFoundationExportError>) {
        finish(result)
    }

    private func finish(_ result: Result<[URL], ProductCameraFoundationExportError>) {
        guard isPresenting else { return }
        isPresenting = false
        picker = nil
        let callback = completion
        completion = nil
        callback?(result)
    }

    static func topmostViewController(from base: UIViewController) -> UIViewController {
        let root = base.view.window?.rootViewController ?? base
        var current = root
        while let presented = current.presentedViewController {
            current = presented
        }
        if let nav = current as? UINavigationController, let visible = nav.visibleViewController {
            current = visible
        } else if let tab = current as? UITabBarController, let selected = tab.selectedViewController {
            current = selected
        }
        return current
    }
}
#endif
