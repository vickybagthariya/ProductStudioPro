import Foundation
import UIKit

// MARK: - Resolution

enum ExportResolutionPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case standard
    case hd
    case high
    case max
    case custom

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .standard: return "Standard"
        case .hd: return "HD"
        case .high: return "High"
        case .max: return "Max"
        case .custom: return "Custom"
        }
    }

    var squareLongEdge: Int? {
        switch self {
        case .standard: return 1200
        case .hd: return 1800
        case .high: return 2400
        case .max: return 3000
        case .custom: return nil
        }
    }

    func dimensionLabel(width: Int, height: Int) -> String {
        "\(width) × \(height)"
    }
}

// MARK: - Quality

enum ExportQualityPreset: String, CaseIterable, Codable, Identifiable, Sendable {
    case efficient
    case recommended
    case maximum

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .efficient: return "Efficient"
        case .recommended: return "Recommended"
        case .maximum: return "Maximum"
        }
    }

    var jpegQuality: Double {
        switch self {
        case .efficient: return 0.86
        case .recommended: return 0.92
        case .maximum: return 0.98
        }
    }

    var qualityLabel: String {
        "JPG \(Int(jpegQuality * 100))%"
    }
}

// MARK: - Configuration

struct ExportConfiguration: Codable, Equatable, Sendable {
    var resolutionPreset: ExportResolutionPreset
    var customWidth: Int?
    var customHeight: Int?
    var qualityPreset: ExportQualityPreset

    static let productionDefault = ExportConfiguration(
        resolutionPreset: .hd,
        customWidth: nil,
        customHeight: nil,
        qualityPreset: .efficient
    )

    var jpegQuality: Double { qualityPreset.jpegQuality }

    /// Requested export long edge for square canvases, or derived from custom dims.
    func requestedLongEdge(fallbackSquare: Int = 2400) -> Int {
        if resolutionPreset == .custom {
            let w = max(100, customWidth ?? fallbackSquare)
            let h = max(100, customHeight ?? fallbackSquare)
            return max(w, h)
        }
        return resolutionPreset.squareLongEdge ?? fallbackSquare
    }

    /// Target canvas for a product at the user's selected export resolution.
    func targetCanvasSize(for product: CapturedProduct) -> (width: Int, height: Int) {
        if resolutionPreset == .custom,
           let w = customWidth, let h = customHeight,
           w >= 100, h >= 100 {
            return ProductionExportResolution.canvasSizePreservingAspect(
                canvasWidth: w,
                canvasHeight: h,
                longEdge: max(w, h)
            )
        }
        let longEdge = resolutionPreset.squareLongEdge ?? ExportResolutionPreset.high.squareLongEdge ?? 2400
        return ProductionExportResolution.canvasSizePreservingAspect(
            canvasWidth: product.canvasWidth,
            canvasHeight: product.canvasHeight,
            longEdge: longEdge
        )
    }

    /// Effective export metadata for Queue display — honest when high-res path unavailable.
    func effectiveMetadata(for product: CapturedProduct) -> ExportEffectiveMetadata {
        let requested = targetCanvasSize(for: product)
        if HighResExportEligibility.canUseHighResolutionSourceRender(for: product) {
            return ExportEffectiveMetadata(
                resolutionPreset: resolutionPreset,
                width: requested.width,
                height: requested.height,
                qualityPreset: qualityPreset,
                usesHighResSource: true,
                complexityFactor: ExportSizeEstimator.contentComplexityFactor(for: product)
            )
        }
        let previewW = product.imagePipelineProfile?.previewRenderPixelWidth ?? product.canvasWidth
        let previewH = product.imagePipelineProfile?.previewRenderPixelHeight ?? product.canvasHeight
        return ExportEffectiveMetadata(
            resolutionPreset: .standard,
            width: previewW,
            height: previewH,
            qualityPreset: qualityPreset,
            usesHighResSource: false,
            complexityFactor: ExportSizeEstimator.contentComplexityFactor(for: product)
        )
    }

    func summaryLine(for product: CapturedProduct) -> String {
        let meta = effectiveMetadata(for: product)
        return meta.queueMetadataLine
    }
}

struct ExportEffectiveMetadata: Equatable, Sendable {
    let resolutionPreset: ExportResolutionPreset
    let width: Int
    let height: Int
    let qualityPreset: ExportQualityPreset
    let usesHighResSource: Bool
    /// Lightweight JPEG size modifier from product metadata (no render/encode).
    let complexityFactor: Double

    var dimensionLabel: String {
        "\(width) × \(height)"
    }

    var queueMetadataLine: String {
        let size = ExportSizeEstimator.formattedSingleEstimate(
            width: width,
            height: height,
            quality: qualityPreset.jpegQuality,
            format: .jpg,
            complexityFactor: complexityFactor
        )
        return "\(resolutionPreset.displayName) · \(dimensionLabel) · \(qualityPreset.qualityLabel) · \(size)"
    }

    var compactQueueMetadataLine: String {
        let size = ExportSizeEstimator.formattedSingleEstimate(
            width: width,
            height: height,
            quality: qualityPreset.jpegQuality,
            format: .jpg,
            complexityFactor: complexityFactor
        )
        return "\(resolutionPreset.displayName) · \(dimensionLabel) · \(size)"
    }
}

// MARK: - Size estimation (no render / encode)

enum ExportSizeEstimator {
    /// Calibrated from real PSP catalog exports: ~490 KB at 2400² JPG Efficient on white cutouts.
    /// Previous constant (0.135) over-estimated by ~60%.
    private static let baseBytesPerPixelAtRecommended: Double = 0.088

