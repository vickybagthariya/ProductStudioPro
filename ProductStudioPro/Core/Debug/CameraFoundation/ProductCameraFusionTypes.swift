#if DEBUG
import CoreGraphics
import Foundation
import UIKit

/// Gate 3B fusion outcome. `fusionImproved` is the only accepted success.
/// Gate 3B.3 quality classes map onto these values; `fusion-analysis.json` also stores the
/// unambiguous quality class/reason so a conservative rejection is never implied as acceptance.
enum ProductCameraFusionClassification: String, Equatable, Sendable, Codable {
    case fusionImproved
    case fusionNoMeaningfulGain
    case fusionRejectedAlignment
    case fusionRejectedArtifacts
    case fusionRejectedSharpnessRegression
    case fusionRejectedBackgroundChange
    case fusionRejectedRegistrationRisk
    case fusionUnavailable
    case fusionFailed
}

/// DEBUG quality-stage decision. `fusionAccepted` is the only quality success; it maps to `fusionImproved`.
enum ProductCameraFusionQualityClass: String, Equatable, Sendable, Codable {
    case fusionAccepted
    case fusionNoMeaningfulGain
    case fusionRejectedSharpnessRegression
    case fusionRejectedArtifacts
    case fusionRejectedBackgroundChange
    case fusionRejectedRegistrationRisk
    case fusionFailed

    var fusionClassification: ProductCameraFusionClassification {
        switch self {
        case .fusionAccepted: return .fusionImproved
        case .fusionNoMeaningfulGain: return .fusionNoMeaningfulGain
        case .fusionRejectedSharpnessRegression: return .fusionRejectedSharpnessRegression
        case .fusionRejectedArtifacts: return .fusionRejectedArtifacts
        case .fusionRejectedBackgroundChange: return .fusionRejectedBackgroundChange
        case .fusionRejectedRegistrationRisk: return .fusionRejectedRegistrationRisk
        case .fusionFailed: return .fusionFailed
        }
    }
}

/// Canonical internal fusion geometry.
///
/// Orientation is baked into pixels. JPEG metadata is `.up` / absent.
/// Origin is top-left; +x right; +y down. Width/height are the oriented raster.
/// Subject mask, registration translations, focus map, fused render, validation
/// proxies, quality metrics, quality map, and matched crops all refer to this space
/// (proxies are uniform nearest-neighbor scales of it).
enum ProductCameraFusionWorkingSpace {
    static let name = "canonicalFusionWorking"
}

enum ProductCameraFusionStage: String, Equatable, Sendable {
    case idle
    case begin
    case subjectMask
    case register
    case focusMap
    case render
    case encode
    case validate
    case quality
    case sharpnessLoss
    case effectiveness
    case focusMapAB
    case subjectMaskAB
    case fallbackPackage
    case cleanup
    case watchdog
}

/// Policy v3. Translation-only registration. Confidence >= 0.40 with no rounding.
struct ProductCameraFusionPolicy: Equatable, Sendable, Codable {
    var version: Int
    var registrationProxyMaxLongEdge: Int
    var workingMaxLongEdge: Int
    var contactSheetMaxLongEdge: Int
    var validationProxyMaxLongEdge: Int
    var mapGrid: Int
    var weightMapSize: Int
    /// Maximum |translation| in registration-proxy pixels.
    var maxTranslationPx: Double
    var minRegistrationConfidence: Double
    var minResidualImprovement: Double
    var maxLocalDisagreementPx: Double
    var localBlockGrid: Int
    var minDistinctLensDelta: Float
    var weakAdvantageEpsilon: Double
    var productWeight: Double
    var minIslandCellsProduct: Int
    var minIslandCellsBackground: Int
    /// Feather radius in working pixels at `workingMaxLongEdge`; scaled with output size.
    var featherRadiusWorkingPx: Double
    var maxBlackGapProductPercent: Double
    var minProductCoverageGain: Double
    var maxGlobalQualityDrop: Double
    var maxMeanAbsExposureDelta: Double
    var maxGridSeamRatio: Double
    var maxBackgroundReplacementPercent: Double
    var maxGhostEdgeScore: Double
    var minInlierCoverage: Double

