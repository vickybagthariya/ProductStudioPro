#if DEBUG
import UIKit

enum CaptureSharpnessCalibrationTesterLabel: String, Codable, CaseIterable, Identifiable {
    case unclassified
    case testerMarkedSharp
    case testerMarkedSoft

    var id: String { rawValue }

    var title: String {
        switch self {
        case .unclassified: return "Unclassified"
        case .testerMarkedSharp: return "Sharp"
        case .testerMarkedSoft: return "Soft"
        }
    }
}

/// DEBUG-only capture sharpness calibration records tied to Capture Quality Compare bundles.
enum CaptureSharpnessCalibration {
    struct Record: Codable, Equatable, Identifiable {
        var captureID: UUID
        var productID: UUID?
        var captureSource: String
        var createdAt: Date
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
        var rawFullLaplacian: Double? = nil
        var rawCenterLaplacian: Double? = nil
        var subjectBlurScore: Double?
        var subjectInteriorBlurScore: Double?
        var rawLegacyInteriorVariance: Double? = nil
        var legacyInsetX: Int? = nil
        var legacyInsetY: Int? = nil
        var legacyBoundaryAdjacentInteriorCount: Int? = nil
        var subjectAvailable: Bool
        var subjectMaskSource: String?
        var analysisMs: Int
        var testerLabel: CaptureSharpnessCalibrationTesterLabel
        var classifierBand: String?
        var classifierReasons: [String]?
        var subjectCropWidth: Int? = nil
        var subjectCropHeight: Int? = nil
        var subjectOccupancy: Double? = nil
        var validInteriorPixels: Int? = nil
        var rawSubjectLaplacian: Double? = nil
        var rawTenengrad: Double? = nil
        var coarseLaplacian: Double? = nil
        var coarseTenengrad: Double? = nil
        var highFrequencyRetention: Double? = nil
        var detailClassification: String? = nil
        var detailAnalysisMs: Int? = nil

        var id: UUID { captureID }
    }

    private static let recordFileName = "sharpness.json"
    private static let ioQueue = DispatchQueue(label: "com.productstudiopro.capture-sharpness", qos: .utility)

    // MARK: - Capture hook (non-blocking)

    static func recordCapture(
        captureID: UUID,
        pickerOriginal: UIImage,
        importCapImage: UIImage?,
        source: String
    ) {
        ioQueue.async {
            guard let measurements = CaptureSharpnessDiagnostics.measure(
                pickerOriginal: pickerOriginal,
                importCapImage: importCapImage
            ) else {
                NSLog("[CaptureSharpness] capture=%@ source=%@ ERROR=measure_failed", captureID.uuidString, source)
                return
            }

            let record = Record(
                captureID: captureID,
                productID: nil,
                captureSource: source,
                createdAt: Date(),
                originalPixelWidth: measurements.originalPixelWidth,
                originalPixelHeight: measurements.originalPixelHeight,
                analyzedPixelWidth: measurements.analyzedPixelWidth,
                analyzedPixelHeight: measurements.analyzedPixelHeight,
                orientationRaw: measurements.orientationRaw,
                fullFrameBlurScore: measurements.fullFrameBlurScore,
                centerBlurScore: measurements.centerBlurScore,
                tileMinBlurScore: measurements.tileMinBlurScore,
                tileMedianBlurScore: measurements.tileMedianBlurScore,
                tileMaxBlurScore: measurements.tileMaxBlurScore,
                tileCombinedBlurScore: measurements.tileCombinedBlurScore,
                adaptiveParityBlurScore: measurements.adaptiveParityBlurScore,
                importCapBlurScore: measurements.importCapBlurScore,
                rawFullLaplacian: measurements.rawFullLaplacian,
                rawCenterLaplacian: measurements.rawCenterLaplacian,
                subjectBlurScore: nil,
                subjectInteriorBlurScore: nil,
                subjectAvailable: false,
                subjectMaskSource: nil,
                analysisMs: measurements.analysisMs,
                testerLabel: .unclassified,
                classifierBand: measurements.classifierBand,
                classifierReasons: measurements.classifierReasons
            )
            persist(record)
            logRecord(record)
        }
    }

