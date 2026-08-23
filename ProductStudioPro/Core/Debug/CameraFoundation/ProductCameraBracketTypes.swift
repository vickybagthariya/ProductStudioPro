#if DEBUG
import CoreGraphics
import Foundation

enum ProductCameraBracketBaselineSource: String, Equatable, Sendable, Codable {
    case auto
    case tap
}

/// Direction in `AVCaptureDevice.lensPosition` space, not lens-motor travel.
/// `0.0` is shortest focusing distance (closest). Increasing values focus farther.
/// `1.0` is the farthest supported position, not guaranteed optical infinity.
/// Values are nonlinear and not comparable as physical distances across devices.
enum ProductCameraBracketDirection: String, Equatable, Sendable {
    case nearer
    case farther

    /// nearerFocusPlane = baseline - delta; fartherFocusPlane = baseline + delta.
    var lensDeltaSign: Float { self == .nearer ? -1 : 1 }

    func signedDelta(magnitude: Float) -> Float {
        lensDeltaSign * abs(magnitude)
    }

    func extremePosition(of positions: [Float], baseline: Float) -> Float {
        switch self {
        case .nearer: return positions.min() ?? baseline
        case .farther: return positions.max() ?? baseline
        }
    }
}

enum ProductCameraBracketRole: String, Equatable, Sendable {
    case baseline
    case nearerFocusPlane
    case fartherFocusPlane
    case optionalNearerFocusPlane
    case optionalFartherFocusPlane

    var fileName: String {
        switch self {
        case .baseline: return "baseline.jpg"
        case .nearerFocusPlane: return "nearer-1.jpg"
        case .fartherFocusPlane: return "farther-1.jpg"
        case .optionalNearerFocusPlane: return "optional-nearer-2.jpg"
        case .optionalFartherFocusPlane: return "optional-farther-2.jpg"
        }
    }

    var tileMapName: String {
        switch self {
        case .baseline: return "baseline.json"
        case .nearerFocusPlane: return "nearer-1.json"
        case .fartherFocusPlane: return "farther-1.json"
        case .optionalNearerFocusPlane: return "optional-nearer-2.json"
        case .optionalFartherFocusPlane: return "optional-farther-2.json"
        }
    }

    var contactSheetLabel: String {
        switch self {
        case .baseline: return "baseline"
        case .nearerFocusPlane: return "nearerFocusPlane"
        case .fartherFocusPlane: return "fartherFocusPlane"
        case .optionalNearerFocusPlane: return "optionalNearerFocusPlane"
        case .optionalFartherFocusPlane: return "optionalFartherFocusPlane"
        }
    }

    var direction: ProductCameraBracketDirection? {
        switch self {
        case .nearerFocusPlane, .optionalNearerFocusPlane: return .nearer
        case .fartherFocusPlane, .optionalFartherFocusPlane: return .farther
        case .baseline: return nil
        }
    }

    var isInitialProbe: Bool {
        self == .nearerFocusPlane || self == .fartherFocusPlane
    }

    var isOptionalProbe: Bool {
        self == .optionalNearerFocusPlane || self == .optionalFartherFocusPlane
    }

    static func optionalRole(for direction: ProductCameraBracketDirection) -> ProductCameraBracketRole {
        direction == .nearer ? .optionalNearerFocusPlane : .optionalFartherFocusPlane
    }

    static func initialRole(for direction: ProductCameraBracketDirection) -> ProductCameraBracketRole {
        direction == .nearer ? .nearerFocusPlane : .fartherFocusPlane
    }
}

enum ProductCameraBracketClassification: String, Equatable, Sendable, Codable {
    case baseline
    case usefulComplement
    case duplicatePlane
    case globallyDefocused
    case motionInvalid
    case exposureMismatch
    case analysisUnavailable
}

enum ProductCameraAdaptiveBracketStage: String, Equatable, Sendable {
    case idle
    case findingFocus
    case lockingBaseline
    case settlingBaseline
    case lockingExposure
    case capturing
    case analyzing
    case movingFocus
    case settlingProbe
    case selectingBest
    case restoring
    case completed
    case cancelled
}

enum ProductCameraAdaptiveBracketCancelReason: String, Equatable, Sendable {
    case close
    case background
    case interruption
    case memoryWarning
    case runtimeError
    case exposureLockUnavailable
    case invalidBaseline
    case captureFailed
    case superseded
    case serviceDeinit
}