    static let version = 3

    static let v3 = ProductCameraFusionPolicy(
        version: 3,
        registrationProxyMaxLongEdge: 512,
        workingMaxLongEdge: 3072,
        contactSheetMaxLongEdge: 256,
        validationProxyMaxLongEdge: 512,
        mapGrid: 32,
        weightMapSize: 128,
        maxTranslationPx: 48,
        minRegistrationConfidence: 0.40,
        minResidualImprovement: 0.0,
        maxLocalDisagreementPx: 2.5,
        localBlockGrid: 3,
        minDistinctLensDelta: 0.025,
        weakAdvantageEpsilon: 0.040,
        productWeight: 2.40,
        minIslandCellsProduct: 2,
        minIslandCellsBackground: 4,
        featherRadiusWorkingPx: 24,
        maxBlackGapProductPercent: 0.020,
        minProductCoverageGain: 0.050,
        maxGlobalQualityDrop: 0.080,
        maxMeanAbsExposureDelta: 0.060,
        maxGridSeamRatio: 1.65,
        maxBackgroundReplacementPercent: 0.12,
        maxGhostEdgeScore: 0.18,
        minInlierCoverage: 0.45
    )

    static let current = v3

    /// Documented rule: `confidence >= 0.40`. Compare the raw Double; do not round.
    func acceptsRegistrationConfidence(_ value: Double) -> Bool {
        value >= minRegistrationConfidence
    }
}

/// Gate 3B.2a watchdog. Versioned monotonic deadlines. Does not change fusion quality thresholds.
struct ProductCameraFusionTimeoutPolicy: Equatable, Sendable {
    var version: Int
    var overallSeconds: TimeInterval
    var validationSeconds: TimeInterval
    var packagingSeconds: TimeInterval
    var proxySeconds: TimeInterval
    /// Independent DEBUG budget after quality. Does not extend core fusion safety.
    var diagnosticsSeconds: TimeInterval

    init(
        version: Int,
        overallSeconds: TimeInterval,
        validationSeconds: TimeInterval,
        packagingSeconds: TimeInterval,
        proxySeconds: TimeInterval,
        diagnosticsSeconds: TimeInterval = 20
    ) {
        self.version = version
        self.overallSeconds = overallSeconds
        self.validationSeconds = validationSeconds
        self.packagingSeconds = packagingSeconds
        self.proxySeconds = proxySeconds
        self.diagnosticsSeconds = diagnosticsSeconds
    }

    static let version = 1

    static let v1 = ProductCameraFusionTimeoutPolicy(
        version: 1,
        overallSeconds: 20,
        validationSeconds: 8,
        packagingSeconds: 22,
        proxySeconds: 4,
        diagnosticsSeconds: 20
    )

    static let current = v1
}

/// Translation-only mapping.
/// Coordinate space: CGImage / Vision, origin top-left, +x right, +y down.
/// `candidatePx = referencePx - translation`.
/// Working translation is proxy translation scaled **once** by (workingSize / proxySize).
struct ProductCameraFusionTransform: Equatable, Sendable, Codable {
    var method: String
    var translationProxyX: Double
    var translationProxyY: Double
    var translationWorkingX: Double
    var translationWorkingY: Double
    var proxyWidth: Int
    var proxyHeight: Int
    var workingWidth: Int
    var workingHeight: Int
    var residualBefore: Double
    var residualAfter: Double
    var edgeAgreement: Double
    var inlierCoverage: Double
    var residualImprovement: Double
    var confidence: Double
    var accepted: Bool
    var rejectionReason: String?