    /// After processing produces a Vision mask (cache hit), refine subject-region scores on the picker original.
    static func completeSubjectAnalysis(
        captureID: UUID,
        productID: UUID,
        pickerOriginal: UIImage,
        importCapImage: UIImage,
        enhancementMode: PhotoEnhancementMode,
        studioAIStrength: StudioAIStrength
    ) {
        ioQueue.async {
            applySubjectAnalysis(
                captureID: captureID,
                productID: productID,
                pickerOriginal: pickerOriginal,
                importCapImage: importCapImage,
                enhancementMode: enhancementMode,
                studioAIStrength: studioAIStrength
            )
        }
    }

    /// Resolves capture bundle via product index written by CaptureForensics.bindProduct.
    static func completeSubjectAnalysis(
        productID: UUID,
        pickerOriginal: UIImage,
        importCapImage: UIImage,
        enhancementMode: PhotoEnhancementMode,
        studioAIStrength: StudioAIStrength
    ) {
        ioQueue.async {
            guard let captureID = CaptureForensics.captureID(forProductID: productID) else {
                NSLog(
                    "[CaptureSharpness] product=%@ WARN=no_capture_bundle_for_subject",
                    productID.uuidString
                )
                return
            }
            applySubjectAnalysis(
                captureID: captureID,
                productID: productID,
                pickerOriginal: pickerOriginal,
                importCapImage: importCapImage,
                enhancementMode: enhancementMode,
                studioAIStrength: studioAIStrength
            )
        }
    }