enum ProductCameraAdaptiveRestoreReason: String, Equatable, Sendable {
    case completed
    case fallback
    case cancelled
    case background
    case interruption
    case error
    case resume
}

enum ProductCameraAdaptiveRestoreState: String, Equatable, Sendable {
    case idle
    case pending
    case restored
    case skipped
}

enum ProductCameraAdaptiveRestoreOutcome: Equatable, Sendable {
    case restored(focus: String, exposure: String, whiteBalance: String, subjectAreaMonitoring: Bool)
    case deferred(String)
    case skipped(String)
}

/// Versioned Gate 3A focus-position policy. These are calibration limits, not physical distances.
struct ProductCameraBracketPlanningPolicy: Equatable, Sendable, Codable {
    var version: Int
    var initialDelta: Float
    var minimumDistinctPositionDelta: Float
    var maximumDistanceFromBaselineForInitialSet: Float
    var absoluteAutomaticLowerBound: Float
    var absoluteAutomaticUpperBound: Float
    var maximumAutomaticFrames: Int
    var expansionDelta: Float
    var maximumDistanceFromBaselineForExpansion: Float
    /// Baseline is "near a bound" when within this lens-position delta of an automatic bound.
    var boundaryDiscoveryProximityToBound: Float
    /// Offsets from baseline in the only available direction after a duplicate first probe.
    var boundaryDiscoveryOffsetsFromBaseline: [Float]
    var maximumDistanceFromBaselineForBoundaryDiscovery: Float

    static let version = 2

    static let current = v2

    static let v2 = ProductCameraBracketPlanningPolicy(
        version: 2,
        initialDelta: 0.06,
        minimumDistinctPositionDelta: 0.025,
        maximumDistanceFromBaselineForInitialSet: 0.10,
        absoluteAutomaticLowerBound: 0.02,
        absoluteAutomaticUpperBound: 0.75,
        maximumAutomaticFrames: 5,
        expansionDelta: 0.05,
        maximumDistanceFromBaselineForExpansion: 0.15,
        boundaryDiscoveryProximityToBound: 0.04,
        boundaryDiscoveryOffsetsFromBaseline: [0.12, 0.18],
        maximumDistanceFromBaselineForBoundaryDiscovery: 0.18
    )
}

/// Versioned Gate 3A classification thresholds. DEBUG validation only.
struct ProductCameraBracketAnalysisPolicy: Equatable, Sendable, Codable {
    var version: Int
    var tileGrid: Int
    var proxyMaxLongEdge: Int
    var globalCollapseRatio: Double
    var minGlobalUsableRatio: Double
    var usefulTileImprovement: Double
    var usefulContiguousTileCount: Int
    var duplicateMaxMeanAbsDelta: Double
    var productRegionInset: Double
    var tapRegionRadius: Double
    var edgeTileThreshold: Double
    var clippingReject: Double
    var darkReject: Double
    var darkLuminance: Double
    var clipLuminance: Double
    var exposureISORelativeTolerance: Double
    var exposureDurationRelativeTolerance: Double
    var exposureBiasTolerance: Float
    var whiteBalanceGainTolerance: Float
    var maxTranslationPx: Double
    var maxRotationDegrees: Double
    var minRegistrationConfidence: Double
    var bestSingleClearGain: Double

    static let version = 1

    static let v1 = ProductCameraBracketAnalysisPolicy(
        version: 1,
        tileGrid: 8,
        proxyMaxLongEdge: 1024,
        globalCollapseRatio: 0.45,
        minGlobalUsableRatio: 0.55,
        usefulTileImprovement: 0.12,
        usefulContiguousTileCount: 4,
        duplicateMaxMeanAbsDelta: 0.06,
        productRegionInset: 0.18,
        tapRegionRadius: 0.38,
        edgeTileThreshold: 0.08,
        clippingReject: 0.35,
        darkReject: 0.55,
        darkLuminance: 0.05,
        clipLuminance: 0.98,
        exposureISORelativeTolerance: 0.08,
        exposureDurationRelativeTolerance: 0.08,
        exposureBiasTolerance: 0.05,
        whiteBalanceGainTolerance: 0.05,
        maxTranslationPx: 24,
        maxRotationDegrees: 2.5,
        minRegistrationConfidence: 0.35,
        bestSingleClearGain: 0.12
    )
}

