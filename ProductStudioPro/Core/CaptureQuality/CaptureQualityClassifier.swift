import Foundation

/// Versioned conservative capture-sharpness classifier.
/// Never uses AdaptiveImageProfile.isSoft (0.48) by itself.
/// Pass 2.1 adds subject-detail calibration measurements but does **not** activate v3.
enum CaptureQualityClassifier {
    static let version = 2

    enum Reason: String, Equatable {
        case globalSevereAgreement
        case subjectLow
        case fullLow
        case centerLow
        case tileMedianLow
        case metricsDisagree
        case analysisFailed
        case nonfiniteScores
        case strongAgreementSharp
    }

    struct Thresholds: Equatable {
        /// Global severe-blur route — ignores inflated subject-interior scores.
        var globalFullFrameClearlySoft: Double = 0.22
        var globalCenterClearlySoft: Double = 0.55
        var globalTileMedianClearlySoft: Double = 0.18
        var globalTileMaxClearlySoft: Double = 0.75

        /// With subject-interior measurement.
        var subjectInteriorClearlySoft: Double = 0.30
        var minFullOrCenterClearlySoft: Double = 0.40
        var tileMedianClearlySoft: Double = 0.35

        /// Subject unavailable — stronger agreement required.
        var fullFrameClearlySoftNoSubject: Double = 0.25
        var centerClearlySoftNoSubject: Double = 0.30
        var tileMedianClearlySoftNoSubject: Double = 0.25

        /// Optional clearly-sharp band. Requires regional agreement, not only saturated 1.000 values.
        var subjectInteriorClearlySharp: Double = 0.85
        var minFullAndCenterClearlySharp: Double = 0.80
        var tileMedianClearlySharp: Double = 0.70
        var maxSaturatedShareForSharp: Int = 2
    }

    struct Input: Equatable {
        var fullFrame: Double?
        var center: Double?
        var tileMedian: Double?
        var tileMax: Double?
        var subjectInterior: Double?
        var subjectAvailable: Bool
        var analysisFailed: Bool
    }

    struct Result: Equatable {
        var band: CaptureQualitySnapshot.ConfidenceBand
        var reasons: [Reason]
        var diagnosticsVersion: Int
    }

    static let current = Thresholds()

    /// Route order: unavailable → globalSevereAgreement → subjectSevereAgreement
    /// → noSubjectSevereAgreement → clearlySharp → uncertain.
    static func classify(_ input: Input, thresholds: Thresholds = current) -> Result {
        if input.analysisFailed {
            return Result(band: .unavailable, reasons: [.analysisFailed], diagnosticsVersion: version)
        }

        let full = sanitized(input.fullFrame)
        let center = sanitized(input.center)
        let tileMedian = sanitized(input.tileMedian)
        let tileMax = sanitized(input.tileMax)
        let subjectInterior = sanitized(input.subjectInterior)

        if full == nil || center == nil || tileMedian == nil {
            return Result(band: .unavailable, reasons: [.nonfiniteScores], diagnosticsVersion: version)
        }
        if input.subjectAvailable, subjectInterior == nil {
            return Result(band: .unavailable, reasons: [.nonfiniteScores], diagnosticsVersion: version)
        }

        let fullScore = full!
        let centerScore = center!
        let tileScore = tileMedian!

        if isGlobalSevereBlur(
            fullFrame: fullScore,
            center: centerScore,
            tileMedian: tileScore,
            tileMax: tileMax,
            thresholds: thresholds
        ) {
            return Result(band: .clearlySoft, reasons: [.globalSevereAgreement], diagnosticsVersion: version)
        }

        if input.subjectAvailable, let subjectScore = subjectInterior {
            if isClearlySoftWithSubject(
                subjectInterior: subjectScore,
                fullFrame: fullScore,
                center: centerScore,
                tileMedian: tileScore,
                thresholds: thresholds
            ) {
                var reasons: [Reason] = []
                if subjectScore <= thresholds.subjectInteriorClearlySoft { reasons.append(.subjectLow) }
                if min(fullScore, centerScore) <= thresholds.minFullOrCenterClearlySoft {
                    if fullScore <= thresholds.minFullOrCenterClearlySoft { reasons.append(.fullLow) }
                    if centerScore <= thresholds.minFullOrCenterClearlySoft { reasons.append(.centerLow) }
                }
                if tileScore <= thresholds.tileMedianClearlySoft { reasons.append(.tileMedianLow) }
                return Result(band: .clearlySoft, reasons: reasons, diagnosticsVersion: version)
            }
            if isClearlySharp(
                subjectInterior: subjectScore,
                subjectAvailable: true,
                fullFrame: fullScore,
                center: centerScore,
                tileMedian: tileScore,
                thresholds: thresholds
            ) {
                return Result(band: .clearlySharp, reasons: [.strongAgreementSharp], diagnosticsVersion: version)
            }
            return Result(band: .uncertain, reasons: [.metricsDisagree], diagnosticsVersion: version)
        }

        if isClearlySoftWithoutSubject(
            fullFrame: fullScore,
            center: centerScore,
            tileMedian: tileScore,
            thresholds: thresholds
        ) {
            var reasons: [Reason] = []
            if fullScore <= thresholds.fullFrameClearlySoftNoSubject { reasons.append(.fullLow) }
            if centerScore <= thresholds.centerClearlySoftNoSubject { reasons.append(.centerLow) }
            if tileScore <= thresholds.tileMedianClearlySoftNoSubject { reasons.append(.tileMedianLow) }
            return Result(band: .clearlySoft, reasons: reasons, diagnosticsVersion: version)
        }
        if isClearlySharp(
            subjectInterior: nil,
            subjectAvailable: false,
            fullFrame: fullScore,
            center: centerScore,
            tileMedian: tileScore,
            thresholds: thresholds
        ) {
            return Result(band: .clearlySharp, reasons: [.strongAgreementSharp], diagnosticsVersion: version)
        }
        return Result(band: .uncertain, reasons: [.metricsDisagree], diagnosticsVersion: version)
    }

