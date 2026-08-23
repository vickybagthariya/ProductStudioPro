#if DEBUG
import Foundation
import UIKit

/// Compact DEBUG lineage telemetry for source-master / processing-original / mask-input survival.
enum HighResLineage {
    enum Boundary: String {
        case captureBound = "CAPTURE_BOUND"
        case queueInsert = "QUEUE_INSERT"
        case reprocessBegin = "REPROCESS_BEGIN"
        case reprocessEnd = "REPROCESS_END"
        case snapshotWrite = "SNAPSHOT_WRITE"
        case snapshotLoad = "SNAPSHOT_LOAD"
        case previewOpen = "PREVIEW_OPEN"
        case exportResolve = "EXPORT_RESOLVE"
    }

    static func log(_ boundary: Boundary, product: CapturedProduct) {
        let short = String(product.id.uuidString.prefix(8))
        let source = sourceLine(for: product)
        let processing = processingLine(for: product)
        let mask = maskLine(for: product)
        let preview = previewLine(for: product)
        print(
            """
            [HighResLineage] \(boundary.rawValue) PRODUCT=\(short) \
            SOURCE=\(source.dims) path-present \(source.pathPresent ? "yes" : "no") \
            PROCESSING=\(processing.dims) path-present \(processing.pathPresent ? "yes" : "no") \
            MASK=\(mask.dims) path-present \(mask.pathPresent ? "yes" : "no") \
            PREVIEW=\(preview) \
            SOURCE_BINDING=\(source.binding) \
            MASK_BINDING=\(mask.binding)
            """
        )
    }

    static func logSnapshotWrite(productCount: Int, products: [CapturedProduct]) {
        guard !products.isEmpty else { return }
        print("[HighResLineage] SNAPSHOT_WRITE items=\(productCount)")
        for product in products {
            log(.snapshotWrite, product: product)
        }
    }

    private struct AssetLine {
        let dims: String
        let pathPresent: Bool
        let binding: String
    }

    private static func sourceLine(for product: CapturedProduct) -> AssetLine {
        let binding: String
        if product.imagePipelineProfile?.hasSourceMasterFile == true {
            binding = "manifest"
        } else if SessionDiskStore.sourceMasterFileURL(for: product.id) != nil {
            binding = "disk-only"
        } else {
            binding = "nil"
        }
        let dims: String
        if let size = QueueImageResolver.sourceMasterPixelSize(for: product) {
            dims = ImageAssetPipeline.formatDimensions(Int(size.width), Int(size.height))
        } else if let size = SessionDiskStore.sourceMasterPixelSize(for: product.id) {
            dims = ImageAssetPipeline.formatDimensions(Int(size.width), Int(size.height))
        } else {
            dims = "—"
        }
        return AssetLine(
            dims: dims,
            pathPresent: SessionDiskStore.sourceMasterFileURL(for: product.id) != nil,
            binding: binding
        )
    }

    private static func processingLine(for product: CapturedProduct) -> AssetLine {
        let size = QueueImageResolver.sourcePixelSize(for: product)
        let dims = ImageAssetPipeline.formatDimensions(
            Int(size.width.rounded()),
            Int(size.height.rounded())
        )
        return AssetLine(
            dims: dims,
            pathPresent: SessionDiskStore.originalImageFileURL(for: product.id) != nil,
            binding: SessionDiskStore.originalImageFileURL(for: product.id) != nil ? "orig_*.png" : "nil"
        )
    }

    private static func maskLine(for product: CapturedProduct) -> AssetLine {
        // Mask analysis input is the processing original — no separate mask artifact.
        let processing = processingLine(for: product)
        return AssetLine(
            dims: processing.dims,
            pathPresent: processing.pathPresent,
            binding: processing.pathPresent ? "orig_*.png" : "nil"
        )
    }

    private static func previewLine(for product: CapturedProduct) -> String {
        if let profile = product.imagePipelineProfile {
            return ImageAssetPipeline.formatDimensions(
                profile.previewRenderPixelWidth,
                profile.previewRenderPixelHeight
            )
        }
        let size = product.image.size
        return ImageAssetPipeline.formatDimensions(
            Int((size.width * product.image.scale).rounded()),
            Int((size.height * product.image.scale).rounded())
        )
    }
}
#endif