struct ProductCameraBracketPlannedPosition: Equatable, Sendable, Codable {
    var role: ProductCameraBracketRole
    var requestedPosition: Float
    var reason: String
}

struct ProductCameraBracketSkip: Equatable, Sendable, Codable {
    var direction: ProductCameraBracketDirection
    var reason: String
}

struct ProductCameraBracketPlan: Equatable, Sendable {
    var policyVersion: Int
    var baseline: Float
    var positions: [ProductCameraBracketPlannedPosition]
    var skipped: [ProductCameraBracketSkip]
}

struct ProductCameraBracketMotionEstimate: Equatable, Sendable, Codable {
    var translationX: Double
    var translationY: Double
    var rotationDegrees: Double?
    var confidence: Double
    var exceedsLimit: Bool
    var available: Bool

    static let unavailable = ProductCameraBracketMotionEstimate(
        translationX: 0,
        translationY: 0,
        rotationDegrees: nil,
        confidence: 0,
        exceedsLimit: false,
        available: false
    )
}

struct ProductCameraBracketFrameMetrics: Equatable, Sendable, Codable {
    var fullFrameSharpness: Double
    var centerSharpness: Double
    var tileMedian: Double
    var tileMin: Double
    var tileMax: Double
    var tileMap: [Double]
    var tileGrid: Int
    var productRegionScore: Double
    var edgeDetailCoverage: Double
    var saturationClipPercent: Double
    var extremelyDarkPercent: Double
    var globalDefocusScore: Double
    var analyzedWidth: Int
    var analyzedHeight: Int
    var proxyWidth: Int
    var proxyHeight: Int
    var analysisMs: Int
}

struct ProductCameraBracketClassificationResult: Equatable, Sendable {
    var classification: ProductCameraBracketClassification
    var reasons: [String]
    var improvedProductTiles: Int
    var largestContiguousImprovement: Int
    var complementaryEdgeDetail: Bool
}

struct ProductCameraBracketExposureSample: Equatable, Sendable, Codable {
    var iso: Float
    var exposureDurationSeconds: Double
    var exposureBias: Float
    var whiteBalanceRed: Float
    var whiteBalanceGreen: Float
    var whiteBalanceBlue: Float
    var exposureMode: String
    var whiteBalanceMode: String

    init(snapshot: ProductCameraSettleSnapshot) {
        iso = snapshot.iso
        exposureDurationSeconds = snapshot.exposureDurationSeconds
        exposureBias = snapshot.exposureBias
        whiteBalanceRed = snapshot.whiteBalanceRed
        whiteBalanceGreen = snapshot.whiteBalanceGreen
        whiteBalanceBlue = snapshot.whiteBalanceBlue
        exposureMode = snapshot.exposureMode
        whiteBalanceMode = snapshot.whiteBalanceMode
    }

    init(
        iso: Float,
        exposureDurationSeconds: Double,
        exposureBias: Float,
        whiteBalanceRed: Float,
        whiteBalanceGreen: Float,
        whiteBalanceBlue: Float,
        exposureMode: String,
        whiteBalanceMode: String
    ) {
        self.iso = iso
        self.exposureDurationSeconds = exposureDurationSeconds
        self.exposureBias = exposureBias
        self.whiteBalanceRed = whiteBalanceRed
        self.whiteBalanceGreen = whiteBalanceGreen
        self.whiteBalanceBlue = whiteBalanceBlue
        self.exposureMode = exposureMode
        self.whiteBalanceMode = whiteBalanceMode
    }
}

struct ProductCameraBracketFrameRecord: Equatable, Sendable, Codable {
    var captureID: UUID
    var role: ProductCameraBracketRole
    var requestedLensPosition: Float
    var actualLensPosition: Float
    var settleResult: String
    var settleElapsedMs: Int
    var settleStableMs: Int
    var focusLockElapsedMs: Int
    var exposure: ProductCameraBracketExposureSample
    var encodedPixelWidth: Int
    var encodedPixelHeight: Int
    var encodedByteSize: Int
    var sha256: String
    var fileName: String
    var metrics: ProductCameraBracketFrameMetrics?
    var motion: ProductCameraBracketMotionEstimate?
    var classification: ProductCameraBracketClassification
    var classificationReasons: [String]
}