    private static func sanitized(_ value: Double?) -> Double? {
        guard let value else { return nil }
        return CaptureSharpnessKernel.sanitize(value)
    }

    /// Missing `tileMax` cannot qualify — v1 snapshots and failed regional analysis stay out.
    private static func isGlobalSevereBlur(
        fullFrame: Double,
        center: Double,
        tileMedian: Double,
        tileMax: Double?,
        thresholds: Thresholds
    ) -> Bool {
        guard let tileMax else { return false }
        return fullFrame <= thresholds.globalFullFrameClearlySoft
            && center <= thresholds.globalCenterClearlySoft
            && tileMedian <= thresholds.globalTileMedianClearlySoft
            && tileMax <= thresholds.globalTileMaxClearlySoft
    }

    private static func isClearlySoftWithSubject(
        subjectInterior: Double,
        fullFrame: Double,
        center: Double,
        tileMedian: Double,
        thresholds: Thresholds
    ) -> Bool {
        let subjectLow = subjectInterior <= thresholds.subjectInteriorClearlySoft
        let supportingFrame = min(fullFrame, center) <= thresholds.minFullOrCenterClearlySoft
        let supportingTiles = tileMedian <= thresholds.tileMedianClearlySoft
        return subjectLow && supportingFrame && supportingTiles
    }

    private static func isClearlySoftWithoutSubject(
        fullFrame: Double,
        center: Double,
        tileMedian: Double,
        thresholds: Thresholds
    ) -> Bool {
        fullFrame <= thresholds.fullFrameClearlySoftNoSubject
            && center <= thresholds.centerClearlySoftNoSubject
            && tileMedian <= thresholds.tileMedianClearlySoftNoSubject
    }

    private static func isClearlySharp(
        subjectInterior: Double?,
        subjectAvailable: Bool,
        fullFrame: Double,
        center: Double,
        tileMedian: Double,
        thresholds: Thresholds
    ) -> Bool {
        let saturatedCount = [fullFrame, center, tileMedian, subjectInterior ?? 0]
            .prefix(subjectAvailable ? 4 : 3)
            .filter { $0 >= 0.999 }
            .count
        if saturatedCount > thresholds.maxSaturatedShareForSharp,
           tileMedian < thresholds.tileMedianClearlySharp {
            return false
        }
        let frameStrong = min(fullFrame, center) >= thresholds.minFullAndCenterClearlySharp
        let tilesStrong = tileMedian >= thresholds.tileMedianClearlySharp
        if subjectAvailable {
            guard let subjectInterior, subjectInterior >= thresholds.subjectInteriorClearlySharp else {
                return false
            }
        }
        return frameStrong && tilesStrong
    }
}
