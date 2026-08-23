import Foundation
import ImageIO
import UIKit

/// Explicit roles in PSP's image lineage — source/master vs proxy vs derived renders.
enum ImageAssetPipeline {
    enum Role: String, Codable, CaseIterable, Sendable {
        case sourceMaster
        case processingOriginal
        case analysisProxy
        case previewRender
        case exportRender
    }

    /// Persisted resolution metadata for one queue item (nil on legacy sessions).
    struct Profile: Codable, Equatable, Sendable {
        var sourceMasterPixelWidth: Int?
        var sourceMasterPixelHeight: Int?
        var processingOriginalPixelWidth: Int
        var processingOriginalPixelHeight: Int
        var previewRenderPixelWidth: Int
        var previewRenderPixelHeight: Int
        var hasSourceMasterFile: Bool

        var isLegacyProcessingOnly: Bool {
            !hasSourceMasterFile && sourceMasterPixelWidth == nil
        }
    }

    /// Import/capture payload: processing bitmap plus optional encoded source bytes.
    struct CatalogImportPayload: Sendable {
        let processingImage: UIImage
        let sourceMasterData: Data?

        init(processingImage: UIImage, sourceMasterData: Data? = nil) {
            self.processingImage = processingImage
            self.sourceMasterData = sourceMasterData
        }
    }

    static func pixelDimensions(of image: UIImage) -> (width: Int, height: Int) {
        if let cg = image.cgImage {
            return (cg.width, cg.height)
        }
        return (Int(image.size.width * image.scale), Int(image.size.height * image.scale))
    }