struct ProductCameraBracketAnalysisDocument: Equatable, Sendable, Codable {
    static let currentSchemaVersion = 3

    var schemaVersion: Int
    var policyVersion: Int
    var planningPolicyVersion: Int
    var sequenceID: UUID
    var deviceIdentifier: String
    var deviceType: String
    var baselineSource: ProductCameraBracketBaselineSource
    var baselinePosition: Float
    var focusPoint: String
    var plannedPositions: [Float]
    var actualPositions: [Float]
    var frames: [ProductCameraBracketFrameRecord]
    var bestSingleCaptureID: UUID?
    var bestSingleReason: String
    var beginResidentMB: Double
    var peakResidentMB: Double
    var preCleanupResidentMB: Double
    var postCleanupResidentMB: Double
    var endingResidentMB: Double
    var residentDeltaFromBeginMB: Double
    var userVisibleDurationMs: Int
    var diagnosticCompletionDurationMs: Int
    var totalDurationMs: Int
    var cancellationReason: String?
    var fallbackReason: String?
    var completed: Bool

    enum CodingKeys: String, CodingKey {
        case schemaVersion, policyVersion, planningPolicyVersion, sequenceID
        case deviceIdentifier, deviceType, baselineSource, baselinePosition
        case focusPoint, plannedPositions, actualPositions, frames
        case bestSingleCaptureID, bestSingleReason
        case beginResidentMB, peakResidentMB
        case preCleanupResidentMB, postCleanupResidentMB, endingResidentMB
        case residentDeltaFromBeginMB, endResidentMB
        case userVisibleDurationMs, diagnosticCompletionDurationMs, totalDurationMs
        case cancellationReason, fallbackReason, completed
    }

