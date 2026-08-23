import CoreImage
import UIKit

/// Subject-interior fine-detail measurement for capture-sharpness calibration.
///
/// Does **not** feed classifier v2 and does not change Queue / warning behavior.
/// Callers must already be off the main thread. Rasterizes immediately so the
/// full-resolution `UIImage` is not retained. Reuses the cached Vision mask —
/// never starts a segmentation pass.
///
/// Audit of legacy `subjectInterior` (classifier v2):
/// - Crop: none. Scores the 512px-long-edge full frame, gated by the Vision mask.
/// - “Erosion”: AABB inset by 12% of the mask bounding box, not morphological.
/// - Mask-boundary Laplacian neighbors can sample background pixels.
/// - Raw variance is divided by `0.010` and clamped to 0...1, so any contrasty
///   interior (labels, barcodes, silhouette leftover) saturates at 1.000.
enum CaptureSubjectDetailAnalyzer {
    static let fineMaxLongEdge: CGFloat = 1024
    static let coarseDownscaleFactor = 4
    static let minValidInteriorPixels = 400
    static let minInteriorCropEdge = 16
    static let erosionFractionOfMinCrop = 0.06
    static let minErosionRadius = 3
    static let interiorTileGrid = 3
    static let minTileValidPixels = 64

    /// Observational bands for DEBUG / unit tests only. Not classifier v3.
    enum DetailClassification: String, Equatable {
        case sharp
        case soft
        case uncertain
        case unavailable
    }

    struct Result: Equatable {
        var available: Bool
        var subjectCropWidth: Int
        var subjectCropHeight: Int
        var subjectOccupancy: Double
        var validInteriorPixels: Int
        var erosionRadiusPx: Int
        var analyzedWidth: Int
        var analyzedHeight: Int
        var rawLaplacian: Double
        var rawTenengrad: Double
        var coarseLaplacian: Double
        var coarseTenengrad: Double
        var interiorTileMedianTenengrad: Double
        var highFrequencyRetention: Double
        var normalizedLegacySubject: Double?
        var detailClassification: DetailClassification
        var analysisMs: Int
        var unavailableReason: String?
    }

    static func analyze(
        image: UIImage,
        mask: CIImage,
        maskSourcePixelSize: CGSize,
        legacyNormalizedSubjectInterior: Double?
    ) -> Result {
        let started = CFAbsoluteTimeGetCurrent()
        func finish(_ result: Result) -> Result {
            var copy = result
            copy.analysisMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
            copy.normalizedLegacySubject = legacyNormalizedSubjectInterior
            return copy
        }

        guard let raster = CaptureSharpnessKernel.rasterize(
            image,
            maxLongEdge: fineMaxLongEdge,
            interpolation: .low
        ) else {
            return finish(unavailable(reason: "rasterize_failed"))
        }

        guard let coverage = CaptureSharpnessKernel.rasterizeMaskCoverage(
            mask: mask,
            maskSourcePixelSize: maskSourcePixelSize,
            analysisWidth: raster.width,
            analysisHeight: raster.height
        ) else {
            return finish(unavailable(reason: "mask_rasterize_failed", analyzed: raster))
        }

        guard let bbox = CaptureSharpnessKernel.boundingBox(
            of: coverage,
            width: raster.width,
            height: raster.height
        ) else {
            return finish(unavailable(reason: "empty_mask", analyzed: raster))
        }

        let cropWidth = bbox.maxX - bbox.minX + 1
        let cropHeight = bbox.maxY - bbox.minY + 1
        let occupancy = Double(bbox.count) / Double(max(1, raster.width * raster.height))
        let erosionRadius = max(
            minErosionRadius,
            Int((Double(min(cropWidth, cropHeight)) * erosionFractionOfMinCrop).rounded())
        )
        let eroded = CaptureSharpnessKernel.erodeCoverage(
            coverage,
            width: raster.width,
            height: raster.height,
            radius: erosionRadius
        )
        guard let interiorBox = CaptureSharpnessKernel.boundingBox(
            of: eroded,
            width: raster.width,
            height: raster.height
        ) else {
            return finish(
                unavailable(
                    reason: "insufficient_interior",
                    analyzed: raster,
                    cropWidth: cropWidth,
                    cropHeight: cropHeight,
                    occupancy: occupancy,
                    erosionRadius: erosionRadius
                )
            )
        }

        let interiorCropW = interiorBox.maxX - interiorBox.minX + 1
        let interiorCropH = interiorBox.maxY - interiorBox.minY + 1
        if interiorCropW < minInteriorCropEdge || interiorCropH < minInteriorCropEdge {
            return finish(
                unavailable(
                    reason: "interior_crop_too_small",
                    analyzed: raster,
                    cropWidth: cropWidth,
                    cropHeight: cropHeight,
                    occupancy: occupancy,
                    erosionRadius: erosionRadius,
                    validPixels: interiorBox.count
                )
            )
        }

        let lap = CaptureSharpnessKernel.laplacianStats(
            raster: raster,
            mask: eroded,
            requireNeighborsInMask: true
        )
        let ten = CaptureSharpnessKernel.tenengradStats(
            raster: raster,
            mask: eroded,
            requireNeighborhoodInMask: true
        )
        let validPixels = max(lap?.sampleCount ?? 0, ten?.sampleCount ?? 0)
        if validPixels < minValidInteriorPixels {
            return finish(
                unavailable(
                    reason: "too_few_valid_pixels",
                    analyzed: raster,
                    cropWidth: cropWidth,
                    cropHeight: cropHeight,
                    occupancy: occupancy,
                    erosionRadius: erosionRadius,
                    validPixels: validPixels
                )
            )
        }

        let coarseRaster = CaptureSharpnessKernel.downsampleRaster(raster, factor: coarseDownscaleFactor)
        let coarseMask = CaptureSharpnessKernel.downsampleMask(
            eroded,
            width: raster.width,
            height: raster.height,
            factor: coarseDownscaleFactor
        )
        let coarseLap = CaptureSharpnessKernel.laplacianStats(
            raster: coarseRaster,
            mask: coarseMask.mask,
            requireNeighborsInMask: true
        )
        let coarseTen = CaptureSharpnessKernel.tenengradStats(
            raster: coarseRaster,
            mask: coarseMask.mask,
            requireNeighborhoodInMask: true
        )

        let fineTenengrad = ten?.meanEnergy ?? 0
        let coarseTenengrad = coarseTen?.meanEnergy ?? 0
        let retention = fineTenengrad / (coarseTenengrad + 1e-9)
        let tileMedian = interiorTileMedianTenengrad(
            raster: raster,
            mask: eroded,
            minX: interiorBox.minX,
            minY: interiorBox.minY,
            maxX: interiorBox.maxX,
            maxY: interiorBox.maxY
        )

        let classification = classifyCalibration(
            validPixels: validPixels,
            fineTenengrad: fineTenengrad,
            highFrequencyRetention: retention
        )

        return finish(
            Result(
                available: classification != .unavailable,
                subjectCropWidth: cropWidth,
                subjectCropHeight: cropHeight,
                subjectOccupancy: occupancy,
                validInteriorPixels: validPixels,
                erosionRadiusPx: erosionRadius,
                analyzedWidth: raster.width,
                analyzedHeight: raster.height,
                rawLaplacian: lap?.variance ?? 0,
                rawTenengrad: fineTenengrad,
                coarseLaplacian: coarseLap?.variance ?? 0,
                coarseTenengrad: coarseTenengrad,
                interiorTileMedianTenengrad: tileMedian,
                highFrequencyRetention: min(retention, 99.999),
                normalizedLegacySubject: legacyNormalizedSubjectInterior,
                detailClassification: classification,
                analysisMs: 0,
                unavailableReason: classification == .unavailable ? "classified_unavailable" : nil
            )
        )
    }