    static func pixelDimensions(from data: Data) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let h = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              w > 0, h > 0 else { return nil }
        return (w, h)
    }

    static func shouldPreserveSourceMaster(source: UIImage, processingOriginal: UIImage) -> Bool {
        let s = pixelDimensions(of: source)
        return shouldPreserveSourceMaster(
            sourceWidth: s.width,
            sourceHeight: s.height,
            processingOriginal: processingOriginal
        )
    }

    static func shouldPreserveSourceMaster(
        sourceWidth: Int,
        sourceHeight: Int,
        processingOriginal: UIImage
    ) -> Bool {
        let p = pixelDimensions(of: processingOriginal)
        return max(sourceWidth, sourceHeight) > max(p.width, p.height) + 1
    }

    static func makeProfile(
        sourceMaster: UIImage?,
        processingOriginal: UIImage,
        previewRender: UIImage,
        storesSourceMasterFile: Bool
    ) -> Profile {
        let src = sourceMaster.map { pixelDimensions(of: $0) }
        let proc = pixelDimensions(of: processingOriginal)
        let preview = pixelDimensions(of: previewRender)
        return Profile(
            sourceMasterPixelWidth: src?.width,
            sourceMasterPixelHeight: src?.height,
            processingOriginalPixelWidth: proc.width,
            processingOriginalPixelHeight: proc.height,
            previewRenderPixelWidth: preview.width,
            previewRenderPixelHeight: preview.height,
            hasSourceMasterFile: storesSourceMasterFile
        )
    }

    static func resolvedSourceMasterData(
        sourceMasterImage: UIImage?,
        sourceMasterData: Data?,
        processingOriginal: UIImage
    ) -> (data: Data?, profileSource: UIImage?) {
        if let data = sourceMasterData,
           let dims = pixelDimensions(from: data),
           shouldPreserveSourceMaster(
               sourceWidth: dims.width,
               sourceHeight: dims.height,
               processingOriginal: processingOriginal
           ) {
            return (data, nil)
        }
        if let image = sourceMasterImage,
           shouldPreserveSourceMaster(source: image, processingOriginal: processingOriginal),
           let data = autoreleasepool(invoking: {
               image.jpegDataForOpaqueExport(compressionQuality: 0.98)
           }) {
            return (data, image)
        }
        return (nil, sourceMasterImage)
    }

    static func formatDimensions(_ width: Int, _ height: Int) -> String {
        "\(width)×\(height)"
    }

    /// Fields that must survive non-destructive preview re-renders (Edit Apply, bulk reprocess, etc.).
    struct LineagePreservation: Sendable {
        let imagePipelineProfile: ImagePipelineProfile?
        let uncompressedOriginalImage: UIImage
        let hasCommittedRasterPreview: Bool
        let hasDefringeSharpenApplied: Bool

        static func forReprocess(of product: CapturedProduct, previewRender: UIImage) -> LineagePreservation {
            LineagePreservation(
                imagePipelineProfile: profilePreservingLineage(
                    existing: product.imagePipelineProfile,
                    previewRender: previewRender,
                    productID: product.id
                ),
                uncompressedOriginalImage: product.uncompressedOriginalImage,
                hasCommittedRasterPreview: product.hasCommittedRasterPreview,
                hasDefringeSharpenApplied: product.hasDefringeSharpenApplied
            )
        }
    }

    /// Updates preview dimensions while keeping source/processing bindings intact.
    static func profilePreservingLineage(
        existing: ImagePipelineProfile?,
        previewRender: UIImage,
        productID: UUID
    ) -> ImagePipelineProfile? {
        if var profile = existing {
            let preview = pixelDimensions(of: previewRender)
            profile.previewRenderPixelWidth = preview.width
            profile.previewRenderPixelHeight = preview.height
            syncSourceMasterBinding(&profile, productID: productID)
            return profile
        }
        return inferredProfileFromDisk(productID: productID, previewRender: previewRender)
    }

    /// Repairs in-memory or manifest lineage from on-disk orig/proc/source assets.
    static func repairedProfile(for product: CapturedProduct) -> ImagePipelineProfile? {
        let productID = product.id
        if var profile = product.imagePipelineProfile {
            syncSourceMasterBinding(&profile, productID: productID)
            if profile.processingOriginalPixelWidth <= 0 || profile.processingOriginalPixelHeight <= 0,
               let size = SessionDiskStore.originalPixelSize(for: productID) {
                profile.processingOriginalPixelWidth = Int(size.width)
                profile.processingOriginalPixelHeight = Int(size.height)
            }
            return profile
        }
        return inferredProfileFromDisk(productID: productID, previewRender: product.image)
    }

    static func resolvedProfileOnLoad(
        productID: UUID,
        manifestProfile: ImagePipelineProfile?
    ) -> ImagePipelineProfile? {
        if var profile = manifestProfile {
            syncSourceMasterBinding(&profile, productID: productID)
            return profile
        }
        return inferredProfileFromDisk(productID: productID, previewRender: nil)
    }

    static func inferredProfileFromDisk(productID: UUID, previewRender: UIImage?) -> ImagePipelineProfile? {
        guard let procSize = SessionDiskStore.originalPixelSize(for: productID) else { return nil }
        let previewDims: (width: Int, height: Int)
        if let previewRender {
            previewDims = pixelDimensions(of: previewRender)
        } else if let procPreview = SessionDiskStore.processedPixelSize(for: productID) {
            previewDims = (Int(procPreview.width), Int(procPreview.height))
        } else {
            previewDims = (1200, 1200)
        }
        var sourceWidth: Int?
        var sourceHeight: Int?
        var hasSourceMasterFile = false
        if SessionDiskStore.sourceMasterFileURL(for: productID) != nil {
            hasSourceMasterFile = true
            if let sourceSize = SessionDiskStore.sourceMasterPixelSize(for: productID) {
                sourceWidth = Int(sourceSize.width)
                sourceHeight = Int(sourceSize.height)
            }
        }
        return ImagePipelineProfile(
            sourceMasterPixelWidth: sourceWidth,
            sourceMasterPixelHeight: sourceHeight,
            processingOriginalPixelWidth: Int(procSize.width),
            processingOriginalPixelHeight: Int(procSize.height),
            previewRenderPixelWidth: previewDims.width,
            previewRenderPixelHeight: previewDims.height,
            hasSourceMasterFile: hasSourceMasterFile
        )
    }

    static func syncSourceMasterBinding(_ profile: inout ImagePipelineProfile, productID: UUID) {
        guard SessionDiskStore.sourceMasterFileURL(for: productID) != nil else { return }
        profile.hasSourceMasterFile = true
        if profile.sourceMasterPixelWidth == nil || profile.sourceMasterPixelHeight == nil,
           let size = SessionDiskStore.sourceMasterPixelSize(for: productID) {
            profile.sourceMasterPixelWidth = Int(size.width)
            profile.sourceMasterPixelHeight = Int(size.height)
        }
    }
}

typealias ImagePipelineProfile = ImageAssetPipeline.Profile