    init(
        schemaVersion: Int,
        policyVersion: Int,
        planningPolicyVersion: Int,
        sequenceID: UUID,
        deviceIdentifier: String,
        deviceType: String,
        baselineSource: ProductCameraBracketBaselineSource,
        baselinePosition: Float,
        focusPoint: String,
        plannedPositions: [Float],
        actualPositions: [Float],
        frames: [ProductCameraBracketFrameRecord],
        bestSingleCaptureID: UUID?,
        bestSingleReason: String,
        beginResidentMB: Double,
        peakResidentMB: Double,
        preCleanupResidentMB: Double,
        postCleanupResidentMB: Double,
        endingResidentMB: Double,
        residentDeltaFromBeginMB: Double,
        userVisibleDurationMs: Int,
        diagnosticCompletionDurationMs: Int,
        totalDurationMs: Int,
        cancellationReason: String?,
        fallbackReason: String?,
        completed: Bool
    ) {
        self.schemaVersion = schemaVersion
        self.policyVersion = policyVersion
        self.planningPolicyVersion = planningPolicyVersion
        self.sequenceID = sequenceID
        self.deviceIdentifier = deviceIdentifier
        self.deviceType = deviceType
        self.baselineSource = baselineSource
        self.baselinePosition = baselinePosition
        self.focusPoint = focusPoint
        self.plannedPositions = plannedPositions
        self.actualPositions = actualPositions
        self.frames = frames
        self.bestSingleCaptureID = bestSingleCaptureID
        self.bestSingleReason = bestSingleReason
        self.beginResidentMB = beginResidentMB
        self.peakResidentMB = peakResidentMB
        self.preCleanupResidentMB = preCleanupResidentMB
        self.postCleanupResidentMB = postCleanupResidentMB
        self.endingResidentMB = endingResidentMB
        self.residentDeltaFromBeginMB = residentDeltaFromBeginMB
        self.userVisibleDurationMs = userVisibleDurationMs
        self.diagnosticCompletionDurationMs = diagnosticCompletionDurationMs
        self.totalDurationMs = totalDurationMs
        self.cancellationReason = cancellationReason
        self.fallbackReason = fallbackReason
        self.completed = completed
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        policyVersion = try container.decodeIfPresent(Int.self, forKey: .policyVersion) ?? 1
        planningPolicyVersion = try container.decodeIfPresent(Int.self, forKey: .planningPolicyVersion) ?? 1
        sequenceID = try container.decode(UUID.self, forKey: .sequenceID)
        deviceIdentifier = try container.decodeIfPresent(String.self, forKey: .deviceIdentifier) ?? "unknown"
        deviceType = try container.decodeIfPresent(String.self, forKey: .deviceType) ?? "unknown"
        baselineSource = try container.decodeIfPresent(ProductCameraBracketBaselineSource.self, forKey: .baselineSource) ?? .auto
        baselinePosition = try container.decode(Float.self, forKey: .baselinePosition)
        focusPoint = try container.decodeIfPresent(String.self, forKey: .focusPoint) ?? "0.50,0.50"
        plannedPositions = try container.decodeIfPresent([Float].self, forKey: .plannedPositions) ?? []
        actualPositions = try container.decodeIfPresent([Float].self, forKey: .actualPositions) ?? []
        frames = try container.decodeIfPresent([ProductCameraBracketFrameRecord].self, forKey: .frames) ?? []
        bestSingleCaptureID = try container.decodeIfPresent(UUID.self, forKey: .bestSingleCaptureID)
        bestSingleReason = try container.decodeIfPresent(String.self, forKey: .bestSingleReason) ?? ""
        beginResidentMB = try container.decodeIfPresent(Double.self, forKey: .beginResidentMB) ?? 0
        peakResidentMB = try container.decodeIfPresent(Double.self, forKey: .peakResidentMB) ?? 0
        preCleanupResidentMB = try container.decodeIfPresent(Double.self, forKey: .preCleanupResidentMB) ?? peakResidentMB
        postCleanupResidentMB = try container.decodeIfPresent(Double.self, forKey: .postCleanupResidentMB)
            ?? (try container.decodeIfPresent(Double.self, forKey: .endResidentMB) ?? 0)
        endingResidentMB = try container.decodeIfPresent(Double.self, forKey: .endingResidentMB)
            ?? (try container.decodeIfPresent(Double.self, forKey: .endResidentMB) ?? postCleanupResidentMB)
        residentDeltaFromBeginMB = try container.decodeIfPresent(Double.self, forKey: .residentDeltaFromBeginMB)
            ?? (peakResidentMB - beginResidentMB)
        totalDurationMs = try container.decodeIfPresent(Int.self, forKey: .totalDurationMs) ?? 0
        userVisibleDurationMs = try container.decodeIfPresent(Int.self, forKey: .userVisibleDurationMs) ?? totalDurationMs
        diagnosticCompletionDurationMs = try container.decodeIfPresent(Int.self, forKey: .diagnosticCompletionDurationMs) ?? 0
        cancellationReason = try container.decodeIfPresent(String.self, forKey: .cancellationReason)
        fallbackReason = try container.decodeIfPresent(String.self, forKey: .fallbackReason)
        completed = try container.decodeIfPresent(Bool.self, forKey: .completed) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(policyVersion, forKey: .policyVersion)
        try container.encode(planningPolicyVersion, forKey: .planningPolicyVersion)
        try container.encode(sequenceID, forKey: .sequenceID)
        try container.encode(deviceIdentifier, forKey: .deviceIdentifier)
        try container.encode(deviceType, forKey: .deviceType)
        try container.encode(baselineSource, forKey: .baselineSource)
        try container.encode(baselinePosition, forKey: .baselinePosition)
        try container.encode(focusPoint, forKey: .focusPoint)
        try container.encode(plannedPositions, forKey: .plannedPositions)
        try container.encode(actualPositions, forKey: .actualPositions)
        try container.encode(frames, forKey: .frames)
        try container.encodeIfPresent(bestSingleCaptureID, forKey: .bestSingleCaptureID)
        try container.encode(bestSingleReason, forKey: .bestSingleReason)
        try container.encode(beginResidentMB, forKey: .beginResidentMB)
        try container.encode(peakResidentMB, forKey: .peakResidentMB)
        try container.encode(preCleanupResidentMB, forKey: .preCleanupResidentMB)
        try container.encode(postCleanupResidentMB, forKey: .postCleanupResidentMB)
        try container.encode(endingResidentMB, forKey: .endingResidentMB)
        try container.encode(residentDeltaFromBeginMB, forKey: .residentDeltaFromBeginMB)
        try container.encode(userVisibleDurationMs, forKey: .userVisibleDurationMs)
        try container.encode(diagnosticCompletionDurationMs, forKey: .diagnosticCompletionDurationMs)
        try container.encode(totalDurationMs, forKey: .totalDurationMs)
        try container.encodeIfPresent(cancellationReason, forKey: .cancellationReason)
        try container.encodeIfPresent(fallbackReason, forKey: .fallbackReason)
        try container.encode(completed, forKey: .completed)
    }
}