    static func identity(proxyWidth: Int, proxyHeight: Int, workingWidth: Int = 0, workingHeight: Int = 0) -> ProductCameraFusionTransform {
        ProductCameraFusionTransform(
            method: "identity",
            translationProxyX: 0,
            translationProxyY: 0,
            translationWorkingX: 0,
            translationWorkingY: 0,
            proxyWidth: proxyWidth,
            proxyHeight: proxyHeight,
            workingWidth: workingWidth == 0 ? proxyWidth : workingWidth,
            workingHeight: workingHeight == 0 ? proxyHeight : workingHeight,
            residualBefore: 0,
            residualAfter: 0,
            edgeAgreement: 1,
            inlierCoverage: 1,
            residualImprovement: 0,
            confidence: 1,
            accepted: true,
            rejectionReason: nil
        )
    }

    static func proxyTranslation(
        _ x: Double,
        _ y: Double,
        proxyWidth: Int,
        proxyHeight: Int,
        accepted: Bool = true,
        reason: String? = nil,
        confidence: Double = 0.8
    ) -> ProductCameraFusionTransform {
        var transform = ProductCameraFusionTransform(
            method: "proxyTranslation",
            translationProxyX: x,
            translationProxyY: y,
            translationWorkingX: x,
            translationWorkingY: y,
            proxyWidth: proxyWidth,
            proxyHeight: proxyHeight,
            workingWidth: proxyWidth,
            workingHeight: proxyHeight,
            residualBefore: 0,
            residualAfter: 0,
            edgeAgreement: 1,
            inlierCoverage: 1,
            residualImprovement: 0,
            confidence: confidence,
            accepted: accepted,
            rejectionReason: reason
        )
        transform.resolveWorking(width: proxyWidth, height: proxyHeight)
        return transform
    }

    /// Scale proxy translation into the render/working image exactly once.
    /// `workingPx = proxyPx * (workingSize / proxySize)`.
    mutating func resolveWorking(width: Int, height: Int) {
        workingWidth = max(width, 1)
        workingHeight = max(height, 1)
        let sx = proxyWidth > 0 ? Double(workingWidth) / Double(proxyWidth) : 1
        let sy = proxyHeight > 0 ? Double(workingHeight) / Double(proxyHeight) : 1
        translationWorkingX = translationProxyX * sx
        translationWorkingY = translationProxyY * sy
    }

    func resolved(toWidth width: Int, height: Int) -> ProductCameraFusionTransform {
        var copy = self
        copy.resolveWorking(width: width, height: height)
        return copy
    }

    /// Sample location in the candidate for a BEST_SINGLE (reference) pixel.
    func candidatePixel(referenceX: Double, referenceY: Double) -> (Double, Double) {
        (referenceX - translationWorkingX, referenceY - translationWorkingY)
    }
}

struct ProductCameraFusionCandidateDecision: Equatable, Sendable, Codable {
    var captureID: UUID
    var role: ProductCameraBracketRole
    var classification: ProductCameraBracketClassification
    var accepted: Bool
    var reason: String
    var actualLensPosition: Float
}

struct ProductCameraFusionPlan: Equatable, Sendable {
    var bestSingle: ProductCameraBracketFrameRecord?
    var eligible: [ProductCameraBracketFrameRecord]
    var decisions: [ProductCameraFusionCandidateDecision]
    var fallbackReason: String?

    var canFuse: Bool { eligible.count >= 2 && fallbackReason == nil }

    var rejected: [ProductCameraFusionCandidateDecision] {
        decisions.filter { !$0.accepted }
    }
}

struct ProductCameraFocusMap: Equatable, Sendable {
    var grid: Int
    var planeIndex: [Int]
    var productMask: [Bool]
    var planeCount: Int
    var subjectWidth: Int = 0
    var subjectHeight: Int = 0
    var subjectBinary: [Bool] = []
    var subjectAlpha: [UInt8] = []
    var subjectCoveragePercent: Double = 0
    var subjectSource: String = ""
    var subjectReliable: Bool = false

