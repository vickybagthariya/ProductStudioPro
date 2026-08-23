import Foundation

/// Production final-raster export sizing — independent of lightweight preview canvas (~1200).
enum ProductionExportResolution {
    /// Scales the working preview aspect ratio to a target long edge without stretching.
    static func canvasSizePreservingAspect(
        canvasWidth: Int,
        canvasHeight: Int,
        longEdge: Int
    ) -> (width: Int, height: Int) {
        let w = max(1, canvasWidth)
        let h = max(1, canvasHeight)
        let currentLong = max(w, h)
        guard currentLong > 0 else { return (longEdge, longEdge) }
        let scale = Double(longEdge) / Double(currentLong)
        return (
            max(100, Int((Double(w) * scale).rounded())),
            max(100, Int((Double(h) * scale).rounded()))
        )
    }

    /// Target pixel canvas for one export request using the user's export configuration.
    static func targetCanvasSize(
        for product: CapturedProduct,
        configuration: ExportConfiguration
    ) -> (width: Int, height: Int) {
        configuration.targetCanvasSize(for: product)
    }

    /// Preview long edge used for export effect scaling (from pipeline profile or canvas).
    static func previewLongEdge(for product: CapturedProduct) -> CGFloat {
        if let profile = product.imagePipelineProfile {
            return CGFloat(max(profile.previewRenderPixelWidth, profile.previewRenderPixelHeight))
        }
        return CGFloat(max(product.canvasWidth, product.canvasHeight))
    }
}
