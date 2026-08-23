import UIKit

/// Off-main-thread production capture-quality analysis.
/// Rasterizes a bounded image immediately so full-resolution bitmaps are not retained on the analysis queue.
enum CaptureQualityAnalyzer {
    private static let queue = DispatchQueue(label: "com.productstudiopro.capture-quality", qos: .utility)

    struct Request {
        var analysisID: UUID
        var captureRevision: Int
        var source: CaptureQualitySource
        var analysisImage: UIImage
        var productID: UUID?
        var enhancementMode: PhotoEnhancementMode
        var studioAIStrength: StudioAIStrength
        var allowSubjectCache: Bool
        var userChoseUseAnyway: Bool
    }

    static func analyze(
        _ request: Request,
        completion: @escaping (_ analysisID: UUID, _ revision: Int, _ snapshot: CaptureQualitySnapshot) -> Void
    ) {
        let analysisID = request.analysisID
        let revision = request.captureRevision
        let source = request.source
        let productID = request.productID
        let enhancementMode = request.enhancementMode
        let studioAIStrength = request.studioAIStrength
        let allowSubject = request.allowSubjectCache
        let useAnyway = request.userChoseUseAnyway
        let image = request.analysisImage

        queue.async {
            let snapshot = run(
                image: image,
                revision: revision,
                source: source,
                productID: productID,
                enhancementMode: enhancementMode,
                studioAIStrength: studioAIStrength,
                allowSubjectCache: allowSubject,
                userChoseUseAnyway: useAnyway
            )
            DispatchQueue.main.async {
                completion(analysisID, revision, snapshot)
            }
        }
    }

    private static func run(
        image: UIImage,
        revision: Int,
        source: CaptureQualitySource,
        productID: UUID?,
        enhancementMode: PhotoEnhancementMode,
        studioAIStrength: StudioAIStrength,
        allowSubjectCache: Bool,
        userChoseUseAnyway: Bool
    ) -> CaptureQualitySnapshot {
        let started = CFAbsoluteTimeGetCurrent()
        guard let raster = CaptureSharpnessKernel.rasterize(image) else {
            return .unavailable(revision: revision, source: source, userChoseUseAnyway: userChoseUseAnyway)
        }

        let frame = CaptureSharpnessKernel.measureFrame(raster: raster)
        var subjectInterior: Double?
        var subjectAvailable = false

        if allowSubjectCache, let productID {
            if let cached = ImageProcessor.cachedForegroundMaskCI(
                productID: productID,
                image: image,
                mode: enhancementMode,
                strength: studioAIStrength
            ),
               let subject = CaptureSharpnessKernel.measureSubject(
                raster: raster,
                mask: cached,
                maskSourcePixelSize: ImageProcessor.normalizedPixelSize(of: image)
               ) {
                subjectInterior = CaptureSharpnessKernel.sanitize(subject.subjectInterior)
                subjectAvailable = subjectInterior != nil
            }
        }

        let classified = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: CaptureSharpnessKernel.sanitize(frame.fullFrame),
                center: CaptureSharpnessKernel.sanitize(frame.center),
                tileMedian: CaptureSharpnessKernel.sanitize(frame.tileMedian),
                tileMax: CaptureSharpnessKernel.sanitize(frame.tileMax),
                subjectInterior: subjectInterior,
                subjectAvailable: subjectAvailable,
                analysisFailed: false
            )
        )

        let elapsedMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        #if DEBUG
        NSLog(
            "[CaptureSharpness] classification=%@ classifierVersion=%d reasons=[%@] analysisMs=%d revision=%d subjectAvailable=%@",
            classified.band.rawValue,
            classified.diagnosticsVersion,
            classified.reasons.map(\.rawValue).joined(separator: ","),
            elapsedMs,
            revision,
            subjectAvailable ? "true" : "false"
        )
        #endif
        _ = elapsedMs

        return CaptureQualitySnapshot(
            diagnosticsVersion: classified.diagnosticsVersion,
            measuredAt: Date(),
            captureRevision: revision,
            captureSource: source,
            confidenceBand: classified.band,
            fullFrameScore: CaptureSharpnessKernel.sanitize(frame.fullFrame),
            centerScore: CaptureSharpnessKernel.sanitize(frame.center),
            subjectInteriorScore: subjectInterior,
            tileMedianScore: CaptureSharpnessKernel.sanitize(frame.tileMedian),
            tileMaxScore: CaptureSharpnessKernel.sanitize(frame.tileMax),
            subjectMeasurementAvailable: subjectAvailable,
            userChoseUseAnyway: userChoseUseAnyway
        )
    }
}
