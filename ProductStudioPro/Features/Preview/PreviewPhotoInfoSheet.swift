import ImageIO
import SwiftUI
import UIKit

// MARK: - Photos-style preview info (ⓘ)

struct PreviewPhotoInfoSheet: View {
    let product: CapturedProduct
    let displayImage: UIImage
    let namingMode: ImageNamingMode
    let queueIndex: Int
    let queueTotal: Int
    let showsLivePreviewDraft: Bool
    let exportJPEGQuality: Double
    /// When set (live draft), Canvas size row reflects the pending panel size instead of the last applied product size.
    var liveCanvasWidth: Int? = nil
    var liveCanvasHeight: Int? = nil
    var productMetadata: ProductMetadata? = nil
    var onEditMetadata: (() -> Void)? = nil

    @State private var copyToastMessage: String?
    @State private var copyToastDismissTask: Task<Void, Never>?
    @State private var showTechnicalDetails = false

    private var catalogSection: PreviewPhotoInfoSection {
        PreviewPhotoMetadataBuilder.catalogSection(
            product: product,
            namingMode: namingMode,
            metadata: productMetadata
        )
    }

    private var primarySections: [PreviewPhotoInfoSection] {
        [catalogSection] + PreviewPhotoMetadataBuilder.primarySections(
            product: product,
            displayImage: displayImage,
            namingMode: namingMode,
            queueIndex: queueIndex,
            queueTotal: queueTotal,
            showsLivePreviewDraft: showsLivePreviewDraft,
            exportJPEGQuality: exportJPEGQuality,
            liveCanvasWidth: liveCanvasWidth,
            liveCanvasHeight: liveCanvasHeight
        )
    }

    private var technicalSections: [PreviewPhotoInfoSection] {
        PreviewPhotoMetadataBuilder.technicalSections(
            product: product,
            displayImage: displayImage,
            exportJPEGQuality: exportJPEGQuality
        )
    }

    private var allSectionsForCopy: [PreviewPhotoInfoSection] {
        primarySections + technicalSections
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ScrollView {
                    VStack(alignment: .leading, spacing: DS.Space.section) {
                        if let onEditMetadata {
                            Button(action: onEditMetadata) {
                                Label("Edit Metadata", systemImage: "square.and.pencil")
                                    .font(DS.TypeScale.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                            }
                            .buttonStyle(GlassPreviewButtonStyle())
                            .accessibilityLabel("Edit product metadata")
                        }

                        ForEach(primarySections) { section in
                            infoSection(section)
                        }

                        if !technicalSections.isEmpty {
                            DisclosureGroup(isExpanded: $showTechnicalDetails) {
                                VStack(alignment: .leading, spacing: DS.Space.section) {
                                    ForEach(technicalSections) { section in
                                        infoSection(section)
                                    }
                                }
                                .padding(.top, DS.Space.stack)
                            } label: {
                                Text("Technical details")
                                    .font(DS.TypeScale.caption.weight(.semibold))
                                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                            }
                            .tint(DS.ColorToken.accent)
                        }
                    }
                    .padding(.horizontal, DS.Space.screenHorizontal)
                    .padding(.vertical, DS.Space.stack)
                    .padding(.bottom, copyToastMessage == nil ? 0 : 52)
                }
                .background(DS.ColorToken.groupedBackground)

                copyToastOverlay
            }
            .navigationTitle("Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Copy") { copyAllSections() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onDisappear {
            copyToastDismissTask?.cancel()
        }
    }

    @ViewBuilder
    private var copyToastOverlay: some View {
        if let copyToastMessage {
            Text(copyToastMessage)
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.label)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(DS.ColorToken.separator, lineWidth: 1))
                .shadow(color: DS.Shadow.card.color, radius: 8, y: 3)
                .padding(.bottom, 16)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private func infoSection(_ section: PreviewPhotoInfoSection) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.tight) {
            HStack(alignment: .firstTextBaseline) {
                Text(section.title)
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .textCase(.uppercase)
                Spacer(minLength: 8)
                Button("Copy") {
                    copySection(section)
                }
                .font(DS.TypeScale.micro.weight(.semibold))
                .foregroundStyle(DS.ColorToken.accent)
                .buttonStyle(.plainPressable)
                .accessibilityLabel("Copy \(section.title) section")
            }

            DSCard(padding: DS.Space.cardPadding) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(section.rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 {
                            Divider().padding(.vertical, 6)
                        }
                        infoRow(row)
                    }
                }
            }
        }
    }

    private func infoRow(_ row: PreviewPhotoInfoRow) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(row.title)
                .font(DS.TypeScale.caption)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .frame(width: 118, alignment: .leading)
            Text(row.value)
                .font(DS.TypeScale.caption.weight(.medium))
                .foregroundStyle(DS.ColorToken.label)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func copyAllSections() {
        copyToClipboard(
            PreviewPhotoMetadataBuilder.clipboardText(sections: allSectionsForCopy),
            toastMessage: "All info copied"
        )
    }

    private func copySection(_ section: PreviewPhotoInfoSection) {
        copyToClipboard(
            section.clipboardText(),
            toastMessage: "\(section.title) copied"
        )
    }

    private func copyToClipboard(_ text: String, toastMessage: String) {
        UIPasteboard.general.string = text
        InteractionHaptics.tap()
        presentCopyToast(toastMessage)
    }

    private func presentCopyToast(_ message: String) {
        copyToastDismissTask?.cancel()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            copyToastMessage = message
        }
        copyToastDismissTask = Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                withAnimation(.easeInOut(duration: 0.22)) {
                    copyToastMessage = nil
                }
            }
        }
    }
}