    var hasSubjectRaster: Bool {
        subjectWidth > 0
            && subjectHeight > 0
            && subjectBinary.count == subjectWidth * subjectHeight
    }

    mutating func attachSubjectMask(_ mask: ProductCameraSubjectMask) {
        subjectWidth = mask.width
        subjectHeight = mask.height
        subjectBinary = mask.binary
        subjectAlpha = mask.alpha
        subjectCoveragePercent = mask.coveragePercent
        subjectSource = mask.source.rawValue
        subjectReliable = mask.reliable
    }

    func subjectPixelMask(width: Int, height: Int) -> [Bool]? {
        // O(width*height) nearest-neighbor upsample. Call once per validation, never inside pixel loops.
        ProductCameraFusionValidator.testingSubjectMaskMaterializations += 1
        guard hasSubjectRaster, width > 0, height > 0 else { return nil }
        var out = [Bool](repeating: false, count: width * height)
        for y in 0..<height {
            let sy = min(subjectHeight - 1, y * subjectHeight / height)
            for x in 0..<width {
                let sx = min(subjectWidth - 1, x * subjectWidth / width)
                out[y * width + x] = subjectBinary[sy * subjectWidth + sx]
            }
        }
        return out
    }

    func sampleSubjectAlpha(x: Int, y: Int, width: Int, height: Int) -> Double {
        guard hasSubjectRaster, width > 0, height > 0, subjectAlpha.count == subjectBinary.count else {
            return 1
        }
        let sx = min(subjectWidth - 1, max(0, x * subjectWidth / width))
        let sy = min(subjectHeight - 1, max(0, y * subjectHeight / height))
        return Double(subjectAlpha[sy * subjectWidth + sx]) / 255.0
    }
}

struct ProductCameraFusionSharpness: Equatable, Sendable, Codable {
    var productPixelCount: Int
    var productCoveragePercent: Double
    var sharpnessRaw: Double?
    var sharpnessNormalized: Double?
    var analysisAvailable: Bool
    var unavailableReason: String?

    static func unavailable(_ reason: String) -> ProductCameraFusionSharpness {
        ProductCameraFusionSharpness(
            productPixelCount: 0,
            productCoveragePercent: 0,
            sharpnessRaw: nil,
            sharpnessNormalized: nil,
            analysisAvailable: false,
            unavailableReason: reason
        )
    }
}

struct ProductCameraFusionArtifactChecks: Equatable, Sendable, Codable {
    var gridSeamRatio: Double
    var backgroundReplacementPercent: Double
    var ghostEdgeScore: Double
    var blackGapPercent: Double
    var meanAbsLumaDelta: Double
    var passed: Bool
    var failedChecks: [String]
}

struct ProductCameraFusionValidation: Equatable, Sendable, Codable {
    var decodes: Bool
    var dimensionsMatch: Bool
    var orientationUp: Bool
    var sharpnessAnalysisAvailable: Bool
    var bestSingleSharpness: ProductCameraFusionSharpness
    var fusedSharpness: ProductCameraFusionSharpness
    var productCoverageGain: Double?
    var globalQualityDrop: Double?
    /// `fusedRaw / bestRaw`. Not derived from clamped 0...1 scores.
    var sharpnessRatio: Double?
    /// Signed percent: `(fusedRaw - bestRaw) / bestRaw * 100`.
    var sharpnessChangePercent: Double?
    var artifacts: ProductCameraFusionArtifactChecks
    var artifactChecksPassed: Bool
    var passed: Bool
    var reason: String
    var subjectCoveragePercent: Double? = nil
    var contributedSubjectPercent: [Double]? = nil
    var changedBackgroundPercent: Double? = nil
    var subjectMaskSource: String? = nil
    var subjectMaskReliable: Bool? = nil
}

struct ProductCameraFusionMemorySnapshot: Equatable, Sendable, Codable {
    var beginResidentMB: Double
    var peakResidentMB: Double
    var endingResidentMB: Double
    var drainResidentMB: Double?
}