    /// Adjusts estimate using cheap product metadata — not a render/encode.
    static func contentComplexityFactor(for product: CapturedProduct) -> Double {
        var factor = 1.0
        let fill = product.resolvedBackgroundFillSpec

        if product.backgroundRemoved {
            factor *= 0.90
        }

        switch fill.fillKind {
        case .solid:
            if isLightCatalogBackground(product.backgroundColor) {
                factor *= 0.92
            }
        case .gradient:
            factor *= 1.10
        case .image:
            factor *= 1.18
        }

        if product.photoFilter != .none {
            factor *= 1.05
        }
        if product.adjustAutoEnhance {
            factor *= 1.03
        }
        if product.hasCommittedRasterPreview || product.hasLoupes {
            factor *= 1.08
        }

        // Stable per-product spread from metadata (not random) so similar shots cluster but aren't identical.
        let fingerprint = [
            product.id.uuidString,
            product.backgroundColor.hexString,
            fill.fillKind.rawValue,
            product.photoFilter.rawValue,
            product.backgroundRemoved ? "cutout" : "full"
        ].joined(separator: "|")
        let hash = abs(fingerprint.hashValue)
        let spread = 0.94 + Double(hash % 13) / 100.0
        factor *= spread

        return min(1.35, max(0.72, factor))
    }

    private static func isLightCatalogBackground(_ color: UIColor) -> Bool {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard color.getRed(&r, green: &g, blue: &b, alpha: &a), a > 0.5 else { return false }
        let luminance = 0.2126 * Double(r) + 0.7152 * Double(g) + 0.0722 * Double(b)
        return luminance >= 0.88
    }

    static func estimatedJPEGBytes(
        width: Int,
        height: Int,
        quality: Double,
        complexityFactor: Double = 1.0
    ) -> Int {
        let pixels = Double(max(1, width) * max(1, height))
        let qualityFactor = 0.72 + (quality * 0.36)
        return max(1, Int(pixels * baseBytesPerPixelAtRecommended * qualityFactor * complexityFactor))
    }

    static func estimatedPNGBytes(width: Int, height: Int) -> Int {
        let pixels = Double(max(1, width) * max(1, height))
        return max(1, Int(pixels * 2.8))
    }

    static func estimatedBytes(
        width: Int,
        height: Int,
        quality: Double,
        format: ExportImageFormat,
        complexityFactor: Double = 1.0
    ) -> Int {
        switch format {
        case .jpg:
            return estimatedJPEGBytes(
                width: width,
                height: height,
                quality: quality,
                complexityFactor: complexityFactor
            )
        case .png:
            return estimatedPNGBytes(width: width, height: height)
        }
    }

    static func formattedByteCount(_ bytes: Int) -> String {
        if bytes >= 1_000_000 {
            let mb = Double(bytes) / 1_000_000.0
            return String(format: "%.1f MB", mb)
        }
        let kb = Double(bytes) / 1000.0
        return String(format: "%.0f KB", kb.rounded())
    }

    static func formattedSingleEstimate(
        width: Int,
        height: Int,
        quality: Double,
        format: ExportImageFormat,
        complexityFactor: Double = 1.0
    ) -> String {
        let bytes = estimatedBytes(
            width: width,
            height: height,
            quality: quality,
            format: format,
            complexityFactor: complexityFactor
        )
        return "~\(formattedByteCount(bytes))"
    }

    static func formattedBatchTotalRange(
        products: [CapturedProduct],
        configuration: ExportConfiguration,
        format: ExportImageFormat = .jpg
    ) -> String {
        guard !products.isEmpty else { return "~0 KB" }
        let total = estimatedBatchBytes(products: products, configuration: configuration, format: format)
        let low = Int(Double(total) * 0.85)
        let high = Int(Double(total) * 1.15)
        if low == high || products.count == 1 {
            return "~\(formattedByteCount(total))"
        }
        return "~\(formattedByteCount(low))–\(formattedByteCount(high))"
    }

    static func estimatedBatchBytes(
        products: [CapturedProduct],
        configuration: ExportConfiguration,
        format: ExportImageFormat = .jpg
    ) -> Int {
        guard !products.isEmpty else { return 0 }
        var total = 0
        for product in products {
            let meta = configuration.effectiveMetadata(for: product)
            total += estimatedBytes(
                width: meta.width,
                height: meta.height,
                quality: configuration.jpegQuality,
                format: format,
                complexityFactor: meta.complexityFactor
            )
        }
        return total
    }

    static func formattedActualTotal(_ bytes: Int, imageCount: Int) -> String {
        if imageCount <= 1 {
            return formattedByteCount(bytes)
        }
        return "\(imageCount) images ready · \(formattedByteCount(bytes))"
    }
}

// MARK: - Session persistence

enum ExportConfigurationStore {
    private static let defaultsKey = "exportConfigurationDefaults"

    static func load() -> ExportConfiguration {
        guard let data = UserDefaults.standard.data(forKey: defaultsKey),
              let decoded = try? JSONDecoder().decode(ExportConfiguration.self, from: data) else {
            return migrateLegacyDefaults()
        }
        return decoded
    }

    static func save(_ configuration: ExportConfiguration) {
        if let data = try? JSONEncoder().encode(configuration) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    private static func migrateLegacyDefaults() -> ExportConfiguration {
        var config = ExportConfiguration.productionDefault
        let storedQuality = UserDefaults.standard.double(forKey: "jpegQuality")
        if storedQuality > 0 {
            if storedQuality >= 0.96 {
                config.qualityPreset = .maximum
            } else if storedQuality <= 0.88 {
                config.qualityPreset = .efficient
            }
        }
        return config
    }
}