    private static func applySubjectAnalysis(
        captureID: UUID,
        productID: UUID,
        pickerOriginal: UIImage,
        importCapImage: UIImage,
        enhancementMode: PhotoEnhancementMode,
        studioAIStrength: StudioAIStrength
    ) {
        guard var record = load(captureID: captureID) else {
            NSLog(
                "[CaptureSharpness] capture=%@ product=%@ WARN=missing_record_for_subject",
                captureID.uuidString,
                productID.uuidString
            )
            return
        }
        guard let subject = CaptureSharpnessDiagnostics.measureSubject(
            pickerOriginal: pickerOriginal,
            importCapImage: importCapImage,
            productID: productID,
            enhancementMode: enhancementMode,
            studioAIStrength: studioAIStrength
        ) else {
            record.productID = productID
            record.subjectAvailable = false
            persist(record)
            logRecord(record, note: "subject=unavailable")
            return
        }

        record.productID = productID
        record.subjectBlurScore = subject.subjectBlurScore
        record.subjectInteriorBlurScore = subject.subjectInteriorBlurScore
        record.rawLegacyInteriorVariance = subject.rawLegacyInteriorVariance
        record.legacyInsetX = subject.legacyInsetX
        record.legacyInsetY = subject.legacyInsetY
        record.legacyBoundaryAdjacentInteriorCount = subject.legacyBoundaryAdjacentInteriorCount
        record.subjectAvailable = true
        record.subjectMaskSource = subject.maskSource
        applyDetail(subject.detail, to: &record)
        let classified = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: CaptureSharpnessKernel.sanitize(record.fullFrameBlurScore),
                center: CaptureSharpnessKernel.sanitize(record.centerBlurScore),
                tileMedian: CaptureSharpnessKernel.sanitize(record.tileMedianBlurScore),
                tileMax: CaptureSharpnessKernel.sanitize(record.tileMaxBlurScore),
                subjectInterior: CaptureSharpnessKernel.sanitize(subject.subjectInteriorBlurScore),
                subjectAvailable: true,
                analysisFailed: false
            )
        )
        record.classifierBand = classified.band.rawValue
        record.classifierReasons = classified.reasons.map(\.rawValue)
        persist(record)
        logRecord(record)
    }

    // MARK: - Tester labels

    static func setTesterLabel(_ label: CaptureSharpnessCalibrationTesterLabel, captureID: UUID) {
        ioQueue.async {
            guard var record = load(captureID: captureID) else { return }
            record.testerLabel = label
            persist(record)
            logRecord(record)
        }
    }

    static func setTesterLabel(_ label: CaptureSharpnessCalibrationTesterLabel, productID: UUID) {
        ioQueue.async {
            guard let captureID = CaptureForensics.captureID(forProductID: productID),
                  var record = load(captureID: captureID) else { return }
            record.testerLabel = label
            persist(record)
            logRecord(record)
        }
    }

    // MARK: - Lookup

    static func record(forCaptureID captureID: UUID) -> Record? {
        ioQueue.sync { load(captureID: captureID) }
    }

    static func record(forProductID productID: UUID) -> Record? {
        guard let captureID = CaptureForensics.captureID(forProductID: productID) else { return nil }
        return record(forCaptureID: captureID)
    }

    static func recentRecords(limit: Int = 12) -> [Record] {
        ioQueue.sync {
            CaptureForensics.recentPacks()
                .prefix(limit)
                .compactMap { pack in load(captureID: pack.meta.captureID) }
        }
    }

    // MARK: - Disk

    private static func bundleDirectory(_ captureID: UUID) -> URL {
        CaptureForensics.bundleDirectoryURL(for: captureID)
    }

    private static func persist(_ record: Record) {
        let url = bundleDirectory(record.captureID).appendingPathComponent(recordFileName)
        if let data = try? JSONEncoder().encode(record) {
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func load(captureID: UUID) -> Record? {
        let url = bundleDirectory(captureID).appendingPathComponent(recordFileName)
        guard let data = try? Data(contentsOf: url),
              let record = try? JSONDecoder().decode(Record.self, from: data) else { return nil }
        return record
    }

    private static func logRecord(_ record: Record, note: String? = nil) {
        let subjectScore = record.subjectBlurScore.map { String(format: "%.3f", $0) } ?? "n/a"
        let subjectInterior = record.subjectInteriorBlurScore.map { String(format: "%.3f", $0) } ?? "n/a"
        let importCap = record.importCapBlurScore.map { String(format: "%.3f", $0) } ?? "n/a"
        let rawFull = record.rawFullLaplacian.map { String(format: "%.4f", $0) } ?? "n/a"
        let rawCenter = record.rawCenterLaplacian.map { String(format: "%.4f", $0) } ?? "n/a"
        var line = String(
            format: "[CaptureSharpness] capture=%@ source=%@ original=%dx%d analyzed=%dx%d full=%.3f center=%.3f tilesMin=%.3f tilesMed=%.3f tilesMax=%.3f tileCombined=%.3f adaptiveParity=%.3f importCap=%@ rawFull=%@ rawCenter=%@ subject=%@ subjectInterior=%@ subjectAvailable=%@ label=%@ analysisMs=%d",
            record.captureID.uuidString,
            record.captureSource,
            record.originalPixelWidth,
            record.originalPixelHeight,
            record.analyzedPixelWidth,
            record.analyzedPixelHeight,
            record.fullFrameBlurScore,
            record.centerBlurScore,
            record.tileMinBlurScore,
            record.tileMedianBlurScore,
            record.tileMaxBlurScore,
            record.tileCombinedBlurScore,
            record.adaptiveParityBlurScore,
            importCap,
            rawFull,
            rawCenter,
            subjectScore,
            subjectInterior,
            record.subjectAvailable ? "true" : "false",
            record.testerLabel.rawValue,
            record.analysisMs
        )
        if let note { line += " note=\(note)" }
        if let productID = record.productID {
            line += " product=\(productID.uuidString)"
        }
        if let mask = record.subjectMaskSource {
            line += " mask=\(mask)"
        }
        NSLog("%@", line)
        logDetail(record)
        if let band = record.classifierBand {
            NSLog(
                "[CaptureSharpness] classification=%@ classifierVersion=%d reasons=[%@]",
                band,
                CaptureQualityClassifier.version,
                record.classifierReasons?.joined(separator: ",") ?? ""
            )
            let calibration: String
            switch (record.testerLabel, band) {
            case (.testerMarkedSharp, "clearlySoft"):
                calibration = "mismatch falsePositiveCandidate=true"
            case (.testerMarkedSoft, "clearlySharp"), (.testerMarkedSoft, "uncertain"):
                calibration = "mismatch falseNegativeCandidate=\(band == "uncertain" ? "true" : "true")"
            case (.testerMarkedSharp, "clearlySharp"), (.testerMarkedSoft, "clearlySoft"):
                calibration = "match"
            case (.testerMarkedSharp, "uncertain"):
                calibration = "uncertain vs testerSharp"
            default:
                calibration = "tester=\(record.testerLabel.rawValue)"
            }
            NSLog(
                "[CaptureSharpness] calibration tester=%@ classifier=%@ %@",
                record.testerLabel.rawValue,
                band,
                calibration
            )
        }
    }

    private static func applyDetail(_ detail: CaptureSubjectDetailAnalyzer.Result, to record: inout Record) {
        record.subjectCropWidth = detail.subjectCropWidth
        record.subjectCropHeight = detail.subjectCropHeight
        record.subjectOccupancy = detail.subjectOccupancy
        record.validInteriorPixels = detail.validInteriorPixels
        record.rawSubjectLaplacian = detail.rawLaplacian
        record.rawTenengrad = detail.rawTenengrad
        record.coarseLaplacian = detail.coarseLaplacian
        record.coarseTenengrad = detail.coarseTenengrad
        record.highFrequencyRetention = detail.highFrequencyRetention
        record.detailClassification = detail.detailClassification.rawValue
        record.detailAnalysisMs = detail.analysisMs
    }

    private static func logDetail(_ record: Record) {
        guard record.detailClassification != nil || record.subjectAvailable else { return }
        let occupancy = record.subjectOccupancy.map { String(format: "%.3f", $0) } ?? "n/a"
        let rawLap = record.rawSubjectLaplacian.map { String(format: "%.4f", $0) } ?? "n/a"
        let rawTen = record.rawTenengrad.map { String(format: "%.4f", $0) } ?? "n/a"
        let retention = record.highFrequencyRetention.map { String(format: "%.3f", $0) } ?? "n/a"
        let legacy = record.subjectInteriorBlurScore.map { String(format: "%.3f", $0) } ?? "n/a"
        let cropW = record.subjectCropWidth ?? 0
        let cropH = record.subjectCropHeight ?? 0
        let pixels = record.validInteriorPixels ?? 0
        NSLog(
            "[CaptureSharpnessDetail] capture=%@ subjectCrop=%dx%d subjectOccupancy=%@ validInteriorPixels=%d rawLaplacian=%@ rawTenengrad=%@ highFrequencyRetention=%@ normalizedLegacySubject=%@ detailClassification=%@ analysisMs=%d",
            record.captureID.uuidString,
            cropW,
            cropH,
            occupancy,
            pixels,
            rawLap,
            rawTen,
            retention,
            legacy,
            record.detailClassification ?? "unavailable",
            record.detailAnalysisMs ?? 0
        )
        if let rawLegacy = record.rawLegacyInteriorVariance, let insetX = record.legacyInsetX, let insetY = record.legacyInsetY {
            NSLog(
                "[CaptureSharpnessDetail] capture=%@ legacyRawInteriorVariance=%.4f legacyInset=%dx%d boundaryAdjacentInterior=%d rawFullLaplacian=%@ rawCenterLaplacian=%@",
                record.captureID.uuidString,
                rawLegacy,
                insetX,
                insetY,
                record.legacyBoundaryAdjacentInteriorCount ?? 0,
                record.rawFullLaplacian.map { String(format: "%.4f", $0) } ?? "n/a",
                record.rawCenterLaplacian.map { String(format: "%.4f", $0) } ?? "n/a"
            )
        }
    }
}
#endif