struct ProductCameraFusionDurations: Equatable, Sendable, Codable {
    var registrationMs: Int
    var mappingMs: Int
    var renderingMs: Int
    var validationMs: Int
    var qualityMs: Int = 0
    var totalMs: Int
}

/// Wall-clock stage breakdown. DEBUG diagnostics are timed separately from core fusion.
struct ProductCameraFusionStageTimings: Equatable, Sendable, Codable {
    var subjectMaskMs: Int = 0
    var registrationMs: Int = 0
    var mappingMs: Int = 0
    var renderingMs: Int = 0
    var validationMs: Int = 0
    var qualityMs: Int = 0
    var sharpnessLossMs: Int = 0
    var reopenWorkingMs: Int = 0
    var effectivenessComputeMs: Int = 0
    var effectivenessArtifactMs: Int = 0
    var attributionComputeMs: Int = 0
    var attributionArtifactMs: Int = 0
    var focusMapABMs: Int = 0
    var maskABMs: Int = 0
    var encodeMs: Int = 0
    var diagnosticsMs: Int = 0
}

struct ProductCameraFusionQualityTileStats: Equatable, Sendable, Codable {
    var improvedCount: Int
    var worsenedCount: Int
    var unchangedCount: Int
    var strongestLocalGainPercent: Double?
    var strongestLocalRegressionPercent: Double?
    var strongestGainSubjectCoveragePercent: Double
    var strongestRegressionSubjectCoveragePercent: Double
}

struct ProductCameraFusionQualityContribution: Equatable, Sendable, Codable {
    var captureID: UUID
    var role: String
    var planeIndex: Int
    var subjectPercent: Double
    var meaningful: Bool
}

struct ProductCameraFusionQualityRegistration: Equatable, Sendable, Codable {
    var captureID: UUID
    var translationProxyX: Double
    var translationProxyY: Double
    var residualBefore: Double
    var residualAfter: Double
    var confidence: Double
    var accepted: Bool
    var rejectionReason: String?
}

struct ProductCameraFusionQualityArtifacts: Equatable, Sendable, Codable {
    var ghosting: Double
    var halo: Double
    var seam: Double
    var ringing: Double
    var doubleEdges: Double
    var edgeDiscontinuities: Double
    var textureCorruption: Double
    var flagged: [String]
}

struct ProductCameraFusionQualityCrop: Equatable, Sendable, Codable {
    var index: Int
    var reason: String
    var x: Int
    var y: Int
    var width: Int
    var height: Int
    var space: String
    var workingWidth: Int?
    var workingHeight: Int?
    var bestSource: String?
    var fusedSource: String?
    var bestSourceWidth: Int?
    var bestSourceHeight: Int?
    var fusedSourceWidth: Int?
    var fusedSourceHeight: Int?
    var bestOrientationNormalization: String?
    var fusedOrientationNormalization: String?
    var transform: String?
}

struct ProductCameraFusionQualityReport: Equatable, Sendable, Codable {
    var qualityClass: ProductCameraFusionQualityClass
    var decisionReason: String
    var subjectMaskReliable: Bool
    var subjectCoveragePercent: Double
    var bestSingleSubjectSharpness: Double?
    var fusedSubjectSharpness: Double?
    var sharpnessGainPercent: Double?
    var improvedSubjectPercent: Double
    var worsenedSubjectPercent: Double
    var unchangedSubjectPercent: Double
    var tiles: ProductCameraFusionQualityTileStats
    var backgroundChangedPercent: Double
    var significantBackgroundChangedPercent: Double
    var backgroundChangeClustersNearBoundary: Bool
    var backgroundExceedsPolicy: Bool
    var artifacts: ProductCameraFusionQualityArtifacts
    var registrationRisk: Bool
    var registration: [ProductCameraFusionQualityRegistration]
    var contributions: [ProductCameraFusionQualityContribution]
    var crops: [ProductCameraFusionQualityCrop]
    var resultOfRecord: String
    var fallbackReason: String?
    var durationMs: Int
    var diagnosticFailed: Bool
    var diagnosticFailureReason: String?

