import CoreGraphics
import Foundation

/// Canvas-relative scaling for export parity when preview long edge ≠ export long edge.
enum ExportEffectScaling {
    static func scaleFactor(exportLongEdge: CGFloat, previewLongEdge: CGFloat) -> CGFloat {
        guard previewLongEdge > 0.5, exportLongEdge > 0.5 else { return 1 }
        return exportLongEdge / previewLongEdge
    }

    static func scaleFactor(exportCanvasWidth: Int, exportCanvasHeight: Int, previewLongEdge: CGFloat) -> CGFloat {
        let exportLong = CGFloat(max(exportCanvasWidth, exportCanvasHeight))
        return scaleFactor(exportLongEdge: exportLong, previewLongEdge: previewLongEdge)
    }

    /// Studio shadow blur is stored in preview-canvas points — scale for export canvas parity.
    static func scaledStudioShadow(
        _ settings: SoftSyntheticShadowSettings,
        scale: CGFloat
    ) -> SoftSyntheticShadowSettings {
        guard scale > 0.001, abs(scale - 1) > 0.001 else { return settings }
        var scaled = settings
        scaled.blur = settings.blur * Double(scale)
        return scaled.clamped()
    }
}
