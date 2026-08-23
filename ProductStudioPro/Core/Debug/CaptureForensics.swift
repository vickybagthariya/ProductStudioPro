#if DEBUG
import ImageIO
import UniformTypeIdentifiers
import UIKit

/// DEBUG-only capture quality lineage: Stage A (picker) → B (3072 cap) → C (final).
/// Disk-backed; not part of production persistence.
enum CaptureForensics {
    enum Stage: String, CaseIterable, Identifiable {
        case aCameraOriginal = "A"
        case bImportCap = "B"
        case cFinal = "C"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .aCameraOriginal: return "A — Picker Original"
            case .bImportCap: return "B — Import Cap"
            case .cFinal: return "C — Final PSP"
            }
        }

        var shortTitle: String {
            switch self {
            case .aCameraOriginal: return "A Original"
            case .bImportCap: return "B Import"
            case .cFinal: return "C Final"
            }
        }

        fileprivate var fileName: String {
            switch self {
            case .aCameraOriginal: return "stage_a.png"
            case .bImportCap: return "stage_b.png"
            case .cFinal: return "stage_c.png"
            }
        }
    }

    struct StageMeta: Codable, Equatable {
        var pixelWidth: Int
        var pixelHeight: Int
        var orientationRaw: Int
        var scale: CGFloat
        var byteCount: Int?
        var colorSpaceName: String?
        var resizedFromPrevious: Bool?
        var note: String?
    }

    struct BundleMeta: Codable, Equatable {
        var captureID: UUID
        var productID: UUID?
        var createdAt: Date
        var stageA: StageMeta?
        var stageB: StageMeta?
        var stageC: StageMeta?
    }

    struct Pack {
        let meta: BundleMeta
        let directory: URL

        func meta(for stage: Stage) -> StageMeta? {
            switch stage {
            case .aCameraOriginal: return meta.stageA
            case .bImportCap: return meta.stageB
            case .cFinal: return meta.stageC
            }
        }

        func fileURL(for stage: Stage) -> URL {
            directory.appendingPathComponent(stage.fileName)
        }

        var hasAnyStage: Bool {
            meta.stageA != nil || meta.stageB != nil || meta.stageC != nil
        }
    }

    private static let maxBundles = 6
    private static let rootFolderName = "CaptureQualityForensics"
    private static let metaFileName = "meta.json"
    private static var pendingCaptureID: UUID?
    private static let ioQueue = DispatchQueue(label: "com.productstudiopro.capture-forensics", qos: .utility)

    // MARK: - Public record API

    /// Call immediately when the product camera returns its original still.
    @discardableResult
    static func recordPickerOriginal(_ image: UIImage, source: String) -> UUID {
        let id = UUID()
        pendingCaptureID = id
        let dims = pixelDims(image)
        NSLog(
            "[CaptureQuality] id=%@ STAGE_A_CAMERA_ORIGINAL %dx%d orientation=%d scale=%.2f source=%@",
            id.uuidString,
            dims.w,
            dims.h,
            image.imageOrientation.rawValue,
            image.scale,
            source
        )
        ioQueue.async {
            prepareBundleDirectory(id)
            let meta = writeStage(.aCameraOriginal, image: image, captureID: id, note: source, resized: nil)
            updateBundle(id) { bundle in
                bundle.stageA = meta
            }
            pruneOldBundles()
        }
        // Keep prior PICKER_ORIGINAL log for continuity with Phase 1.
        NSLog(
            "[CaptureForensics] PICKER_ORIGINAL source=%@ pixel=%dx%d size=%.0fx%.0f scale=%.1f orientation=%d",
            source,
            dims.w,
            dims.h,
            image.size.width,
            image.size.height,
            image.scale,
            image.imageOrientation.rawValue
        )
        return id
    }

    /// Call with the real post-cap image (not a later recreation).
    static func recordAfterImportCap(
        before: UIImage,
        after: UIImage,
        maxLongEdge: CGFloat,
        source: String
    ) {
        let id = pendingCaptureID ?? {
            let created = UUID()
            pendingCaptureID = created
            NSLog("[CaptureQuality] id=%@ WARN_NO_PENDING_A — started bundle at IMPORT_CAP", created.uuidString)
            return created
        }()
        let b = pixelDims(before)
        let a = pixelDims(after)
        let reduced = b.w != a.w || b.h != a.h
        NSLog(
            "[CaptureQuality] id=%@ STAGE_B_IMPORT_CAP %dx%d (before %dx%d) maxLongEdge=%.0f reduced=%@ source=%@",
            id.uuidString,
            a.w,
            a.h,
            b.w,
            b.h,
            maxLongEdge,
            reduced ? "YES" : "NO",
            source
        )
        NSLog(
            "[CaptureForensics] IMPORT_CAP source=%@ before=%dx%d after=%dx%d maxLongEdge=%.0f reduced=%@",
            source,
            b.w,
            b.h,
            a.w,
            a.h,
            maxLongEdge,
            reduced ? "YES" : "NO"
        )
        ioQueue.async {
            prepareBundleDirectory(id)
            let meta = writeStage(
                .bImportCap,
                image: after,
                captureID: id,
                note: "\(source); maxLongEdge=\(Int(maxLongEdge))",
                resized: reduced
            )
            updateBundle(id) { bundle in
                bundle.stageB = meta
            }
        }
    }

    /// If Stage B is missing but we still have a pending capture (e.g. Replace path), derive B with the production cap.
    static func ensureImportCapStage(from image: UIImage, source: String) {
        guard let id = pendingCaptureID else { return }
        let pack = loadPack(captureID: id)
        if pack?.meta.stageB != nil { return }
        let capped = ImageProcessor.downsampleIfNeededForImportPipeline(
            image,
            maxLongEdgePixels: ImageProcessingLimits.cameraOriginalMaxLongEdge
        )
        recordAfterImportCap(
            before: image,
            after: capped,
            maxLongEdge: ImageProcessingLimits.cameraOriginalMaxLongEdge,
            source: source
        )
    }

    /// Bind pending capture to a queued product and snapshot Stage C (production final pixels).
    @discardableResult
    static func bindProduct(_ productID: UUID, finalImage: UIImage, source: String) -> UUID? {
        guard let id = pendingCaptureID else {
            NSLog("[CaptureQuality] WARN_NO_PENDING bind product=%@ source=%@", productID.uuidString, source)
            return nil
        }
        let dims = pixelDims(finalImage)
        NSLog(
            "[CaptureQuality] id=%@ STAGE_C_FINAL %dx%d product=%@ source=%@",
            id.uuidString,
            dims.w,
            dims.h,
            productID.uuidString,
            source
        )
        let captureID = id
        pendingCaptureID = nil
        ioQueue.async {
            prepareBundleDirectory(captureID)
            let meta = writeStage(.cFinal, image: finalImage, captureID: captureID, note: source, resized: nil)
            updateBundle(captureID) { bundle in
                bundle.productID = productID
                bundle.stageC = meta
            }
            // Index by product for Preview lookup.
            writeProductIndex(productID: productID, captureID: captureID)
        }
        return captureID
    }

    // MARK: - Lookup / load

    static func pack(forProductID productID: UUID) -> Pack? {
        if let captureID = readProductIndex(productID) {
            return loadPack(captureID: captureID)
        }
        // Fallback: scan recent bundles.
        return recentPacks().first(where: { $0.meta.productID == productID })
    }

    static func captureID(forProductID productID: UUID) -> UUID? {
        readProductIndex(productID)
    }

    static func bundleDirectoryURL(for captureID: UUID) -> URL {
        bundleDirectory(captureID)
    }

    static func loadStageImage(_ stage: Stage, pack: Pack) -> UIImage? {
        let url = pack.fileURL(for: stage)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard let data = try? Data(contentsOf: url),
              let cg = cgImage(fromPNGData: data) else { return nil }
        let orientation: UIImage.Orientation
        if let raw = pack.meta(for: stage)?.orientationRaw,
           let o = UIImage.Orientation(rawValue: raw) {
            orientation = o
        } else {
            orientation = .up
        }
        return UIImage(cgImage: cg, scale: 1, orientation: orientation)
    }

    static func recentPacks() -> [Pack] {
        let root = rootDirectory()
        guard let dirs = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }
        return dirs.compactMap { dir -> Pack? in
            guard let id = UUID(uuidString: dir.lastPathComponent) else { return nil }
            return loadPack(captureID: id)
        }
        .sorted { $0.meta.createdAt > $1.meta.createdAt }
    }

    // MARK: - Disk helpers

    private static func rootDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory())
        let url = base.appendingPathComponent(rootFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func bundleDirectory(_ id: UUID) -> URL {
        rootDirectory().appendingPathComponent(id.uuidString, isDirectory: true)
    }

    private static func prepareBundleDirectory(_ id: UUID) {
        let dir = bundleDirectory(id)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let metaURL = dir.appendingPathComponent(metaFileName)
        if !FileManager.default.fileExists(atPath: metaURL.path) {
            let bundle = BundleMeta(captureID: id, productID: nil, createdAt: Date(), stageA: nil, stageB: nil, stageC: nil)
            if let data = try? JSONEncoder().encode(bundle) {
                try? data.write(to: metaURL, options: .atomic)
            }
        }
    }

    private static func loadPack(captureID: UUID) -> Pack? {
        let dir = bundleDirectory(captureID)
        let metaURL = dir.appendingPathComponent(metaFileName)
        guard let data = try? Data(contentsOf: metaURL),
              let meta = try? JSONDecoder().decode(BundleMeta.self, from: data) else { return nil }
        return Pack(meta: meta, directory: dir)
    }

    private static func updateBundle(_ id: UUID, mutate: (inout BundleMeta) -> Void) {
        let dir = bundleDirectory(id)
        let metaURL = dir.appendingPathComponent(metaFileName)
        var bundle = (try? Data(contentsOf: metaURL)).flatMap { try? JSONDecoder().decode(BundleMeta.self, from: $0) }
            ?? BundleMeta(captureID: id, productID: nil, createdAt: Date(), stageA: nil, stageB: nil, stageC: nil)
        mutate(&bundle)
        if let data = try? JSONEncoder().encode(bundle) {
            try? data.write(to: metaURL, options: .atomic)
        }
    }

    private static func writeProductIndex(productID: UUID, captureID: UUID) {
        let url = rootDirectory().appendingPathComponent("product_index.json")
        var map: [String: String] = [:]
        if let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([String: String].self, from: data) {
            map = decoded
        }
        map[productID.uuidString] = captureID.uuidString
        // Keep index bounded.
        if map.count > maxBundles * 3 {
            let keepIDs = Set(recentPacks().prefix(maxBundles).map(\.meta.captureID.uuidString))
            map = map.filter { keepIDs.contains($0.value) }
        }
        if let data = try? JSONEncoder().encode(map) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func readProductIndex(_ productID: UUID) -> UUID? {
        let url = rootDirectory().appendingPathComponent("product_index.json")
        guard let data = try? Data(contentsOf: url),
              let map = try? JSONDecoder().decode([String: String].self, from: data),
              let raw = map[productID.uuidString] else { return nil }
        return UUID(uuidString: raw)
    }

    private static func pruneOldBundles() {
        let packs = recentPacks()
        guard packs.count > maxBundles else { return }
        for pack in packs.suffix(from: maxBundles) {
            try? FileManager.default.removeItem(at: pack.directory)
        }
    }

    @discardableResult
    private static func writeStage(
        _ stage: Stage,
        image: UIImage,
        captureID: UUID,
        note: String?,
        resized: Bool?
    ) -> StageMeta {
        let url = bundleDirectory(captureID).appendingPathComponent(stage.fileName)
        let dims = pixelDims(image)
        var byteCount: Int?
        if let cg = image.cgImage {
            byteCount = writePNG(cgImage: cg, to: url)
        } else if let data = image.pngData() {
            try? data.write(to: url, options: .atomic)
            byteCount = data.count
        }
        let cs = image.cgImage?.colorSpace.flatMap { $0.name }
        return StageMeta(
            pixelWidth: dims.w,
            pixelHeight: dims.h,
            orientationRaw: image.imageOrientation.rawValue,
            scale: image.scale,
            byteCount: byteCount,
            colorSpaceName: cs.map { String(describing: $0) },
            resizedFromPrevious: resized,
            note: note
        )
    }

    private static func writePNG(cgImage: CGImage, to url: URL) -> Int? {
        try? FileManager.default.removeItem(at: url)
        guard let dest = CGImageDestinationCreateWithURL(
            url as CFURL,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.intValue
    }

    private static func cgImage(fromPNGData data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    private static func pixelDims(_ image: UIImage) -> (w: Int, h: Int) {
        if let cg = image.cgImage { return (cg.width, cg.height) }
        return (Int(image.size.width * image.scale), Int(image.size.height * image.scale))
    }

    struct PipelineAssetSummaryLine: Identifiable {
        var id: String { role }
        let role: String
        let dimensions: String
        let storage: String
    }

    /// DEBUG asset-role summary aligned with the high-resolution master pipeline.
    static func pipelineAssetSummary(for product: CapturedProduct) -> [PipelineAssetSummaryLine] {
        var lines: [PipelineAssetSummaryLine] = []
        if let profile = product.imagePipelineProfile {
            if profile.hasSourceMasterFile {
                let w = profile.sourceMasterPixelWidth ?? Int(SessionDiskStore.sourceMasterPixelSize(for: product.id)?.width ?? 0)
                let h = profile.sourceMasterPixelHeight ?? Int(SessionDiskStore.sourceMasterPixelSize(for: product.id)?.height ?? 0)
                lines.append(PipelineAssetSummaryLine(
                    role: "SOURCE",
                    dimensions: ImageAssetPipeline.formatDimensions(max(w, 1), max(h, 1)),
                    storage: "source_*.jpg (disk)"
                ))
            } else if let w = profile.sourceMasterPixelWidth, let h = profile.sourceMasterPixelHeight {
                lines.append(PipelineAssetSummaryLine(
                    role: "SOURCE",
                    dimensions: ImageAssetPipeline.formatDimensions(w, h),
                    storage: "not persisted"
                ))
            }
            lines.append(PipelineAssetSummaryLine(
                role: "PROCESSING",
                dimensions: ImageAssetPipeline.formatDimensions(
                    profile.processingOriginalPixelWidth,
                    profile.processingOriginalPixelHeight
                ),
                storage: "orig_*.png (disk)"
            ))
            lines.append(PipelineAssetSummaryLine(
                role: "PREVIEW",
                dimensions: ImageAssetPipeline.formatDimensions(
                    profile.previewRenderPixelWidth,
                    profile.previewRenderPixelHeight
                ),
                storage: "proc_*.jpg (disk)"
            ))
            lines.append(PipelineAssetSummaryLine(
                role: "EXPORT",
                dimensions: "via ExportRenderEngine",
                storage: "HIGH_RES_SOURCE or LEGACY fallback"
            ))
        } else {
            let proc = QueueImageResolver.sourcePixelSize(for: product)
            lines.append(PipelineAssetSummaryLine(
                role: "LEGACY",
                dimensions: "\(Int(proc.width))×\(Int(proc.height))",
                storage: "orig_/proc_ only"
            ))
        }
        return lines
    }
}
#endif