    static func diagnosticFailure(
        reason: String,
        durationMs: Int = 0
    ) -> ProductCameraFusionQualityReport {
        ProductCameraFusionQualityReport(
            qualityClass: .fusionFailed,
            decisionReason: reason,
            subjectMaskReliable: false,
            subjectCoveragePercent: 0,
            bestSingleSubjectSharpness: nil,
            fusedSubjectSharpness: nil,
            sharpnessGainPercent: nil,
            improvedSubjectPercent: 0,
            worsenedSubjectPercent: 0,
            unchangedSubjectPercent: 0,
            tiles: ProductCameraFusionQualityTileStats(
                improvedCount: 0,
                worsenedCount: 0,
                unchangedCount: 0,
                strongestLocalGainPercent: nil,
                strongestLocalRegressionPercent: nil,
                strongestGainSubjectCoveragePercent: 0,
                strongestRegressionSubjectCoveragePercent: 0
            ),
            backgroundChangedPercent: 0,
            significantBackgroundChangedPercent: 0,
            backgroundChangeClustersNearBoundary: false,
            backgroundExceedsPolicy: false,
            artifacts: ProductCameraFusionQualityArtifacts(
                ghosting: 0,
                halo: 0,
                seam: 0,
                ringing: 0,
                doubleEdges: 0,
                edgeDiscontinuities: 0,
                textureCorruption: 0,
                flagged: [reason]
            ),
            registrationRisk: false,
            registration: [],
            contributions: [],
            crops: [],
            resultOfRecord: "bestSingle",
            fallbackReason: reason,
            durationMs: durationMs,
            diagnosticFailed: true,
            diagnosticFailureReason: reason
        )
    }
}

enum ProductCameraFusionAdaptiveTileFate: String, Equatable, Sendable, Codable {
    case stillWinsFusion
    case lostToBaselineByEpsilon
    case lostToExistingAlternate
    case removedByIslandCull
    case outsideFusionSubjectMask
    case splitAcrossFineGrid
    case scoreDefinitionMismatch
    case registrationShiftMismatch
    case invalidCoverage
    case mixed
}

enum ProductCameraFusionAdaptiveDominantCause: String, Equatable, Sendable, Codable {
    case coarseGridOverstatement
    case fineGridSuppression
    case epsilonDominant
    case islandCullDominant
    case subjectMaskMismatch
    case candidateOrderingDominant
    case scoreResolutionMismatch
    case mixed
    case noTrueFineScaleGain
}

struct ProductCameraFusionEpsilonMarginHistogram: Equatable, Sendable, Codable {
    var lessOrEqualZero: Int
    var upTo0_01: Int
    var upTo0_02: Int
    var upTo0_04: Int
    var above0_04: Int

    var total: Int {
        lessOrEqualZero + upTo0_01 + upTo0_02 + upTo0_04 + above0_04
    }
}

struct ProductCameraFusionAdaptiveCellEvidence: Equatable, Sendable, Codable {
    var cell: Int
    var alternateMinusBaseline: Double
    var alternateMinusCurrentWinner: Double
    var currentWinnerBeforePlane: Int
    var wonBeforeEpsilon: Bool
    var removedByEpsilon: Bool
    var survivedEpsilon: Bool
    var removedByIsland: Bool
    var displacedByAlternate: Bool
    var fusionDeltaNonPositive: Bool
    var fate: ProductCameraFusionAdaptiveTileFate
}

struct ProductCameraFusionAdaptiveScoreCompare: Equatable, Sendable, Codable {
    var adaptiveBaseline: Double
    var adaptiveAlternate: Double
    var adaptiveDelta: Double
    var fusionFineBaseline: Double
    var fusionFineAlternate: Double
    var fusionFineDelta: Double
    var fusionCoarse8x8Baseline: Double
    var fusionCoarse8x8Alternate: Double
    var fusionCoarse8x8Delta: Double
    var resolutionDelta: Double
    var tileSizeDelta: Double
}