struct PreviewPhotoInfoRow: Identifiable {
    let id = UUID()
    let title: String
    let value: String
}

struct PreviewPhotoInfoSection: Identifiable {
    let id = UUID()
    let title: String
    let rows: [PreviewPhotoInfoRow]

    func clipboardText() -> String {
        var lines = [title]
        for row in rows {
            lines.append("\(row.title): \(row.value)")
        }
        return lines.joined(separator: "\n")
    }
}

enum PreviewPhotoMetadataBuilder {
    static func clipboardText(sections: [PreviewPhotoInfoSection]) -> String {
        sections.map { $0.clipboardText() }.joined(separator: "\n\n")
    }

    private static let capturedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .medium
        return f
    }()

    /// Concise product catalog section for Preview Info.
    static func catalogSection(
        product: CapturedProduct,
        namingMode: ImageNamingMode,
        metadata: ProductMetadata?
    ) -> PreviewPhotoInfoSection {
        let name = nonEmpty(metadata?.productName)
            ?? FileNameRules.baseName(for: product, namingMode: namingMode)
        let barcode = nonEmpty(metadata?.barcode) ?? nonEmpty(product.upc) ?? "—"
        let sku = nonEmpty(metadata?.sku) ?? "—"

        var rows: [PreviewPhotoInfoRow] = [
            .init(title: "Product Name", value: name.isEmpty ? "—" : name),
            .init(title: "UPC / Barcode", value: barcode),
            .init(title: "SKU", value: sku),
        ]
        if let brand = nonEmpty(metadata?.brand) {
            rows.append(.init(title: "Brand", value: brand))
        }
        if let category = nonEmpty(metadata?.category) {
            rows.append(.init(title: "Category", value: category))
        }
        if let description = nonEmpty(metadata?.description) {
            rows.append(.init(title: "Description", value: description))
        }
        if let variant = nonEmpty(metadata?.variant) {
            rows.append(.init(title: "Variant", value: variant))
        }
        if let color = nonEmpty(metadata?.color) {
            rows.append(.init(title: "Color", value: color))
        }
        if let size = nonEmpty(metadata?.size) {
            rows.append(.init(title: "Size", value: size))
        }
        if let material = nonEmpty(metadata?.material) {
            rows.append(.init(title: "Material", value: material))
        }
        return PreviewPhotoInfoSection(title: "Product", rows: rows)
    }

    private static func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// User-facing info shown by default.
    static func primarySections(
        product: CapturedProduct,
        displayImage: UIImage,
        namingMode: ImageNamingMode,
        queueIndex: Int,
        queueTotal: Int,
        showsLivePreviewDraft: Bool,
        exportJPEGQuality: Double,
        liveCanvasWidth: Int? = nil,
        liveCanvasHeight: Int? = nil
    ) -> [PreviewPhotoInfoSection] {
        var result: [PreviewPhotoInfoSection] = []

        var photoRows: [PreviewPhotoInfoRow] = [
            .init(title: "Filename", value: product.filename(for: namingMode)),
            .init(title: "Queue position", value: "\(queueIndex + 1) of \(max(1, queueTotal))"),
            .init(title: "Angle", value: product.angle.rawValue),
            .init(title: "Captured", value: capturedFormatter.string(from: product.capturedAt)),
        ]
        if product.duplicateCopyIndex > 1 {
            photoRows.insert(
                .init(title: "Duplicate copy", value: "\(product.duplicateCopyIndex)"),
                at: 3
            )
        }
        result.append(PreviewPhotoInfoSection(title: "Photo", rows: photoRows))

        if showsLivePreviewDraft {
            result.append(
                PreviewPhotoInfoSection(title: "Preview state", rows: [
                    .init(title: "On screen", value: "Live preview (unsaved edits)"),
                    .init(title: "Queue file", value: "Last applied version until you tap Apply"),
                ])
            )
        }

        result.append(
            PreviewPhotoInfoSection(
                title: "Image",
                rows: primaryPixelRows(for: displayImage, exportQuality: exportJPEGQuality)
                    + lineagePixelRows(for: product)
            )
        )

        let fill = product.resolvedBackgroundFillSpec
        let canvasW = liveCanvasWidth ?? product.canvasWidth
        let canvasH = liveCanvasHeight ?? product.canvasHeight
        let canvasLabel: String = {
            if showsLivePreviewDraft,
               let liveW = liveCanvasWidth,
               let liveH = liveCanvasHeight,
               liveW != product.canvasWidth || liveH != product.canvasHeight {
                return "\(liveW) × \(liveH) px (live preview)"
            }
            return "\(canvasW) × \(canvasH) px"
        }()

        var layoutRows: [PreviewPhotoInfoRow] = [
            .init(title: "Canvas size", value: canvasLabel),
            .init(title: "Object fill", value: "\(Int(product.fillRatio * 100))%"),
            .init(title: "Background", value: backgroundFillLabel(fill.fillKind)),
        ]
        if abs(product.rotationDegrees) > 0.5 {
            layoutRows.append(.init(title: "Rotation", value: "\(Int(product.rotationDegrees))°"))
        }
        let flip = flipSummary(horizontal: product.flipHorizontal, vertical: product.flipVertical)
        if flip != "None" {
            layoutRows.append(.init(title: "Flip", value: flip))
        }
        if fill.fillKind == .gradient {
            layoutRows.append(contentsOf: [
                .init(title: "Gradient type", value: fill.gradientType.rawValue),
                .init(title: "Color stops", value: "\(fill.gradientStops.count)"),
            ])
        } else if fill.fillKind == .image, let selection = fill.imageSelection {
            let title = ImageBackgroundFolderCatalog.definition(id: selection.backgroundID)?.title ?? selection.backgroundID
            layoutRows.append(.init(title: "Scene", value: title))
        }
        result.append(PreviewPhotoInfoSection(title: "Canvas & layout", rows: layoutRows))

        var processingRows: [PreviewPhotoInfoRow] = [
            .init(title: "AI Polish", value: product.polishEnabled ? "Enhanced" : "Off"),
            .init(title: "Style", value: product.photoFilter == .none ? "Original" : product.photoFilter.rawValue),
        ]
        if product.photoFilter != .none {
            processingRows.append(
                .init(title: "Style intensity", value: "\(Int(product.photoFilterIntensity * 100))%")
            )
        }
        if product.backgroundRemoved {
            processingRows.append(.init(title: "Background removed", value: "Yes"))
        }
        if product.captureQualitySnapshot?.shouldReportQueueBlur == true {
            processingRows.append(.init(title: "Capture sharpness", value: "May be blurry"))
        }
        result.append(PreviewPhotoInfoSection(title: "Processing", rows: processingRows))

        return result
    }

    /// Engineering / file-level details — collapsed by default.
    static func technicalSections(
        product: CapturedProduct,
        displayImage: UIImage,
        exportJPEGQuality: Double
    ) -> [PreviewPhotoInfoSection] {
        var result: [PreviewPhotoInfoSection] = []

        result.append(
            PreviewPhotoInfoSection(title: "Identifiers", rows: [
                .init(title: "Photo ID", value: product.id.uuidString),
                .init(title: "Sequence", value: "#\(product.sequence)"),
            ])
        )

        result.append(
            PreviewPhotoInfoSection(
                title: "Display details",
                rows: technicalPixelRows(for: displayImage, exportQuality: exportJPEGQuality)
            )
        )

        if !imagesMatchPixels(displayImage, product.image) {
            result.append(imageSection(title: "Queue image", image: product.image, exportQuality: exportJPEGQuality))
        }

        if let sourceMasterSection = sourceMasterFileSection(product: product) {
            result.append(sourceMasterSection)
            if let processing = QueueImageResolver.uncompressedOriginal(for: product),
               !imagesMatchPixels(processing, displayImage),
               !imagesMatchPixels(processing, product.image) {
                result.append(imageSection(title: "Processing original", image: processing, exportQuality: 1.0))
            }
        } else if !product.isOriginalEvicted,
                  !imagesMatchPixels(product.uncompressedOriginalImage, displayImage)
                    && !imagesMatchPixels(product.uncompressedOriginalImage, product.image),
                  let source = QueueImageResolver.uncompressedOriginal(for: product) {
            result.append(imageSection(title: "Source original", image: source, exportQuality: 1.0))
        } else if product.isOriginalEvicted,
                  let source = QueueImageResolver.uncompressedOriginal(for: product),
                  !imagesMatchPixels(source, displayImage),
                  !imagesMatchPixels(source, product.image) {
            result.append(imageSection(title: "Source original", image: source, exportQuality: 1.0))
        }

        if let disk = diskFileSection(productID: product.id) {
            result.append(disk)
        }

        if product.upscaled {
            var rows: [PreviewPhotoInfoRow] = [
                .init(title: "Legacy upscale", value: "Applied (descale from More menu)"),
            ]
            if product.preUpscaleCanvasWidth != nil || product.preUpscaleEnhancementMode != nil {
                rows.append(.init(title: "Before canvas", value: preUpscaleCanvas(product)))
                rows.append(.init(title: "Before quality", value: preUpscaleQuality(product)))
            }
            result.append(PreviewPhotoInfoSection(title: "Legacy upscale", rows: rows))
        }

        return result
    }

    /// Back-compat for callers that still expect a flat section list.
    static func sections(
        product: CapturedProduct,
        displayImage: UIImage,
        namingMode: ImageNamingMode,
        queueIndex: Int,
        queueTotal: Int,
        showsLivePreviewDraft: Bool,
        exportJPEGQuality: Double,
        liveCanvasWidth: Int? = nil,
        liveCanvasHeight: Int? = nil
    ) -> [PreviewPhotoInfoSection] {
        primarySections(
            product: product,
            displayImage: displayImage,
            namingMode: namingMode,
            queueIndex: queueIndex,
            queueTotal: queueTotal,
            showsLivePreviewDraft: showsLivePreviewDraft,
            exportJPEGQuality: exportJPEGQuality,
            liveCanvasWidth: liveCanvasWidth,
            liveCanvasHeight: liveCanvasHeight
        ) + technicalSections(
            product: product,
            displayImage: displayImage,
            exportJPEGQuality: exportJPEGQuality
        )
    }

    private static func imageSection(title: String, image: UIImage, exportQuality: Double) -> PreviewPhotoInfoSection {
        PreviewPhotoInfoSection(
            title: title,
            rows: primaryPixelRows(for: image, exportQuality: exportQuality) + technicalPixelRows(for: image, exportQuality: exportQuality)
        )
    }

    private static func primaryPixelRows(for image: UIImage, exportQuality: Double) -> [PreviewPhotoInfoRow] {
        let cg = image.cgImage
        let w = cg?.width ?? Int(image.size.width * image.scale)
        let h = cg?.height ?? Int(image.size.height * image.scale)
        let mp = Double(w * h) / 1_000_000.0
        return [
            .init(title: "Dimensions", value: "\(w) × \(h) px"),
            .init(title: "Megapixels", value: String(format: "%.2f MP", mp)),
            .init(title: "Est. JPEG size", value: estimatedJPEGBytes(image: image, quality: exportQuality)),
        ]
    }

    private static func technicalPixelRows(for image: UIImage, exportQuality: Double) -> [PreviewPhotoInfoRow] {
        let cg = image.cgImage
        let colorSpace = (cg?.colorSpace?.name as String?) ?? "—"
        let hasAlpha = cg.map { $0.alphaInfo != .none && $0.alphaInfo != .noneSkipFirst && $0.alphaInfo != .noneSkipLast } ?? false
        return [
            .init(title: "Point size", value: String(format: "%.0f × %.0f pt @%.0fx", image.size.width, image.size.height, image.scale)),
            .init(title: "Orientation", value: orientationLabel(image.imageOrientation)),
            .init(title: "Color space", value: colorSpace),
            .init(title: "Alpha channel", value: hasAlpha ? "Yes" : "No"),
        ]
    }

    private static func lineagePixelRows(for product: CapturedProduct) -> [PreviewPhotoInfoRow] {
        var rows: [PreviewPhotoInfoRow] = []
        if let size = SessionDiskStore.sourceMasterPixelSize(for: product.id) {
            rows.append(.init(title: "Source original", value: "\(Int(size.width)) × \(Int(size.height)) px"))
        } else if let width = product.imagePipelineProfile?.sourceMasterPixelWidth,
                  let height = product.imagePipelineProfile?.sourceMasterPixelHeight,
                  width > 0, height > 0 {
            rows.append(.init(title: "Source original", value: "\(width) × \(height) px"))
        }
        if let profile = product.imagePipelineProfile,
           profile.processingOriginalPixelWidth > 0,
           profile.processingOriginalPixelHeight > 0 {
            rows.append(.init(
                title: "Processing original",
                value: "\(profile.processingOriginalPixelWidth) × \(profile.processingOriginalPixelHeight) px"
            ))
        }
        return rows
    }

    /// Header-only — does not decode the 12MP source master.
    private static func sourceMasterFileSection(product: CapturedProduct) -> PreviewPhotoInfoSection? {
        guard let url = SessionDiskStore.sourceMasterFileURL(for: product.id) else { return nil }
        var rows: [PreviewPhotoInfoRow] = [
            .init(title: "File", value: url.lastPathComponent)
        ]
        rows.append(contentsOf: imageIOPropertyRows(url: url, prefix: "Source"))
        return PreviewPhotoInfoSection(title: "Source original", rows: rows)
    }

    private static func diskFileSection(productID: UUID) -> PreviewPhotoInfoSection? {
        var rows: [PreviewPhotoInfoRow] = []
        if let source = SessionDiskStore.sourceMasterFileURL(for: productID),
           let attrs = try? FileManager.default.attributesOfItem(atPath: source.path),
           let size = attrs[.size] as? Int64 {
            rows.append(.init(title: "Source master file", value: source.lastPathComponent))
            rows.append(.init(title: "Source master bytes", value: byteCount(size)))
            rows.append(contentsOf: imageIOPropertyRows(url: source, prefix: "Source master"))
        }
        if let orig = SessionDiskStore.originalImageFileURL(for: productID),
           let attrs = try? FileManager.default.attributesOfItem(atPath: orig.path),
           let size = attrs[.size] as? Int64 {
            rows.append(.init(title: "Original file", value: orig.lastPathComponent))
            rows.append(.init(title: "Original bytes", value: byteCount(size)))
            rows.append(contentsOf: imageIOPropertyRows(url: orig, prefix: "Original"))
        }
        if let proc = SessionDiskStore.processedImageFileURL(for: productID),
           let attrs = try? FileManager.default.attributesOfItem(atPath: proc.path),
           let size = attrs[.size] as? Int64 {
            rows.append(.init(title: "Processed file", value: proc.lastPathComponent))
            rows.append(.init(title: "Processed bytes", value: byteCount(size)))
            rows.append(contentsOf: imageIOPropertyRows(url: proc, prefix: "Processed"))
        }
        guard !rows.isEmpty else { return nil }
        return PreviewPhotoInfoSection(title: "On-device files", rows: rows)
    }

    private static func imageIOPropertyRows(url: URL, prefix: String) -> [PreviewPhotoInfoRow] {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return []
        }
        var rows: [PreviewPhotoInfoRow] = []
        if let w = props[kCGImagePropertyPixelWidth] as? Int, let h = props[kCGImagePropertyPixelHeight] as? Int {
            rows.append(.init(title: "\(prefix) pixels", value: "\(w) × \(h)"))
        }
        if let dpiW = props[kCGImagePropertyDPIWidth] as? Double, dpiW > 0 {
            let dpiH = (props[kCGImagePropertyDPIHeight] as? Double) ?? dpiW
            rows.append(.init(title: "\(prefix) DPI", value: String(format: "%.0f × %.0f", dpiW, dpiH)))
        }
        if let depth = props[kCGImagePropertyDepth] as? Int {
            rows.append(.init(title: "\(prefix) bit depth", value: "\(depth)"))
        }
        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if let make = tiff[kCGImagePropertyTIFFMake] as? String, !make.isEmpty {
                rows.append(.init(title: "Camera make", value: make))
            }
            if let model = tiff[kCGImagePropertyTIFFModel] as? String, !model.isEmpty {
                rows.append(.init(title: "Camera model", value: model))
            }
            if let software = tiff[kCGImagePropertyTIFFSoftware] as? String, !software.isEmpty {
                rows.append(.init(title: "Software", value: software))
            }
        }
        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty {
                rows.append(.init(title: "Lens", value: lens))
            }
            if let focal = exif[kCGImagePropertyExifFocalLength] as? Double {
                rows.append(.init(title: "Focal length", value: String(format: "%.1f mm", focal)))
            }
            if let fnum = exif[kCGImagePropertyExifFNumber] as? Double {
                rows.append(.init(title: "Aperture", value: String(format: "f/%.1f", fnum)))
            }
            if let isoNum = exif[kCGImagePropertyExifISOSpeedRatings] as? NSNumber {
                rows.append(.init(title: "ISO", value: "\(isoNum.intValue)"))
            } else if let isoArr = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArr.first {
                rows.append(.init(title: "ISO", value: "\(iso)"))
            }
            if let exp = exif[kCGImagePropertyExifExposureTime] as? Double {
                rows.append(.init(title: "Exposure", value: exposureLabel(exp)))
            }
            if let date = exif[kCGImagePropertyExifDateTimeOriginal] as? String, !date.isEmpty {
                rows.append(.init(title: "Taken (EXIF)", value: date))
            }
        }
        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any], !gps.isEmpty {
            rows.append(.init(title: "GPS", value: "Present in file"))
        }
        return rows
    }

    private static func backgroundFillLabel(_ kind: BackgroundFillKind) -> String {
        switch kind {
        case .solid: return "Solid"
        case .gradient: return "Gradient"
        case .image: return "Image"
        }
    }

    private static func flipSummary(horizontal: Bool, vertical: Bool) -> String {
        switch (horizontal, vertical) {
        case (false, false): return "None"
        case (true, false): return "Horizontal"
        case (false, true): return "Vertical"
        case (true, true): return "Horizontal + vertical"
        }
    }

    private static func preUpscaleCanvas(_ product: CapturedProduct) -> String {
        guard let w = product.preUpscaleCanvasWidth, let h = product.preUpscaleCanvasHeight else { return "—" }
        return "\(w) × \(h) px"
    }

    private static func preUpscaleQuality(_ product: CapturedProduct) -> String {
        guard product.preUpscaleEnhancementMode != nil else { return "—" }
        return PhotoEnhancementMode.standardClean.rawValue
    }

    private static func imagesMatchPixels(_ a: UIImage, _ b: UIImage) -> Bool {
        guard let ac = a.cgImage, let bc = b.cgImage else { return false }
        return ac.width == bc.width && ac.height == bc.height
    }

    private static func orientationLabel(_ o: UIImage.Orientation) -> String {
        switch o {
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .upMirrored: return "Up (mirrored)"
        case .downMirrored: return "Down (mirrored)"
        case .leftMirrored: return "Left (mirrored)"
        case .rightMirrored: return "Right (mirrored)"
        @unknown default: return "Unknown"
        }
    }

    private static func exposureLabel(_ seconds: Double) -> String {
        if seconds >= 1 { return String(format: "%.1f s", seconds) }
        if seconds > 0 { return String(format: "1/%.0f s", 1.0 / seconds) }
        return "—"
    }

    private static func estimatedJPEGBytes(image: UIImage, quality: Double) -> String {
        let q = min(1, max(0.5, quality))
        guard let data = image.jpegDataForOpaqueExport(compressionQuality: q) else { return "—" }
        return byteCount(Int64(data.count))
    }

    private static func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: bytes)
    }
}