struct ProductCameraAdaptiveBracketProgress: Equatable, Sendable {
    var isActive: Bool
    var stage: ProductCameraAdaptiveBracketStage
    var capturedCount: Int
    var plannedCount: Int
    var progress: Double
    var statusText: String

    static let idle = ProductCameraAdaptiveBracketProgress(
        isActive: false,
        stage: .idle,
        capturedCount: 0,
        plannedCount: 0,
        progress: 0,
        statusText: ""
    )

    static func status(for stage: ProductCameraAdaptiveBracketStage, captured: Int, planned: Int) -> String {
        switch stage {
        case .idle:
            return ""
        case .findingFocus, .lockingBaseline, .settlingBaseline, .lockingExposure:
            return "Finding focus…"
        case .capturing, .movingFocus, .settlingProbe:
            let total = max(planned, 1)
            return "Capturing \(min(captured + 1, total)) of \(total)…"
        case .analyzing:
            return "Checking focus planes…"
        case .selectingBest, .restoring, .completed:
            return "Best frame selected"
        case .cancelled:
            return "Adaptive cancelled"
        }
    }

    static func progressValue(stage: ProductCameraAdaptiveBracketStage, captured: Int, planned: Int) -> Double {
        switch stage {
        case .idle:
            return 0
        case .findingFocus, .lockingBaseline, .settlingBaseline, .lockingExposure:
            return 0.08
        case .movingFocus, .settlingProbe, .capturing:
            let total = max(Double(planned), 1)
            return min(0.82, 0.12 + (Double(captured) / total) * 0.70)
        case .analyzing:
            return 0.90
        case .selectingBest, .restoring:
            return 0.96
        case .completed:
            return 1
        case .cancelled:
            return Double(captured) / max(Double(planned), 1)
        }
    }
}

struct ProductCameraAdaptiveBracketUIResult: Equatable, Sendable {
    var sequenceID: UUID
    var completed: Bool
    var cancelled: Bool
    var bestSingleCaptureID: UUID?
    var fallbackReason: String?
    var statusText: String
}

enum ProductCameraBracketMath {
    static func isValidLensPosition(_ value: Float) -> Bool {
        value.isFinite && value >= 0 && value <= 1
    }

    static func formatPositions(_ values: [Float]) -> String {
        "[" + values.map { ProductCameraFocusMath.formatLens($0) }.joined(separator: ",") + "]"
    }

    static func relativeDelta(_ value: Double, baseline: Double) -> Double {
        let denom = max(abs(baseline), 0.0001)
        return abs(value - baseline) / denom
    }

    static func positionsAreDistinct(_ values: [Float], minimumDelta: Float) -> Bool {
        for index in 0..<values.count {
            for other in (index + 1)..<values.count {
                if abs(values[index] - values[other]) < minimumDelta { return false }
            }
        }
        return true
    }
}

extension ProductCameraBracketDirection: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "nearer":
            self = .nearer
        case "farther":
            self = .farther
        case "far":
            // Legacy "far" decreased lensPosition (closer / nearer focus).
            self = .nearer
        case "near":
            // Legacy "near" increased lensPosition (farther focus).
            self = .farther
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown focus-plane direction \(raw)"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

extension ProductCameraBracketRole: Codable {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let raw = try container.decode(String.self)
        switch raw {
        case "baseline":
            self = .baseline
        case "nearerFocusPlane", "farProbe":
            // Legacy farProbe moved toward 0.0 (closer / nearer focus).
            self = .nearerFocusPlane
        case "fartherFocusPlane", "nearProbe":
            // Legacy nearProbe moved toward 1.0 (farther focus).
            self = .fartherFocusPlane
        case "optionalNearerFocusPlane", "optionalFar":
            self = .optionalNearerFocusPlane
        case "optionalFartherFocusPlane", "optionalNear":
            self = .optionalFartherFocusPlane
        default:
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Unknown focus-plane role \(raw)"
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}
#endif
