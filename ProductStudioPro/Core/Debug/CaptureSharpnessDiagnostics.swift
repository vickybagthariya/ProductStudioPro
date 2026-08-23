#if DEBUG
import CoreImage
import UIKit

/// DEBUG calibration measurements around the shared production sharpness kernel.
enum CaptureSharpnessDiagnostics {
    static let analysisMaxLongEdge: CGFloat = CaptureSharpnessKernel.analysisMaxLongEdge

    struct Measurements: Equatable {
        var originalPixelWidth: Int
        var originalPixelHeight: Int
        var analyzedPixelWidth: Int
        var analyzedPixelHeight: Int
        var orientationRaw: Int
        var fullFrameBlurScore: Double
        var centerBlurScore: Double
        var tileMinBlurScore: Double
        var tileMedianBlurScore: Double
        var tileMaxBlurScore: Double
        var tileCombinedBlurScore: Double
        var adaptiveParityBlurScore: Double
        var importCapBlurScore: Double?
        var rawFullLaplacian: Double
        var rawCenterLaplacian: Double
        var subjectBlurScore: Double?
        var subjectInteriorBlurScore: Double?
        var subjectAvailable: Bool
        var subjectMaskSource: String?
        var analysisMs: Int
        var classifierBand: String
        var classifierReasons: [String]
    }

    struct SubjectMeasurements: Equatable {
        var subjectBlurScore: Double
        var subjectInteriorBlurScore: Double
        var rawLegacyInteriorVariance: Double
        var legacyInsetX: Int
        var legacyInsetY: Int
        var legacyBoundaryAdjacentInteriorCount: Int
        var maskSource: String
        var detail: CaptureSubjectDetailAnalyzer.Result
    }

    static func measure(
        pickerOriginal: UIImage,
        importCapImage: UIImage? = nil
    ) -> Measurements? {
        let started = CFAbsoluteTimeGetCurrent()
        guard let raster = CaptureSharpnessKernel.rasterize(pickerOriginal) else { return nil }
        let frame = CaptureSharpnessKernel.measureFrame(raster: raster)
        let tileCombined = CaptureSharpnessKernel.combinedTileScore(
            tileMin: frame.tileMin,
            median: frame.tileMedian,
            tileMax: frame.tileMax
        )
        let adaptiveParity = ImageProcessor.sharpnessScore(pickerOriginal)
        let importCapScore = importCapImage.map { ImageProcessor.sharpnessScore($0) }
        let rawFull = CaptureSharpnessKernel.laplacianStats(raster: raster)?.variance ?? 0
        let rawCenter = CaptureSharpnessKernel.laplacianStats(
            raster: raster,
            region: CaptureSharpnessKernel.centerRegionRect(width: raster.width, height: raster.height)
        )?.variance ?? 0
        let classified = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: CaptureSharpnessKernel.sanitize(frame.fullFrame),
                center: CaptureSharpnessKernel.sanitize(frame.center),
                tileMedian: CaptureSharpnessKernel.sanitize(frame.tileMedian),
                tileMax: CaptureSharpnessKernel.sanitize(frame.tileMax),
                subjectInterior: nil,
                subjectAvailable: false,
                analysisFailed: false
            )
        )
        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())

        return Measurements(
            originalPixelWidth: raster.originalPixelWidth,
            originalPixelHeight: raster.originalPixelHeight,
            analyzedPixelWidth: raster.width,
            analyzedPixelHeight: raster.height,
            orientationRaw: pickerOriginal.imageOrientation.rawValue,
            fullFrameBlurScore: frame.fullFrame,
            centerBlurScore: frame.center,
            tileMinBlurScore: frame.tileMin,
            tileMedianBlurScore: frame.tileMedian,
            tileMaxBlurScore: frame.tileMax,
            tileCombinedBlurScore: tileCombined,
            adaptiveParityBlurScore: adaptiveParity,
            importCapBlurScore: importCapScore,
            rawFullLaplacian: rawFull,
            rawCenterLaplacian: rawCenter,
            subjectBlurScore: nil,
            subjectInteriorBlurScore: nil,
            subjectAvailable: false,
            subjectMaskSource: nil,
            analysisMs: elapsedMs,
            classifierBand: classified.band.rawValue,
            classifierReasons: classified.reasons.map(\.rawValue)
        )
    }

    static func measureSubject(
        pickerOriginal: UIImage,
        importCapImage: UIImage,
        productID: UUID,
        enhancementMode: PhotoEnhancementMode,
        studioAIStrength: StudioAIStrength
    ) -> SubjectMeasurements? {
        guard let raster = CaptureSharpnessKernel.rasterize(pickerOriginal) else { return nil }
        guard let mask = ImageProcessor.cachedForegroundMaskCI(
            productID: productID,
            image: importCapImage,
            mode: enhancementMode,
            strength: studioAIStrength
        ) else { return nil }
        let maskSize = ImageProcessor.normalizedPixelSize(of: importCapImage)
        guard let detailed = CaptureSharpnessKernel.measureSubjectDetailed(
            raster: raster,
            mask: mask,
            maskSourcePixelSize: maskSize
        ) else { return nil }

        // Align the improved interior analysis with the cached mask (3072-capped
        // import image), not the 1200 composited preview and not a new Vision pass.
        let detail = CaptureSubjectDetailAnalyzer.analyze(
            image: importCapImage,
            mask: mask,
            maskSourcePixelSize: maskSize,
            legacyNormalizedSubjectInterior: detailed.scores.subjectInterior
        )

        return SubjectMeasurements(
            subjectBlurScore: detailed.scores.subject,
            subjectInteriorBlurScore: detailed.scores.subjectInterior,
            rawLegacyInteriorVariance: detailed.rawInteriorVariance,
            legacyInsetX: detailed.mask.insetX,
            legacyInsetY: detailed.mask.insetY,
            legacyBoundaryAdjacentInteriorCount: detailed.mask.boundaryAdjacentInteriorCount,
            maskSource: "visionCache",
            detail: detail
        )
    }
}
#endif