struct ProductCameraFusionAdaptiveTileLineage: Equatable, Sendable, Codable {
    var adaptiveTileID: Int
    var adaptiveCol: Int
    var adaptiveRow: Int
    var adaptiveNormalizedRect: [Double]
    var role: String
    var captureID: UUID
    var planeIndex: Int
    var adaptiveBaselineScore: Double
    var adaptiveAlternateScore: Double
    var adaptiveDelta: Double
    var contiguousGroupID: Int
    var contiguousGroupSize: Int
    var isEdgeTile: Bool
    var fusionCells: [Int]
    var fusionSubjectCoverage: Double
    var fusionBaselineScore: Double
    var fusionAlternateScore: Double
    var currentWinnerBeforePlane: Int
    var currentWinnerScore: Double
    var fartherMinusBaseline: Double
    var fartherMinusCurrentWinner: Double
    var beatEpsilonBeforeCull: Bool
    var islandSize: Int
    var finalOwner: Int
    var fate: ProductCameraFusionAdaptiveTileFate
    var scoreCompare: ProductCameraFusionAdaptiveScoreCompare
    var cellFateCounts: [String: Int]
    var cells: [ProductCameraFusionAdaptiveCellEvidence] = []
    var wonBeforeEpsilonCount: Int = 0
    var removedByEpsilonCount: Int = 0
    var removedByIslandCount: Int = 0
    var displacedByAlternateCount: Int = 0
    var fusionDeltaNonPositiveCount: Int = 0
}

struct ProductCameraFusionAdaptivePlaneSummary: Equatable, Sendable, Codable {
    var planeIndex: Int
    var role: String
    var captureID: UUID
    var adaptiveWinningTiles: Int
    var mappedFusionCells: Int
    var fusionCellsStillWon: Int
    var lostByEpsilon: Int
    var lostToAnotherAlternate: Int
    var culledAsIslands: Int
    var outsideSubjectMask: Int
    var splitIntoSubThresholdCells: Int
    var invalidOrOOB: Int
    var other: Int
    var fateCounts: [String: Int]
}

struct ProductCameraFusionIslandCullRecord: Equatable, Sendable, Codable {
    var planeIndex: Int
    var role: String
    var islandSize: Int
    var subjectCoverage: Double
    var meanWinningMargin: Double
    var cullReason: String
}

struct ProductCameraFusionCompetingPlaneStats: Equatable, Sendable, Codable {
    var fartherMappedCells: Int
    var beatsBaseline: Int
    var beatsBaselineButLosesCurrentWinner: Int
    var meanFartherMinusBaseline: Double
    var meanFartherMinusCurrentWinner: Double
    var meanNearerIfOwning: Double?
}

struct ProductCameraFusionAdaptiveAttributionReport: Equatable, Sendable, Codable {
    var planes: [ProductCameraFusionAdaptivePlaneSummary]
    var tiles: [ProductCameraFusionAdaptiveTileLineage]
    var fateCounts: [String: Int]
    var epsilonMarginHistogram: ProductCameraFusionEpsilonMarginHistogram
    var islands: [ProductCameraFusionIslandCullRecord]
    var competingPlane: ProductCameraFusionCompetingPlaneStats
    var dominantLossCause: ProductCameraFusionAdaptiveDominantCause
    var resultOfRecordUnchanged: Bool
    var cancelled: Bool
    var computeMs: Int = 0
    var artifactMs: Int = 0
    var computedAfterFocusMap: Bool = false
    var artifactsFailed: Bool = false
}

struct ProductCameraFusionAnalysisDocument: Equatable, Sendable, Codable {
    static let currentSchemaVersion = 11