    private static func interiorTileMedianTenengrad(
        raster: CaptureSharpnessKernel.Raster,
        mask: [Bool],
        minX: Int,
        minY: Int,
        maxX: Int,
        maxY: Int
    ) -> Double {
        let grid = interiorTileGrid
        let spanX = max(1, maxX - minX + 1)
        let spanY = max(1, maxY - minY + 1)
        var scores: [Double] = []
        for row in 0..<grid {
            for col in 0..<grid {
                let x0 = minX + (spanX * col) / grid
                let y0 = minY + (spanY * row) / grid
                let x1 = minX + (spanX * (col + 1)) / grid
                let y1 = minY + (spanY * (row + 1)) / grid
                let rect = CGRect(x: x0, y: y0, width: max(1, x1 - x0), height: max(1, y1 - y0))
                guard let stats = CaptureSharpnessKernel.tenengradStats(
                    raster: raster,
                    region: rect,
                    mask: mask,
                    requireNeighborhoodInMask: true
                ), stats.sampleCount >= minTileValidPixels else { continue }
                scores.append(stats.meanEnergy)
            }
        }
        guard !scores.isEmpty else { return 0 }
        let sorted = scores.sorted()
        return sorted[sorted.count / 2]
    }

    /// Calibration-only observational bands. Thresholds are for synthetic separation
    /// and DEBUG display — they do not warn, persist to the session, or change v2.
    static func classifyCalibration(
        validPixels: Int,
        fineTenengrad: Double,
        highFrequencyRetention: Double
    ) -> DetailClassification {
        guard validPixels >= minValidInteriorPixels else { return .unavailable }
        if !fineTenengrad.isFinite || !highFrequencyRetention.isFinite { return .unavailable }

        // Smooth interiors with no measurable fine energy stay uncertain rather than
        // being called soft (a sharp unprinted bottle can have little high frequency).
        if fineTenengrad < 0.004 { return .uncertain }

        if fineTenengrad >= 0.12 && highFrequencyRetention >= 2.4 {
            return .sharp
        }
        if fineTenengrad <= 0.045 && highFrequencyRetention <= 1.85 {
            return .soft
        }
        return .uncertain
    }

    private static func unavailable(
        reason: String,
        analyzed: CaptureSharpnessKernel.Raster? = nil,
        cropWidth: Int = 0,
        cropHeight: Int = 0,
        occupancy: Double = 0,
        erosionRadius: Int = 0,
        validPixels: Int = 0
    ) -> Result {
        Result(
            available: false,
            subjectCropWidth: cropWidth,
            subjectCropHeight: cropHeight,
            subjectOccupancy: occupancy,
            validInteriorPixels: validPixels,
            erosionRadiusPx: erosionRadius,
            analyzedWidth: analyzed?.width ?? 0,
            analyzedHeight: analyzed?.height ?? 0,
            rawLaplacian: 0,
            rawTenengrad: 0,
            coarseLaplacian: 0,
            coarseTenengrad: 0,
            interiorTileMedianTenengrad: 0,
            highFrequencyRetention: 0,
            normalizedLegacySubject: nil,
            detailClassification: .unavailable,
            analysisMs: 0,
            unavailableReason: reason
        )
    }
}