    var schemaVersion: Int
    var policyVersion: Int
    var sequenceID: UUID
    var classification: ProductCameraFusionClassification
    var fallbackReason: String?
    var bestSingleCaptureID: UUID?
    var eligibleCaptureIDs: [UUID]
    var rejected: [ProductCameraFusionCandidateDecision]
    var transforms: [UUID: ProductCameraFusionTransform]
    var policy: ProductCameraFusionPolicy
    var sourcePixelWidth: Int
    var sourcePixelHeight: Int
    var fusedPixelWidth: Int
    var fusedPixelHeight: Int
    var bestSingleProductSharpness: Double?
    var fusedProductSharpness: Double?
    /// Signed percent change of raw product sharpness. Never a clamped 0...1 delta.
    var measuredImprovement: Double?
    var sharpnessRatio: Double?
    var sharpnessChangePercent: Double?
    var validation: ProductCameraFusionValidation?
    var candidateRendered: Bool
    var candidateAccepted: Bool
    var artifactChecksPassed: Bool
    var sharpnessAnalysisAvailable: Bool
    var fallbackIsResultOfRecord: Bool
    var memory: ProductCameraFusionMemorySnapshot
    var durations: ProductCameraFusionDurations
    var subjectMaskSource: String? = nil
    var subjectMaskReliable: Bool? = nil
    var subjectMaskReason: String? = nil
    var subjectCoveragePercent: Double? = nil
    var contributedSubjectPercent: [Double]? = nil
    var changedBackgroundPercent: Double? = nil
    var timeoutStage: String? = nil
    var validationCompleted: Bool? = nil
    var terminalExactOnce: Bool? = nil
    var quality: ProductCameraFusionQualityReport? = nil
    var resultOfRecord: String? = nil
    var canonicalGeometry: ProductCameraFusionCanonicalGeometry? = nil
    var effectiveness: ProductCameraFusionEffectivenessReport? = nil
    var focusMapAB: ProductCameraFusionFocusMapABReport? = nil
    var adaptiveFusionAttribution: ProductCameraFusionAdaptiveAttributionReport? = nil
    var subjectMaskAB: ProductCameraFusionSubjectMaskABReport? = nil
    var sharpnessLossAnalysis: ProductCameraFusionSharpnessLossReport? = nil
    var diagnosticsIncomplete: Bool? = nil
    var diagnosticsTimeoutReason: String? = nil
    var stageTimings: ProductCameraFusionStageTimings? = nil
}

struct ProductCameraFusionCompareState {
    var sequenceID: UUID
    var classification: ProductCameraFusionClassification
    var fallbackReason: String?
    var bestSingle: UIImage?
    var candidate: UIImage?
    var planeMap: UIImage?
    var candidateRendered: Bool
    var candidateAccepted: Bool
    var subjectMask: UIImage? = nil

    var candidatePaneTitle: String {
        switch classification {
        case .fusionImproved: return "Fusion Candidate — Improved"
        case .fusionNoMeaningfulGain: return "Fusion Candidate — No Meaningful Gain"
        case .fusionRejectedAlignment,
             .fusionRejectedArtifacts,
             .fusionRejectedSharpnessRegression,
             .fusionRejectedBackgroundChange,
             .fusionRejectedRegistrationRisk,
             .fusionFailed,
             .fusionUnavailable:
            return "Fusion Candidate — Rejected"
        }
    }
}

struct ProductCameraFusionJobResult: Equatable, Sendable {
    var sequenceID: UUID
    var generation: UInt64
    var classification: ProductCameraFusionClassification
    var fallbackReason: String?
    var candidateRendered: Bool
    var candidateAccepted: Bool
    var released: Bool
}

struct ProductCameraFusionBufferFlags: Equatable, Sendable {
    var outputBuffer = false
    var sourceRaster = false
    var validationRaster = false
    var continuousMasks = false
    var registrationProxies = false
    var contactSheet = false
    var encodedCandidateBytes = false
    var subjectMaskProxy = false
    var subjectMaskRaster = false
}
#endif
