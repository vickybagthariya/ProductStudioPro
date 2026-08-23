#if DEBUG
import CoreGraphics
import Foundation
import os
import UIKit

enum ProductCameraFusionEngine {
    private struct JobState: Sendable {
        var generation: UInt64 = 0
        var activeSequenceID: UUID?
        var cancelReason: String?
        var flags = ProductCameraFusionBufferFlags()
        var retainedSourceRasters = 0
        var retainedTiles = 0
        var retainedContactSheet = false
        var cleanupCount = 0
        var lastReleasedGeneration: UInt64 = 0
        var terminalGeneration: UInt64 = 0
        var stage: ProductCameraFusionStage = .idle
        var armedSequenceID: UUID?
        var armedGeneration: UInt64 = 0
        var beganAt: TimeInterval = 0
        var policy = ProductCameraFusionPolicy.current
        var bestSingleCaptureID: UUID?
        var bestSingleRole: ProductCameraBracketRole?
        var transforms: [UUID: ProductCameraFusionTransform] = [:]
        var eligibleCaptureIDs: [UUID] = []
        var rejected: [ProductCameraFusionCandidateDecision] = []
        var sourceWidth = 0
        var sourceHeight = 0
        var fusedWidth = 0
        var fusedHeight = 0
        var candidateRendered = false
        var validationCompleted = false
        var validationWatchdogArmed = false
        var coreWatchdogArmed = false
        var diagnosticsWatchdogArmed = false
        var qualityCompleted = false
        var diagnosticsIncomplete = false
        var diagnosticsTimeoutReason: String?
        var timeoutStageOverride: String?
        var adaptiveFusionAttribution: ProductCameraFusionAdaptiveAttributionReport?
        var subjectMaskAB: ProductCameraFusionSubjectMaskABReport?
        var sharpnessLoss: ProductCameraFusionSharpnessLossReport?
        var stageTimings = ProductCameraFusionStageTimings()
        var registrationMs = 0
        var mappingMs = 0
        var renderingMs = 0
        var validationMs = 0
        var qualityMs = 0
        var subjectMaskSource: String?
        var subjectMaskReliable: Bool?
        var subjectMaskReason: String?
        var subjectCoveragePercent: Double?
        var packageReady = false
        var packageFailed = false
        var finalizingFallbackPackage = false
        var canonicalGeometry: ProductCameraFusionCanonicalGeometry?
        var effectiveness: ProductCameraFusionEffectivenessReport?
        var focusMapAB: ProductCameraFusionFocusMapABReport?
    }

    private static let state = OSAllocatedUnfairLock(initialState: JobState())
    nonisolated(unsafe) static var testingHoldStage: ProductCameraFusionStage?
    nonisolated(unsafe) static var testingHold: (() -> Void)?
    nonisolated(unsafe) static var testingForceTransform: ProductCameraFusionTransform?
    nonisolated(unsafe) static var testingRejectRegistration = false
    nonisolated(unsafe) static var testingLastReleaseFlags = ProductCameraFusionBufferFlags()
    nonisolated(unsafe) static var testingOverrideSubjectMask: ProductCameraSubjectMask?
    nonisolated(unsafe) static var testingForceVisionFailure = false
    nonisolated(unsafe) static var testingTimeoutPolicy: ProductCameraFusionTimeoutPolicy?
    nonisolated(unsafe) static var testingFailProxy = false
    nonisolated(unsafe) static var testingFailEncode = false
    nonisolated(unsafe) static var testingFailWrite = false
    nonisolated(unsafe) static var testingFailSharpness = false
    nonisolated(unsafe) static var testingFailQuality = false
    nonisolated(unsafe) static var testingFailFallbackPackage = false
    nonisolated(unsafe) static var testingTerminalCount = 0
    nonisolated(unsafe) static var testingLastTerminalReason: String?
    nonisolated(unsafe) static var testingLastTotalMs = 0
    nonisolated(unsafe) static var testingLastPackageReady = false
    nonisolated(unsafe) static var testingLastDiagnosticsTimeoutReason: String?
    /// DEBUG LAB one-shot. Next fusion that reaches validation takes the real `validationTimeout` owner.
    nonisolated(unsafe) static var debugForceValidationTimeout = false
    nonisolated(unsafe) static var testingDiagnosticsStageLog: [String] = []

    static func resetTestingHooks() {
        testingHoldStage = nil
        testingHold = nil
        testingForceTransform = nil
        testingRejectRegistration = false
        testingOverrideSubjectMask = nil
        testingForceVisionFailure = false
        testingTimeoutPolicy = nil
        testingFailProxy = false
        testingFailEncode = false
        testingFailWrite = false
        testingFailSharpness = false
        testingFailQuality = false
        testingFailFallbackPackage = false
        testingTerminalCount = 0
        testingLastTerminalReason = nil
        testingLastTotalMs = 0
        testingLastPackageReady = false
        testingLastDiagnosticsTimeoutReason = nil
        debugForceValidationTimeout = false
        testingDiagnosticsStageLog = []
        ProductCameraFusionEffectiveness.resetTestingHooks()
        ProductCameraFusionRegisteredFocusMap.resetTestingHooks()
        ProductCameraFusionAdaptiveAttribution.resetTestingHooks()
        ProductCameraFusionSubjectMaskAB.resetTestingHooks()
        ProductCameraFusionSubjectMask.resetTestingHooks()
        ProductCameraFusionSharpnessLoss.resetTestingHooks()
    }

    private static func consumeDebugForceValidationTimeout() -> Bool {
        if debugForceValidationTimeout {
            debugForceValidationTimeout = false
            return true
        }
        return false
    }

    static func cancelActive(reason: String) {
        let interrupted = state.withLock { box -> Bool in
            guard box.activeSequenceID != nil else { return false }
            box.generation += 1
            box.cancelReason = reason
            box.activeSequenceID = nil
            return true
        }
        if interrupted {
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_CANCEL",
                "reason=\(reason)"
            )
        }
    }

    static func testingSnapshotSubjectMaskAB() -> ProductCameraFusionSubjectMaskABReport? {
        state.withLock { $0.subjectMaskAB }
    }

    static func testingSnapshotSharpnessLoss() -> ProductCameraFusionSharpnessLossReport? {
        state.withLock { $0.sharpnessLoss }
    }

    static func hasActiveJob() -> Bool {
        state.withLock { $0.activeSequenceID != nil }
    }

    static func isFinalizingFallbackPackage() -> Bool {
        state.withLock { $0.finalizingFallbackPackage }
    }

    static func generation() -> UInt64 {
        state.withLock { $0.generation }
    }

    static func cleanupCount() -> Int {
        state.withLock { $0.cleanupCount }
    }

    static func retainedRasters() -> (sources: Int, tiles: Int, contactSheet: Bool) {
        state.withLock { ($0.retainedSourceRasters, $0.retainedTiles, $0.retainedContactSheet) }
    }

    static func bufferFlags() -> ProductCameraFusionBufferFlags {
        state.withLock { $0.flags }
    }

    static func run(
        sequenceID: UUID,
        frames: [ProductCameraBracketFrameRecord],
        bestSingleID: UUID?,
        tapPoint: CGPoint?,
        policy: ProductCameraFusionPolicy = .current,
        timeoutPolicy: ProductCameraFusionTimeoutPolicy = .current,
        shouldContinue: @escaping () -> Bool
    ) -> ProductCameraFusionJobResult {
        let resolvedTimeout = testingTimeoutPolicy ?? timeoutPolicy
        let generation = state.withLock { box -> UInt64 in
            box.generation += 1
            box.activeSequenceID = sequenceID
            box.cancelReason = nil
            box.flags = ProductCameraFusionBufferFlags()
            box.retainedSourceRasters = 0
            box.retainedTiles = 0
            box.retainedContactSheet = false
            box.stage = .begin
            box.armedSequenceID = sequenceID
            box.armedGeneration = box.generation
            box.beganAt = ProcessInfo.processInfo.systemUptime
            box.policy = policy
            box.bestSingleCaptureID = bestSingleID
            box.bestSingleRole = nil
            box.transforms = [:]
            box.eligibleCaptureIDs = []
            box.rejected = []
            box.sourceWidth = 0
            box.sourceHeight = 0
            box.fusedWidth = 0
            box.fusedHeight = 0
            box.candidateRendered = false
            box.validationCompleted = false
            box.validationWatchdogArmed = false
            box.coreWatchdogArmed = true
            box.diagnosticsWatchdogArmed = false
            box.qualityCompleted = false
            box.diagnosticsIncomplete = false
            box.diagnosticsTimeoutReason = nil
            box.timeoutStageOverride = nil
            box.adaptiveFusionAttribution = nil
            box.subjectMaskAB = nil
            box.sharpnessLoss = nil
            box.stageTimings = ProductCameraFusionStageTimings()
            box.registrationMs = 0
            box.mappingMs = 0
            box.renderingMs = 0
            box.validationMs = 0
            box.qualityMs = 0
            box.subjectMaskSource = nil
            box.subjectMaskReliable = nil
            box.subjectMaskReason = nil
            box.subjectCoveragePercent = nil
            box.packageReady = false
            box.packageFailed = false
            box.finalizingFallbackPackage = false
            box.canonicalGeometry = nil
            box.effectiveness = nil
            box.focusMapAB = nil
            return box.generation
        }
        let beginMB = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        var peakMB = beginMB
        func memory(_ event: String) {
            let observed = ProductCameraFoundationTelemetry.observedResidentMegabytes()
            peakMB = max(peakMB, observed)
            ProductCameraFoundationTelemetry.logFusionMemory(event, "sequence=\(sequenceID.uuidString)")
        }
        func current() -> Bool {
            let cancelled = state.withLock { box in
                box.generation != generation || box.cancelReason != nil
            }
            return !cancelled && shouldContinue()
        }
        func diagnosticsCurrent() -> Bool {
            current() && state.withLock { !$0.diagnosticsIncomplete }
        }
        var stageEnteredAt = ProcessInfo.processInfo.systemUptime
        func recordStageDuration(_ stage: ProductCameraFusionStage, ms: Int) {
            snapshot { box in
                switch stage {
                case .subjectMask: box.stageTimings.subjectMaskMs = ms
                case .register: box.stageTimings.registrationMs = ms
                case .focusMap: box.stageTimings.mappingMs = ms
                case .render: box.stageTimings.renderingMs = ms
                case .validate: box.stageTimings.validationMs = ms
                case .quality: box.stageTimings.qualityMs = ms
                case .sharpnessLoss:
                    box.stageTimings.sharpnessLossMs = ms
                    box.stageTimings.diagnosticsMs += ms
                case .effectiveness:
                    box.stageTimings.diagnosticsMs += ms
                case .focusMapAB:
                    box.stageTimings.focusMapABMs = ms
                    box.stageTimings.diagnosticsMs += ms
                case .subjectMaskAB:
                    box.stageTimings.maskABMs = ms
                    box.stageTimings.diagnosticsMs += ms
                case .encode: box.stageTimings.encodeMs = ms
                default: break
                }
            }
        }
        func hold(_ stage: ProductCameraFusionStage, previousOutcome: String = "continue") {
            let now = ProcessInfo.processInfo.systemUptime
            let previous = state.withLock { $0.stage }
            if previous != stage, previous != .idle {
                let durationMs = max(0, Int(((now - stageEnteredAt) * 1000).rounded()))
                recordStageDuration(previous, ms: durationMs)
                ProductCameraFoundationTelemetry.logFusion(
                    "FUSION_STAGE_EXIT",
                    "name=\(previous.rawValue) outcome=\(previousOutcome) durationMs=\(durationMs) generation=\(generation)"
                )
            }
            state.withLock { $0.stage = stage }
            stageEnteredAt = now
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_STAGE_ENTER",
                "name=\(stage.rawValue) generation=\(generation)"
            )
            if stage == .sharpnessLoss || stage == .subjectMaskAB || stage == .effectiveness || stage == .focusMapAB {
                testingDiagnosticsStageLog.append(stage.rawValue)
            }
            if testingHoldStage == stage {
                testingHold?()
            }
        }
        func snapshot(_ mutate: (inout JobState) -> Void) {
            state.withLockUnchecked(mutate)
        }
        func setFlags(_ mutate: @Sendable (inout ProductCameraFusionBufferFlags) -> Void) {
            state.withLock { box in
                mutate(&box.flags)
                box.retainedSourceRasters = box.flags.sourceRaster ? 1 : 0
                box.retainedTiles = 0
                box.retainedContactSheet = box.flags.contactSheet
            }
        }
        func parkUntilNotCurrent(capSeconds: TimeInterval) {
            let deadline = ProcessInfo.processInfo.systemUptime + capSeconds
            while ProcessInfo.processInfo.systemUptime < deadline {
                if !current(), !isFinalizingFallbackPackage() { return }
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        ProductCameraFoundationTelemetry.logFusion(
            "FUSION_BEGIN",
            "sequence=\(sequenceID.uuidString) generation=\(generation) frames=\(frames.count) timeoutPolicy=\(resolvedTimeout.version) overallSeconds=\(resolvedTimeout.overallSeconds) diagnosticsSeconds=\(resolvedTimeout.diagnosticsSeconds)"
        )
        memory("begin")
        startWatchdogs(
            sequenceID: sequenceID,
            generation: generation,
            policy: resolvedTimeout
        )
        hold(.begin)

        let started = ProcessInfo.processInfo.systemUptime
        var registrationMs = 0
        var mappingMs = 0
        var renderingMs = 0
        var validationMs = 0
        var qualityMs = 0
        var subjectMaskResult: ProductCameraSubjectMask?
        var focusMapResult: ProductCameraFocusMap?

        let plan = ProductCameraFusionPlanner.plan(
            frames: frames,
            bestSingleID: bestSingleID,
            sequenceID: sequenceID,
            policy: policy,
            fileExists: { role in
                ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: role) != nil
            },
            encodedIsValid: { role in
                guard let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: role) else {
                    return false
                }
                return ProductCameraFoundationImageIO.encodedInfo(from: data) != nil
            }
        )
        snapshot { box in
            box.bestSingleCaptureID = plan.bestSingle?.captureID ?? bestSingleID
            box.bestSingleRole = plan.bestSingle?.role
            box.eligibleCaptureIDs = plan.eligible.map(\.captureID)
            box.rejected = plan.rejected
            box.sourceWidth = plan.bestSingle?.encodedPixelWidth ?? 0
            box.sourceHeight = plan.bestSingle?.encodedPixelHeight ?? 0
        }

        func finish(
            classification: ProductCameraFusionClassification,
            reason: String?,
            candidateRendered: Bool,
            candidateAccepted: Bool,
            validation: ProductCameraFusionValidation?,
            quality: ProductCameraFusionQualityReport? = nil,
            transforms: [UUID: ProductCameraFusionTransform],
            sourceSize: (Int, Int),
            fusedSize: (Int, Int)
        ) -> ProductCameraFusionJobResult {
            state.withLock { $0.diagnosticsWatchdogArmed = false }
            let claimed = claimTerminal(generation: generation)
            let ending = ProductCameraFoundationTelemetry.observedResidentMegabytes()
            peakMB = max(peakMB, ending)
            let totalMs = Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded())
            if claimed {
                testingLastTotalMs = totalMs
            }
            let sharpnessAvailable = validation?.sharpnessAnalysisAvailable ?? false
            let bestSharp = validation?.bestSingleSharpness.sharpnessRaw
            let fusedSharp = validation?.fusedSharpness.sharpnessRaw
            let improvement = validation?.sharpnessChangePercent
            let fallbackIsResult = classification != .fusionImproved || !candidateAccepted
            let isTimeout = reason == "validationTimeout" || reason == "overallTimeout"
            let timeoutMeta = state.withLock { box -> (String?, Bool, String?, ProductCameraFusionAdaptiveAttributionReport?, ProductCameraFusionStageTimings) in
                let stage = isTimeout
                    ? box.stage.rawValue
                    : (box.diagnosticsTimeoutReason != nil ? (box.timeoutStageOverride ?? box.stage.rawValue) : nil)
                return (stage, box.diagnosticsIncomplete, box.diagnosticsTimeoutReason, box.adaptiveFusionAttribution, box.stageTimings)
            }
            let timeoutStage = timeoutMeta.0
            let document = ProductCameraFusionAnalysisDocument(
                schemaVersion: ProductCameraFusionAnalysisDocument.currentSchemaVersion,
                policyVersion: policy.version,
                sequenceID: sequenceID,
                classification: classification,
                fallbackReason: reason,
                bestSingleCaptureID: plan.bestSingle?.captureID,
                eligibleCaptureIDs: plan.eligible.map(\.captureID),
                rejected: plan.rejected,
                transforms: transforms,
                policy: policy,
                sourcePixelWidth: sourceSize.0,
                sourcePixelHeight: sourceSize.1,
                fusedPixelWidth: fusedSize.0,
                fusedPixelHeight: fusedSize.1,
                bestSingleProductSharpness: bestSharp,
                fusedProductSharpness: fusedSharp,
                measuredImprovement: improvement,
                sharpnessRatio: validation?.sharpnessRatio,
                sharpnessChangePercent: validation?.sharpnessChangePercent,
                validation: validation,
                candidateRendered: candidateRendered,
                candidateAccepted: candidateAccepted,
                artifactChecksPassed: validation?.artifactChecksPassed ?? false,
                sharpnessAnalysisAvailable: sharpnessAvailable,
                fallbackIsResultOfRecord: fallbackIsResult,
                memory: ProductCameraFusionMemorySnapshot(
                    beginResidentMB: beginMB,
                    peakResidentMB: peakMB,
                    endingResidentMB: ending
                ),
                durations: ProductCameraFusionDurations(
                    registrationMs: registrationMs,
                    mappingMs: mappingMs,
                    renderingMs: renderingMs,
                    validationMs: validationMs,
                    qualityMs: qualityMs,
                    totalMs: totalMs
                ),
                subjectMaskSource: subjectMaskResult?.source.rawValue,
                subjectMaskReliable: subjectMaskResult?.reliable,
                subjectMaskReason: subjectMaskResult?.reason,
                subjectCoveragePercent: subjectMaskResult?.coveragePercent
                    ?? validation?.subjectCoveragePercent,
                contributedSubjectPercent: validation?.contributedSubjectPercent
                    ?? (focusMapResult.map { ProductCameraFocusMapBuilder.contributedSubjectPercent(map: $0) }),
                changedBackgroundPercent: quality?.backgroundChangedPercent
                    ?? validation?.changedBackgroundPercent,
                timeoutStage: timeoutStage,
                validationCompleted: validation != nil,
                terminalExactOnce: claimed,
                quality: quality,
                resultOfRecord: candidateAccepted ? "fused" : "bestSingle",
                canonicalGeometry: state.withLock { $0.canonicalGeometry },
                effectiveness: state.withLock { $0.effectiveness },
                focusMapAB: state.withLock { $0.focusMapAB },
                adaptiveFusionAttribution: timeoutMeta.3,
                subjectMaskAB: state.withLock { $0.subjectMaskAB },
                sharpnessLossAnalysis: state.withLock { $0.sharpnessLoss },
                diagnosticsIncomplete: timeoutMeta.1 ? true : nil,
                diagnosticsTimeoutReason: timeoutMeta.2,
                stageTimings: timeoutMeta.4
            )
            let folderExists = FileManager.default.fileExists(
                atPath: ProductCameraAdaptiveBracketStore.sequenceURL(sequenceID).path
            )
            if claimed, folderExists {
                let ready = finalizeFallbackPackage(
                    document: document,
                    bestSingleRole: plan.bestSingle?.role
                )
                snapshot { box in
                    box.packageReady = ready
                    box.packageFailed = !ready
                }
                testingLastPackageReady = ready
            }
            if !claimed {
                subjectMaskResult?.releaseBuffers()
                subjectMaskResult = nil
                focusMapResult = nil
                _ = release(generation: generation, sequenceID: sequenceID)
                return ProductCameraFusionJobResult(
                    sequenceID: sequenceID,
                    generation: generation,
                    classification: classification,
                    fallbackReason: reason,
                    candidateRendered: candidateRendered,
                    candidateAccepted: false,
                    released: true
                )
            }
            if classification != .fusionImproved {
                ProductCameraFoundationTelemetry.logFusion(
                    "BEST_SINGLE_FALLBACK",
                    "reason=\(reason ?? classification.rawValue) sequence=\(sequenceID.uuidString)"
                )
            }
            subjectMaskResult?.releaseBuffers()
            subjectMaskResult = nil
            focusMapResult = nil
            ProductCameraFoundationTelemetry.logFusion(
                "SUBJECT_MASK_RELEASED",
                "proxy=false raster=false"
            )
            let released = release(generation: generation, sequenceID: sequenceID)
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_END",
                "sequence=\(sequenceID.uuidString) class=\(classification.rawValue) fused=\(candidateAccepted) totalMs=\(totalMs)"
            )
            testingTerminalCount += 1
            testingLastTerminalReason = reason
            scheduleDelayedMemory(sequenceID: sequenceID)
            return ProductCameraFusionJobResult(
                sequenceID: sequenceID,
                generation: generation,
                classification: classification,
                fallbackReason: reason,
                candidateRendered: candidateRendered,
                candidateAccepted: candidateAccepted,
                released: released
            )
        }

        guard current() else {
            return finish(
                classification: .fusionFailed,
                reason: "cancelled",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (0, 0),
                fusedSize: (0, 0)
            )
        }

        guard let best = plan.bestSingle, plan.canFuse else {
            return finish(
                classification: .fusionUnavailable,
                reason: plan.fallbackReason ?? "fusionUnavailable",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (plan.bestSingle?.encodedPixelWidth ?? 0, plan.bestSingle?.encodedPixelHeight ?? 0),
                fusedSize: (0, 0)
            )
        }

        hold(.subjectMask)
        memory("subject-mask")
        guard current() else {
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringSubjectMask",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }
        setFlags { $0.subjectMaskProxy = true }
        if var override = testingOverrideSubjectMask {
            override.generation = generation
            override.sequenceID = sequenceID
            subjectMaskResult = override
            ProductCameraFoundationTelemetry.logFusion(
                "SUBJECT_MASK_BEGIN",
                "sequence=\(sequenceID.uuidString) generation=\(generation)"
            )
            ProductCameraFoundationTelemetry.logFusion(
                "SUBJECT_MASK_END",
                "source=\(override.source.rawValue) coveragePercent=\(String(format: "%.4f", override.coveragePercent)) componentCount=\(override.componentCount) borderTouchPercent=\(String(format: "%.4f", override.borderTouchPercent)) reliable=\(override.reliable) reason=\(override.reason)"
            )
        } else if let bestData = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: best.role) {
            subjectMaskResult = ProductCameraFusionSubjectMask.generate(
                encodedBestSingle: bestData,
                tapPoint: tapPoint,
                generation: generation,
                sequenceID: sequenceID,
                forceVisionFailure: testingForceVisionFailure
            )
        } else {
            subjectMaskResult = ProductCameraFusionSubjectMask.evaluate(
                binary: [],
                width: 0,
                height: 0,
                source: .unavailable,
                tapPoint: tapPoint,
                generation: generation,
                sequenceID: sequenceID
            )
        }
        let maskHasRaster = subjectMaskResult?.hasRaster == true
        let maskSource = subjectMaskResult?.source.rawValue
        let maskReliable = subjectMaskResult?.reliable
        let maskReason = subjectMaskResult?.reason
        let maskCoverage = subjectMaskResult?.coveragePercent
        setFlags {
            $0.subjectMaskProxy = false
            $0.subjectMaskRaster = maskHasRaster
        }
        snapshot { box in
            box.subjectMaskSource = maskSource
            box.subjectMaskReliable = maskReliable
            box.subjectMaskReason = maskReason
            box.subjectCoveragePercent = maskCoverage
        }
        if current(), let mask = subjectMaskResult, let png = ProductCameraFusionSubjectMask.diagnosticPNG(mask) {
            try? ProductCameraFusionStore.writeSubjectMask(sequenceID: sequenceID, data: png)
        }
        guard current() else {
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringSubjectMask",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }
        guard let subjectMask = subjectMaskResult, subjectMask.reliable, subjectMask.hasRaster,
              subjectMask.generation == generation, subjectMask.sequenceID == sequenceID else {
            return finish(
                classification: .fusionUnavailable,
                reason: subjectMaskResult?.reason ?? "subjectMaskUnavailable",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }
        let productMask = subjectMask.gridCells(
            grid: policy.mapGrid,
            occupancyThreshold: ProductCameraSubjectMaskPolicy.current.cellOccupancyThreshold
        )
        if !productMask.contains(true) {
            return finish(
                classification: .fusionUnavailable,
                reason: "subjectMaskEmptyGrid",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: [:],
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }

        memory("registration")
        let registerStarted = ProcessInfo.processInfo.systemUptime
        var transforms: [UUID: ProductCameraFusionTransform] = [:]
        var acceptedFrames: [ProductCameraBracketFrameRecord] = []
        autoreleasepool {
            guard let bestData = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: best.role),
                  let bestProxy = ProductCameraFoundationImageIO.workingProxyCGImage(
                    from: bestData,
                    maxLongEdge: policy.registrationProxyMaxLongEdge
                  ) else { return }
            setFlags { $0.registrationProxies = true; $0.sourceRaster = false }
            let encoded = ProductCameraFoundationImageIO.encodedInfo(from: bestData)
            let plannedWorking = ProductCameraFusionRenderer.plannedWorkingSize(
                proxyWidth: bestProxy.width,
                proxyHeight: bestProxy.height,
                encodedWidth: encoded?.pixelWidth ?? 0,
                encodedHeight: encoded?.pixelHeight ?? 0,
                maxLongEdge: policy.workingMaxLongEdge
            )
            transforms[best.captureID] = .identity(
                proxyWidth: bestProxy.width,
                proxyHeight: bestProxy.height,
                workingWidth: plannedWorking.0,
                workingHeight: plannedWorking.1
            )
            acceptedFrames.append(best)
            snapshot { box in
                box.transforms = transforms
            }
            hold(.register)
            for frame in plan.eligible where frame.captureID != best.captureID {
                guard current() else { return }
                autoreleasepool {
                    guard let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frame.role),
                          let proxy = ProductCameraFoundationImageIO.workingProxyCGImage(
                            from: data,
                            maxLongEdge: policy.registrationProxyMaxLongEdge
                          ) else {
                        transforms[frame.captureID] = ProductCameraFrameRegistrar.rejected(
                            reason: "corruptJPEG",
                            proxyWidth: 0,
                            proxyHeight: 0,
                            workingWidth: plannedWorking.0,
                            workingHeight: plannedWorking.1
                        )
                        return
                    }
                    var transform: ProductCameraFusionTransform
                    if testingRejectRegistration {
                        transform = ProductCameraFrameRegistrar.rejected(
                            reason: "lowConfidence",
                            proxyWidth: proxy.width,
                            proxyHeight: proxy.height,
                            workingWidth: plannedWorking.0,
                            workingHeight: plannedWorking.1
                        )
                    } else if var forced = testingForceTransform {
                        forced.proxyWidth = proxy.width
                        forced.proxyHeight = proxy.height
                        forced.resolveWorking(width: plannedWorking.0, height: plannedWorking.1)
                        if !policy.acceptsRegistrationConfidence(forced.confidence) {
                            forced.accepted = false
                            forced.rejectionReason = "lowConfidence"
                        }
                        transform = forced
                    } else {
                        transform = ProductCameraFrameRegistrar.register(
                            reference: bestProxy,
                            candidate: proxy,
                            productMask: productMask,
                            grid: policy.mapGrid,
                            workingWidth: plannedWorking.0,
                            workingHeight: plannedWorking.1,
                            policy: policy
                        )
                    }
                    if !ProductCameraFusionPlanner.acceptsRegisteredTransform(transform, policy: policy) {
                        if transform.rejectionReason == nil,
                           !policy.acceptsRegistrationConfidence(transform.confidence) {
                            transform.accepted = false
                            transform.rejectionReason = "lowConfidence"
                        } else {
                            transform.accepted = false
                        }
                    }
                    transforms[frame.captureID] = transform
                    snapshot { box in
                        box.transforms = transforms
                    }
                    if ProductCameraFusionPlanner.acceptsRegisteredTransform(transform, policy: policy) {
                        acceptedFrames.append(frame)
                    }
                }
            }
            setFlags { $0.registrationProxies = false }
        }
        registrationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - registerStarted) * 1000).rounded()))
        snapshot { box in
            box.transforms = transforms
            box.registrationMs = registrationMs
        }

        guard current() else {
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringRegistration",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }
        if acceptedFrames.count < 2 {
            return finish(
                classification: .fusionRejectedAlignment,
                reason: "failedRegistration",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }

        hold(.focusMap)
        memory("focus-map")
        ProductCameraFoundationTelemetry.logFusion("FOCUS_MAP_BEGIN", "sequence=\(sequenceID.uuidString)")
        ProductCameraFoundationTelemetry.logFusion(
            "FOCUS_MAP_AB_BEGIN",
            "sequence=\(sequenceID.uuidString) grid=\(policy.mapGrid) proxyMax=\(policy.registrationProxyMaxLongEdge) planes=\(acceptedFrames.count)"
        )
        let mapStarted = ProcessInfo.processInfo.systemUptime
        var planeScores: [[Double]] = []
        var registeredScores: [[Double]] = []
        var registeredCoverage: [[Double]] = []
        var retainedPlaneScores: [[Double]] = []
        var retainedRegisteredScores: [[Double]] = []
        var retainedRegisteredCoverage: [[Double]] = []
        var controlMapMs = 0
        var registeredMapMs = 0
        var registeredMapCancelled = false
        autoreleasepool {
            for (index, frame) in acceptedFrames.enumerated() {
                guard current() else { return }
                guard let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frame.role),
                      let proxy = ProductCameraFoundationImageIO.workingProxyCGImage(
                        from: data,
                        maxLongEdge: policy.registrationProxyMaxLongEdge
                      ),
                      let raster = CaptureSharpnessKernel.rasterize(
                        cgImage: proxy,
                        maxLongEdge: CGFloat(policy.registrationProxyMaxLongEdge)
                      )
                else {
                    let empty = [Double](repeating: 0, count: policy.mapGrid * policy.mapGrid)
                    planeScores.append(empty)
                    registeredScores.append(empty)
                    registeredCoverage.append([Double](repeating: 0, count: empty.count))
                    continue
                }
                let controlStarted = ProcessInfo.processInfo.systemUptime
                planeScores.append(ProductCameraBracketAnalyzer.tileMap(raster: raster, grid: policy.mapGrid))
                controlMapMs += max(0, Int(((ProcessInfo.processInfo.systemUptime - controlStarted) * 1000).rounded()))
                if index == 0 {
                    registeredScores.append(planeScores[planeScores.count - 1])
                    registeredCoverage.append([Double](repeating: 1, count: policy.mapGrid * policy.mapGrid))
                } else {
                    let transform = transforms[frame.captureID] ?? .identity(
                        proxyWidth: raster.width,
                        proxyHeight: raster.height
                    )
                    ProductCameraFusionRegisteredFocusMap.logTransform(
                        frame: frame,
                        transform: transform,
                        rasterWidth: raster.width,
                        rasterHeight: raster.height
                    )
                    ProductCameraFoundationTelemetry.logFusion(
                        "REGISTERED_MAP_PLANE_BEGIN",
                        "role=\(frame.role.rawValue) capture=\(frame.captureID.uuidString) proxy=\(raster.width)x\(raster.height) grid=\(policy.mapGrid) translationProxy=(\(String(format: "%.3f", transform.translationProxyX)),\(String(format: "%.3f", transform.translationProxyY)))"
                    )
                    let scored = ProductCameraFusionRegisteredFocusMap.tileMap(
                        raster: raster,
                        transform: transform,
                        grid: policy.mapGrid,
                        productMask: productMask,
                        shouldContinue: current
                    )
                    registeredMapMs += scored.stats.durationMs
                    ProductCameraFoundationTelemetry.logFusion(
                        "REGISTERED_MAP_PLANE_END",
                        "role=\(frame.role.rawValue) durationMs=\(scored.stats.durationMs) proxy=\(scored.stats.proxyWidth)x\(scored.stats.proxyHeight) grid=\(scored.stats.grid) subjectCells=\(scored.stats.subjectCells) validCells=\(scored.stats.validCells) sampledPixels=\(scored.stats.sampledPixels) allocatedBytes=\(scored.stats.allocatedBytes) integerFastPath=\(scored.stats.usedIntegerFastPath) scoringTranslation=(\(String(format: "%.3f", scored.stats.scoringTranslationX)),\(String(format: "%.3f", scored.stats.scoringTranslationY)))"
                    )
                    if scored.cancelled {
                        registeredMapCancelled = true
                        break
                    }
                    registeredScores.append(scored.scores)
                    registeredCoverage.append(scored.validFraction)
                }
            }
            retainedPlaneScores = planeScores
            retainedRegisteredScores = registeredScores
            retainedRegisteredCoverage = registeredCoverage
        }
        planeScores = retainedPlaneScores
        registeredScores = retainedRegisteredScores
        registeredCoverage = retainedRegisteredCoverage
        var focusMap = ProductCameraFocusMapBuilder.build(
            planeScores: planeScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: policy
        )
        focusMap.attachSubjectMask(subjectMask)
        var registeredFocusMap = ProductCameraFocusMapBuilder.build(
            planeScores: registeredScores.isEmpty ? planeScores : registeredScores,
            bestSingleIndex: 0,
            productMask: productMask,
            policy: policy
        )
        registeredFocusMap.attachSubjectMask(subjectMask)
        focusMapResult = focusMap
        mappingMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - mapStarted) * 1000).rounded()))
        snapshot { box in
            box.mappingMs = mappingMs
        }
        ProductCameraFoundationTelemetry.logFusion(
            "FOCUS_MAP_AB_COMPUTE_END",
            "sequence=\(sequenceID.uuidString) controlMapMs=\(controlMapMs) registeredMapMs=\(registeredMapMs) totalMapMs=\(mappingMs) cancelled=\(registeredMapCancelled)"
        )
        let contributed = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: focusMap)
        ProductCameraFoundationTelemetry.logFusion(
            "FOCUS_MAP_END",
            "sequence=\(sequenceID.uuidString) grid=\(focusMap.grid) planes=\(acceptedFrames.count) subjectCoveragePercent=\(String(format: "%.4f", subjectMask.coveragePercent)) contributedSubjectPercent=\(contributed.map { String(format: "%.3f", $0) }.joined(separator: ","))"
        )

        guard current() else {
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringFocusMap",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }

        let complementContributes = (1..<acceptedFrames.count).contains {
            ProductCameraFocusMapBuilder.hasContribution(plane: $0, map: focusMap)
        }
        if current() {
            let attributionStarted = ProcessInfo.processInfo.systemUptime
            let attribution = ProductCameraFusionAdaptiveAttribution.analyze(
                sequenceID: sequenceID,
                frames: acceptedFrames,
                focusMap: focusMap,
                planeScores: planeScores,
                registeredScores: registeredScores,
                tapPoint: tapPoint,
                policy: policy,
                writeArtifacts: false,
                shouldContinue: current
            )
            let attributionMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - attributionStarted) * 1000).rounded()))
            snapshot { box in
                box.adaptiveFusionAttribution = attribution
                box.stageTimings.attributionComputeMs = max(attribution.computeMs, attributionMs)
            }
            ProductCameraFoundationTelemetry.logFusion(
                "ADAPTIVE_FUSION_ATTRIBUTION_COMPUTE_END",
                "sequence=\(sequenceID.uuidString) tiles=\(attribution.tiles.count) planes=\(attribution.planes.count) computeMs=\(attribution.computeMs) afterFocusMap=true complementContributes=\(complementContributes)"
            )
        }
        if current() {
            let maskCompute = ProductCameraFusionSubjectMaskAB.compute(
                frames: acceptedFrames,
                controlMap: focusMap,
                planeScores: planeScores,
                tapPoint: tapPoint,
                policy: policy,
                shouldContinue: current
            )
            snapshot { box in
                box.subjectMaskAB = maskCompute.report
                box.stageTimings.maskABMs = maskCompute.report.timings.computeMs
            }
        }
        snapshot {
            $0.focusMapAB = ProductCameraFusionRegisteredFocusMap.compare(
                control: focusMap,
                registered: registeredFocusMap,
                controlScores: planeScores,
                registeredScores: registeredScores,
                registeredCoverage: registeredCoverage,
                frames: acceptedFrames,
                policy: policy,
                timings: ProductCameraFusionFocusMapABTimings(
                    controlMapMs: controlMapMs,
                    registeredMapMs: registeredMapMs,
                    controlRenderMs: 0,
                    registeredRenderMs: 0,
                    controlQualityMs: 0,
                    registeredQualityMs: 0,
                    totalMs: 0
                ),
                cancelled: registeredMapCancelled
            )
        }
        if !complementContributes {
            if current(), let computed = state.withLock({ $0.adaptiveFusionAttribution }) {
                let wrote = ProductCameraFusionAdaptiveAttribution.writeArtifacts(
                    sequenceID: sequenceID,
                    report: computed,
                    fusionGrid: focusMap.grid,
                    bestPixels: nil,
                    fusedPixels: nil,
                    width: 0,
                    height: 0,
                    bytesPerRow: 0
                )
                if !wrote {
                    snapshot { box in
                        if var report = box.adaptiveFusionAttribution {
                            report.artifactsFailed = true
                            box.adaptiveFusionAttribution = report
                        }
                    }
                }
            }
            let ab = runFocusMapABExperiment(
                sequenceID: sequenceID,
                frames: acceptedFrames,
                transforms: transforms,
                controlMap: focusMap,
                registeredMap: registeredFocusMap,
                controlScores: planeScores,
                registeredScores: registeredScores,
                registeredCoverage: registeredCoverage,
                policy: policy,
                bestWorkingJPEG: ProductCameraAdaptiveBracketStore.encodedData(
                    sequenceID: sequenceID,
                    role: best.role
                ),
                bestValidation: nil,
                controlCanvas: nil,
                controlQuality: nil,
                controlRenderMs: 0,
                controlMapMs: controlMapMs,
                registeredMapMs: registeredMapMs,
                controlQualityMs: 0,
                registeredMapCancelled: registeredMapCancelled,
                shouldContinue: current
            )
            snapshot { $0.focusMapAB = ab }
            snapshot { box in
                box.coreWatchdogArmed = false
                box.validationWatchdogArmed = false
            }
            startDiagnosticsWatchdog(
                sequenceID: sequenceID,
                generation: generation,
                seconds: resolvedTimeout.diagnosticsSeconds
            )
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_DIAGNOSTICS_BEGIN",
                "sequence=\(sequenceID.uuidString) budgetSeconds=\(resolvedTimeout.diagnosticsSeconds) coreWatchdog=disarmed reason=noProductContributionMaskAB"
            )
            if diagnosticsCurrent() {
                hold(.subjectMaskAB, previousOutcome: "noProductContribution")
                let maskAB = runSubjectMaskABExperiment(
                    sequenceID: sequenceID,
                    frames: acceptedFrames,
                    transforms: transforms,
                    controlMap: focusMap,
                    planeScores: planeScores,
                    tapPoint: tapPoint,
                    policy: policy,
                    bestWorkingJPEG: ProductCameraAdaptiveBracketStore.encodedData(
                        sequenceID: sequenceID,
                        role: best.role
                    ),
                    bestValidation: nil,
                    controlCanvas: nil,
                    shouldContinue: diagnosticsCurrent
                )
                snapshot { $0.subjectMaskAB = maskAB }
            } else {
                snapshot { box in
                    box.diagnosticsIncomplete = true
                    if var report = box.subjectMaskAB {
                        report.incomplete = true
                        report.verdict = .adaptiveMaskInconclusive
                        box.subjectMaskAB = report
                    }
                }
            }
            snapshot { $0.diagnosticsWatchdogArmed = false }
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_DIAGNOSTICS_END",
                "sequence=\(sequenceID.uuidString) incomplete=\(state.withLock { $0.diagnosticsIncomplete }) maskABMs=\(state.withLock { $0.stageTimings.maskABMs })"
            )
            return finish(
                classification: .fusionNoMeaningfulGain,
                reason: "noProductContribution",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (0, 0)
            )
        }

        hold(.render)
        memory("render")
        ProductCameraFoundationTelemetry.logFusion("RENDER_BEGIN", "sequence=\(sequenceID.uuidString)")
        let renderStarted = ProcessInfo.processInfo.systemUptime
        var canvas: ProductCameraFusionRenderer.Canvas?
        var bestValidation: CGImage?
        var bestWorkingJPEG: Data?
        var rendererBaselineJPEG: Data?
        var fusedWidth = 0
        var fusedHeight = 0
        autoreleasepool {
            guard let bestData = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: best.role),
                  let canonicalBest = ProductCameraFusionCanonicalWorking.decode(
                    from: bestData,
                    maxLongEdge: policy.workingMaxLongEdge
                  )
            else { return }
            let built = ProductCameraFusionRenderer.makeCanvas(from: canonicalBest)
            fusedWidth = built.width
            fusedHeight = built.height
            let baselineHash = canonicalBest.pixelHash
            let rendererHash = ProductCameraFusionCanonicalWorking.pixelHash(
                pixels: built.pixels,
                width: built.width,
                height: built.height,
                bytesPerRow: built.bytesPerRow
            )
            let baselineCompare = ProductCameraFusionCanonicalWorking.compare(
                lhsPixels: canonicalBest.pixels,
                lhsWidth: canonicalBest.width,
                lhsHeight: canonicalBest.height,
                lhsBytesPerRow: canonicalBest.bytesPerRow,
                rhsPixels: built.pixels,
                rhsWidth: built.width,
                rhsHeight: built.height,
                rhsBytesPerRow: built.bytesPerRow
            )
            ProductCameraFoundationTelemetry.logFusion(
                "CANONICAL_BASELINE",
                "source=bestWorking pixels=\(canonicalBest.width)x\(canonicalBest.height) orientation=up hash=\(baselineHash)"
            )
            ProductCameraFoundationTelemetry.logFusion(
                "CANONICAL_RENDER_BASELINE",
                "pixels=\(built.width)x\(built.height) orientation=up hash=\(rendererHash)"
            )
            ProductCameraFoundationTelemetry.logFusion(
                "CANONICAL_BASELINE_COMPARE",
                "equal=\(baselineCompare.equal) maxDelta=\(baselineCompare.maxDelta) meanDelta=\(String(format: "%.4f", baselineCompare.meanDelta))"
            )
            bestWorkingJPEG = ProductCameraFusionRenderer.encodeJPEG(from: built, quality: 0.92)
            rendererBaselineJPEG = bestWorkingJPEG
            snapshot {
                $0.canonicalGeometry = ProductCameraFusionCanonicalGeometry(
                    workingWidth: built.width,
                    workingHeight: built.height,
                    space: ProductCameraFusionWorkingSpace.name,
                    bestWorkingPixelHash: baselineHash,
                    rendererBaselinePixelHash: rendererHash,
                    fusedPixelHash: nil,
                    baselineEqual: baselineCompare.equal,
                    baselineMaxDelta: baselineCompare.maxDelta,
                    baselineMeanDelta: baselineCompare.meanDelta,
                    cropSpace: ProductCameraFusionWorkingSpace.name
                )
            }
            for id in transforms.keys {
                guard var aligned = transforms[id] else { continue }
                aligned.resolveWorking(width: built.width, height: built.height)
                transforms[id] = aligned
            }
            setFlags {
                $0.outputBuffer = true
                $0.sourceRaster = true
            }
            bestValidation = ProductCameraFusionRenderer.validationProxy(
                from: built,
                maxLongEdge: policy.validationProxyMaxLongEdge,
                shouldContinue: current
            )
            setFlags { $0.sourceRaster = false }
            for (index, frame) in acceptedFrames.enumerated() where index > 0 {
                guard current() else { return }
                guard ProductCameraFocusMapBuilder.hasContribution(plane: index, map: focusMap) else {
                    ProductCameraFoundationTelemetry.logFusion(
                        "RENDER_PLANE",
                        "sequence=\(sequenceID.uuidString) plane=\(index) role=\(frame.role.rawValue) skipped=noContribution"
                    )
                    continue
                }
                autoreleasepool {
                    guard let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: frame.role),
                          let plane = ProductCameraFusionCanonicalWorking.decode(
                            from: data,
                            maxLongEdge: policy.workingMaxLongEdge
                          ),
                          var transform = transforms[frame.captureID],
                          ProductCameraFusionPlanner.acceptsRegisteredTransform(transform, policy: policy)
                    else { return }
                    transform.resolveWorking(width: built.width, height: built.height)
                    transforms[frame.captureID] = transform
                    setFlags { $0.sourceRaster = true }
                    ProductCameraFoundationTelemetry.logFusion(
                        "RENDER_PLANE",
                        "sequence=\(sequenceID.uuidString) plane=\(index) role=\(frame.role.rawValue) translationWorking=(\(String(format: "%.2f", transform.translationWorkingX)),\(String(format: "%.2f", transform.translationWorkingY)))"
                    )
                    memory("render-plane")
                    _ = ProductCameraFusionRenderer.blendPlane(
                        canvas: built,
                        source: plane,
                        planeIndex: index,
                        transform: transform,
                        map: focusMap,
                        shouldContinue: current
                    )
                    setFlags { $0.sourceRaster = false }
                }
            }
            canvas = built
            if let live = canvas {
                let fusedHash = ProductCameraFusionCanonicalWorking.pixelHash(
                    pixels: live.pixels,
                    width: live.width,
                    height: live.height,
                    bytesPerRow: live.bytesPerRow
                )
                snapshot { box in
                    box.canonicalGeometry?.fusedPixelHash = fusedHash
                }
                ProductCameraFoundationTelemetry.logFusion(
                    "CANONICAL_FUSED",
                    "pixels=\(live.width)x\(live.height) orientation=up hash=\(fusedHash)"
                )
            }
        }
        renderingMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - renderStarted) * 1000).rounded()))
        ProductCameraFoundationTelemetry.logFusion("RENDER_END", "sequence=\(sequenceID.uuidString)")
        snapshot { box in
            box.transforms = transforms
            box.renderingMs = renderingMs
            box.fusedWidth = fusedWidth
            box.fusedHeight = fusedHeight
            box.candidateRendered = canvas != nil
        }

        guard current() else {
            canvas?.releasePixels()
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringRender",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (fusedWidth, fusedHeight)
            )
        }
        guard let liveCanvas = canvas else {
            return finish(
                classification: .fusionFailed,
                reason: "renderFailed",
                candidateRendered: false,
                candidateAccepted: false,
                validation: nil,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (fusedWidth, fusedHeight)
            )
        }

        memory("validation")
        let bestProxyLabel = bestValidation.map { "\($0.width)x\($0.height)" } ?? "nil"
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_BEGIN",
            "sequence=\(sequenceID.uuidString) bestProxy=\(bestProxyLabel) subjectMask=\(focusMap.subjectWidth)x\(focusMap.subjectHeight) policyVersion=\(policy.version) maxLongEdge=\(policy.validationProxyMaxLongEdge) collapseTiles=9"
        )
        state.withLock { $0.stage = .validate }
        let forceValidationTimeout = consumeDebugForceValidationTimeout()
        if forceValidationTimeout {
            ProductCameraFoundationTelemetry.logFusion(
                "VALIDATION_FORCE_TIMEOUT",
                "sequence=\(sequenceID.uuidString) armed=true watchdogSeconds=0.05"
            )
        } else {
            startValidationWatchdog(
                sequenceID: sequenceID,
                generation: generation,
                seconds: resolvedTimeout.validationSeconds
            )
        }
        hold(.validate)
        let validateStarted = ProcessInfo.processInfo.systemUptime
        ProductCameraFoundationTelemetry.logFusion("VALIDATION_PROXY_BEGIN", "sequence=\(sequenceID.uuidString)")
        let fusedValidation: CGImage?
        if testingFailProxy {
            fusedValidation = nil
            ProductCameraFoundationTelemetry.logFusion(
                "VALIDATION_PROXY_END",
                "sequence=\(sequenceID.uuidString) outcome=failure"
            )
        } else {
            fusedValidation = ProductCameraFusionRenderer.validationProxy(
                from: liveCanvas,
                maxLongEdge: policy.validationProxyMaxLongEdge,
                shouldContinue: current
            )
            ProductCameraFoundationTelemetry.logFusion(
                "VALIDATION_PROXY_END",
                "sequence=\(sequenceID.uuidString) outcome=\(fusedValidation == nil ? (current() ? "failure" : "cancellation") : "success") fusedProxy=\(fusedValidation.map { "\($0.width)x\($0.height)" } ?? "nil") bestProxy=\(bestValidation.map { "\($0.width)x\($0.height)" } ?? "nil")"
            )
        }
        setFlags { $0.validationRaster = fusedValidation != nil }
        if forceValidationTimeout, current() {
            ProductCameraFoundationTelemetry.logFusion("VALIDATION_SHARPNESS_BEGIN", "sequence=\(sequenceID.uuidString)")
            ProductCameraFoundationTelemetry.logFusion("VALIDATION_ARTIFACTS_BEGIN", "sequence=\(sequenceID.uuidString)")
            startValidationWatchdog(sequenceID: sequenceID, generation: generation, seconds: 0.05)
            parkUntilNotCurrent(capSeconds: 2)
            if current() {
                completeTimeoutIfNeeded(sequenceID: sequenceID, reason: "validationTimeout")
            }
        }
        let validation: ProductCameraFusionValidation
        if forceValidationTimeout {
            let unavailable = ProductCameraFusionSharpness.unavailable("validationTimeout")
            validation = ProductCameraFusionValidation(
                decodes: false,
                dimensionsMatch: false,
                orientationUp: true,
                sharpnessAnalysisAvailable: false,
                bestSingleSharpness: unavailable,
                fusedSharpness: unavailable,
                productCoverageGain: nil,
                globalQualityDrop: nil,
                sharpnessRatio: nil,
                sharpnessChangePercent: nil,
                artifacts: ProductCameraFusionArtifactChecks(
                    gridSeamRatio: 0,
                    backgroundReplacementPercent: 0,
                    ghostEdgeScore: 0,
                    blackGapPercent: 1,
                    meanAbsLumaDelta: 1,
                    passed: false,
                    failedChecks: ["validationTimeout"]
                ),
                artifactChecksPassed: false,
                passed: false,
                reason: "validationTimeout"
            )
        } else if let fusedValidation, let bestValidation {
            validation = ProductCameraFusionValidator.validate(
                fused: fusedValidation,
                bestSingle: bestValidation,
                map: focusMap,
                expectedWidth: fusedValidation.width,
                expectedHeight: fusedValidation.height,
                policy: policy,
                forceSharpnessFailure: testingFailSharpness,
                shouldContinue: current
            )
        } else {
            let unavailable = ProductCameraFusionSharpness.unavailable("validationProxyFailed")
            validation = ProductCameraFusionValidation(
                decodes: false,
                dimensionsMatch: false,
                orientationUp: true,
                sharpnessAnalysisAvailable: false,
                bestSingleSharpness: unavailable,
                fusedSharpness: unavailable,
                productCoverageGain: nil,
                globalQualityDrop: nil,
                sharpnessRatio: nil,
                sharpnessChangePercent: nil,
                artifacts: ProductCameraFusionArtifactChecks(
                    gridSeamRatio: 0,
                    backgroundReplacementPercent: 0,
                    ghostEdgeScore: 0,
                    blackGapPercent: 1,
                    meanAbsLumaDelta: 1,
                    passed: false,
                    failedChecks: ["validationProxyFailed"]
                ),
                artifactChecksPassed: false,
                passed: false,
                reason: "validationProxyFailed"
            )
        }
        validationMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - validateStarted) * 1000).rounded()))
        snapshot { box in
            box.validationMs = validationMs
            if !forceValidationTimeout {
                box.validationCompleted = true
            }
        }
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION",
            "sequence=\(sequenceID.uuidString) passed=\(validation.passed) reason=\(validation.reason) gainPercent=\(validation.sharpnessChangePercent.map { String(format: "%.3f", $0) } ?? "nil") ratio=\(validation.sharpnessRatio.map { String(format: "%.4f", $0) } ?? "nil") rawBest=\(validation.bestSingleSharpness.sharpnessRaw.map { String(format: "%.6f", $0) } ?? "nil") rawFused=\(validation.fusedSharpness.sharpnessRaw.map { String(format: "%.6f", $0) } ?? "nil") subjectCoveragePercent=\(String(format: "%.4f", subjectMask.coveragePercent)) changedBackgroundPercent=\(validation.changedBackgroundPercent.map { String(format: "%.4f", $0) } ?? "nil") maskSource=\(subjectMask.source.rawValue) maskReliable=\(subjectMask.reliable) sharpnessAvailable=\(validation.sharpnessAnalysisAvailable)"
        )
        let validationOutcome: String
        if validation.reason == "validationTimeout" || validation.reason == "overallTimeout" {
            validationOutcome = "timeout"
        } else if !current() {
            validationOutcome = "cancellation"
        } else if validation.passed {
            validationOutcome = "success"
        } else {
            validationOutcome = "failure"
        }
        ProductCameraFoundationTelemetry.logFusion(
            "VALIDATION_END",
            "sequence=\(sequenceID.uuidString) outcome=\(validationOutcome)"
        )
        var qualityReport: ProductCameraFusionQualityReport?
        var qualityMapPNG: Data?
        hold(.quality, previousOutcome: validationOutcome)
        memory("quality")
        let qualityStarted = ProcessInfo.processInfo.systemUptime
        if forceValidationTimeout {
            qualityReport = nil
        } else if !current() {
            qualityReport = .diagnosticFailure(reason: "cancelled")
        } else if testingFailQuality {
            ProductCameraFoundationTelemetry.logFusion(
                "QUALITY_BEGIN",
                "sequence=\(sequenceID.uuidString)"
            )
            qualityReport = .diagnosticFailure(reason: "qualityDiagnosticsFailed")
            if let report = qualityReport {
                ProductCameraFusionQualityEvaluator.logTelemetry(sequenceID: sequenceID, report: report)
            }
        } else if let fusedValidation, let bestValidation {
            ProductCameraFoundationTelemetry.logFusion(
                "QUALITY_BEGIN",
                "sequence=\(sequenceID.uuidString)"
            )
            let evaluation = ProductCameraFusionQualityEvaluator.evaluate(
                fused: fusedValidation,
                bestSingle: bestValidation,
                map: focusMap,
                transforms: transforms,
                frames: acceptedFrames,
                bestSingleCaptureID: best.captureID,
                validation: validation,
                policy: policy,
                workingWidth: liveCanvas.width,
                workingHeight: liveCanvas.height,
                shouldContinue: current
            )
            qualityReport = evaluation.report
            qualityMapPNG = evaluation.mapPNG
            ProductCameraFusionQualityEvaluator.logTelemetry(sequenceID: sequenceID, report: evaluation.report)
        }
        qualityMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - qualityStarted) * 1000).rounded()))
        if let qualityReport {
            qualityMs = max(qualityMs, qualityReport.durationMs)
        }
        snapshot { box in
            box.qualityMs = qualityMs
        }

        let qualityStageCompleted = !forceValidationTimeout && current()
        if qualityStageCompleted {
            snapshot { box in
                box.qualityCompleted = true
                box.validationWatchdogArmed = false
                box.coreWatchdogArmed = false
            }
            startDiagnosticsWatchdog(
                sequenceID: sequenceID,
                generation: generation,
                seconds: resolvedTimeout.diagnosticsSeconds
            )
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_DIAGNOSTICS_BEGIN",
                "sequence=\(sequenceID.uuidString) budgetSeconds=\(resolvedTimeout.diagnosticsSeconds) coreWatchdog=disarmed"
            )
        }
        let qualityOutcome: String
        if forceValidationTimeout {
            qualityOutcome = "timeout"
        } else if !current() {
            qualityOutcome = "cancellation"
        } else if qualityReport?.diagnosticFailed == true {
            qualityOutcome = "failure"
        } else {
            qualityOutcome = "success"
        }

        var bestCanonical: CanonicalFusionWorkingImage?
        if qualityStageCompleted, diagnosticsCurrent() {
            hold(.sharpnessLoss, previousOutcome: qualityOutcome)
            memory("sharpness-loss")
            let reopenStarted = ProcessInfo.processInfo.systemUptime
            bestCanonical = bestWorkingJPEG.flatMap {
                ProductCameraFusionCanonicalWorking.reopenEncoded(
                    from: $0,
                    maxLongEdge: policy.workingMaxLongEdge
                )
            }
            let reopenMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - reopenStarted) * 1000).rounded()))
            snapshot { $0.stageTimings.reopenWorkingMs = reopenMs }
            ProductCameraFoundationTelemetry.logFusion(
                "DIAGNOSTICS_REOPEN_WORKING",
                "sequence=\(sequenceID.uuidString) durationMs=\(reopenMs) maxLongEdge=\(policy.workingMaxLongEdge) owner=sharpnessLoss"
            )
            let sharpnessLoss = ProductCameraFusionSharpnessLoss.analyze(
                sequenceID: sequenceID,
                frames: acceptedFrames,
                transforms: transforms,
                focusMap: focusMap,
                planeScores: planeScores,
                bestPixels: bestCanonical?.pixels ?? liveCanvas.pixels,
                fusedPixels: liveCanvas.pixels,
                width: liveCanvas.width,
                height: liveCanvas.height,
                bytesPerRow: liveCanvas.bytesPerRow,
                policy: policy,
                fusedJPEG: nil,
                bestValidation: bestValidation,
                controlQuality: qualityReport,
                writeArtifacts: true,
                shouldContinue: diagnosticsCurrent
            )
            snapshot { box in
                box.sharpnessLoss = sharpnessLoss
                box.stageTimings.sharpnessLossMs = sharpnessLoss.timings.totalMs
            }
        } else if qualityStageCompleted, !diagnosticsCurrent() {
            snapshot { $0.diagnosticsIncomplete = true }
        }

        if qualityStageCompleted, diagnosticsCurrent() {
            hold(.subjectMaskAB, previousOutcome: qualityOutcome)
            let maskAB = runSubjectMaskABExperiment(
                sequenceID: sequenceID,
                frames: acceptedFrames,
                transforms: transforms,
                controlMap: focusMap,
                planeScores: planeScores,
                tapPoint: tapPoint,
                policy: policy,
                bestWorkingJPEG: bestWorkingJPEG,
                bestValidation: bestValidation,
                controlCanvas: liveCanvas,
                shouldContinue: diagnosticsCurrent
            )
            snapshot { box in
                box.subjectMaskAB = maskAB
                box.stageTimings.maskABMs = maskAB.timings.totalMs
            }
        } else if qualityStageCompleted, !diagnosticsCurrent() {
            markSubjectMaskABIncompleteIfNeeded()
        }

        if qualityStageCompleted {
            memory("effectiveness")
            hold(.effectiveness, previousOutcome: qualityOutcome)
            ProductCameraFoundationTelemetry.logFusion(
                "EFFECTIVENESS_DEFERRED",
                "sequence=\(sequenceID.uuidString) reason=gate3B8SharpnessLossPriority"
            )
            if diagnosticsCurrent() {
                let deferred = ProductCameraFusionEffectiveness.deferredReport()
                snapshot { box in
                    box.effectiveness = deferred
                    box.stageTimings.effectivenessComputeMs = 0
                    box.stageTimings.effectivenessArtifactMs = 0
                }
            }
            if diagnosticsCurrent(), let computed = state.withLock({ $0.adaptiveFusionAttribution }) {
                let artifactStarted = ProcessInfo.processInfo.systemUptime
                let wrote = ProductCameraFusionAdaptiveAttribution.writeArtifacts(
                    sequenceID: sequenceID,
                    report: computed,
                    fusionGrid: focusMap.grid,
                    bestPixels: bestCanonical?.pixels ?? liveCanvas.pixels,
                    fusedPixels: liveCanvas.pixels,
                    width: liveCanvas.width,
                    height: liveCanvas.height,
                    bytesPerRow: liveCanvas.bytesPerRow
                )
                let artifactMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded()))
                snapshot { box in
                    box.stageTimings.attributionArtifactMs = artifactMs
                    if var report = box.adaptiveFusionAttribution {
                        report.artifactMs = artifactMs
                        report.artifactsFailed = !wrote
                        box.adaptiveFusionAttribution = report
                    }
                }
                ProductCameraFoundationTelemetry.logFusion(
                    "ADAPTIVE_FUSION_ATTRIBUTION_END",
                    "sequence=\(sequenceID.uuidString) tiles=\(computed.tiles.count) computeMs=\(computed.computeMs) artifactMs=\(artifactMs) artifactsWrote=\(wrote) cancelled=false"
                )
            } else if !diagnosticsCurrent() {
                snapshot { $0.diagnosticsIncomplete = true }
            }
        }

        if qualityStageCompleted, diagnosticsCurrent() {
            memory("focus-map-ab")
            hold(.focusMapAB, previousOutcome: "continue")
            let ab = runFocusMapABExperiment(
                sequenceID: sequenceID,
                frames: acceptedFrames,
                transforms: transforms,
                controlMap: focusMap,
                registeredMap: registeredFocusMap,
                controlScores: planeScores,
                registeredScores: registeredScores,
                registeredCoverage: registeredCoverage,
                policy: policy,
                bestWorkingJPEG: bestWorkingJPEG,
                bestValidation: bestValidation,
                controlCanvas: liveCanvas,
                controlQuality: qualityReport,
                controlRenderMs: renderingMs,
                controlMapMs: controlMapMs,
                registeredMapMs: registeredMapMs,
                controlQualityMs: qualityMs,
                registeredMapCancelled: registeredMapCancelled,
                shouldContinue: diagnosticsCurrent
            )
            snapshot { $0.focusMapAB = ab }
        } else if qualityStageCompleted, !diagnosticsCurrent() {
            snapshot { $0.diagnosticsIncomplete = true }
        }
        if qualityStageCompleted {
            snapshot { $0.diagnosticsWatchdogArmed = false }
            let timings = state.withLock { $0.stageTimings }
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_DIAGNOSTICS_END",
                "sequence=\(sequenceID.uuidString) incomplete=\(state.withLock { $0.diagnosticsIncomplete }) reopenMs=\(timings.reopenWorkingMs) sharpnessLossMs=\(timings.sharpnessLossMs) effectivenessComputeMs=\(timings.effectivenessComputeMs) effectivenessArtifactMs=\(timings.effectivenessArtifactMs) attributionComputeMs=\(timings.attributionComputeMs) attributionArtifactMs=\(timings.attributionArtifactMs) focusMapABMs=\(timings.focusMapABMs) maskABMs=\(timings.maskABMs)"
            )
        }

        bestValidation = nil
        setFlags { $0.validationRaster = false }

        var classification: ProductCameraFusionClassification
        var reason: String?
        if let qualityReport, qualityReport.diagnosticFailed || qualityReport.qualityClass == .fusionFailed {
            classification = .fusionFailed
            reason = qualityReport.diagnosticFailureReason ?? qualityReport.decisionReason
        } else if !current(), !qualityStageCompleted {
            classification = .fusionFailed
            reason = "cancelledDuringQuality"
        } else if let qualityReport {
            classification = qualityReport.qualityClass.fusionClassification
            reason = qualityReport.qualityClass == .fusionAccepted ? nil : qualityReport.decisionReason
            if qualityReport.qualityClass == .fusionAccepted, !validation.passed {
                classification = validation.reason == "noMeaningfulGain"
                    ? .fusionNoMeaningfulGain
                    : .fusionRejectedArtifacts
                reason = validation.reason
            }
        } else if !validation.artifactChecksPassed || !validation.sharpnessAnalysisAvailable {
            classification = .fusionRejectedArtifacts
            reason = validation.reason
        } else if validation.reason == "noMeaningfulGain" || !validation.passed {
            classification = validation.reason == "noMeaningfulGain" ? .fusionNoMeaningfulGain : .fusionRejectedArtifacts
            reason = validation.reason
        } else {
            classification = .fusionFailed
            reason = "qualityDiagnosticsFailed"
        }
        let candidateAccepted = classification == .fusionImproved
            && validation.passed
            && qualityReport?.qualityClass == .fusionAccepted
            && qualityReport?.diagnosticFailed != true

        let terminalTaken = state.withLock { $0.terminalGeneration == generation }
        if !current(), !qualityStageCompleted || terminalTaken {
            liveCanvas.releasePixels()
            ProductCameraFusionStore.deleteFused(sequenceID: sequenceID)
            return finish(
                classification: terminalTaken ? classification : .fusionFailed,
                reason: terminalTaken ? reason : "cancelledDuringQuality",
                candidateRendered: false,
                candidateAccepted: false,
                validation: validation,
                quality: qualityReport,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (liveCanvas.width, liveCanvas.height)
            )
        }

        hold(.encode)
        memory("encode")
        ProductCameraFoundationTelemetry.logFusion("CANDIDATE_ENCODE_BEGIN", "sequence=\(sequenceID.uuidString)")
        guard current() else {
            liveCanvas.releasePixels()
            ProductCameraFusionStore.deleteFused(sequenceID: sequenceID)
            ProductCameraFoundationTelemetry.logFusion(
                "CANDIDATE_ENCODE_END",
                "sequence=\(sequenceID.uuidString) outcome=cancellation"
            )
            return finish(
                classification: .fusionFailed,
                reason: "cancelledDuringEncode",
                candidateRendered: false,
                candidateAccepted: false,
                validation: validation,
                quality: qualityReport,
                transforms: transforms,
                sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
                fusedSize: (liveCanvas.width, liveCanvas.height)
            )
        }

        var encodedCandidate: Data?
        if testingFailEncode {
            encodedCandidate = nil
        } else if current() {
            encodedCandidate = ProductCameraFusionRenderer.encodeJPEG(from: liveCanvas)
            let hasEncodedBytes = encodedCandidate != nil
            setFlags { $0.encodedCandidateBytes = hasEncodedBytes }
        }
        ProductCameraFoundationTelemetry.logFusion(
            "CANDIDATE_ENCODE_END",
            "sequence=\(sequenceID.uuidString) outcome=\(encodedCandidate == nil ? (current() ? "failure" : "cancellation") : "success")"
        )
        liveCanvas.releasePixels()
        canvas = nil
        setFlags { $0.outputBuffer = false }

        let didEncode = encodedCandidate != nil
        ProductCameraFoundationTelemetry.logFusion("CANDIDATE_WRITE_BEGIN", "sequence=\(sequenceID.uuidString)")
        if let jpeg = encodedCandidate, current(), !testingFailWrite {
            if candidateAccepted {
                try? ProductCameraFusionStore.writeFused(sequenceID: sequenceID, data: jpeg)
            } else if classification == .fusionNoMeaningfulGain {
                try? ProductCameraFusionStore.writeNoGainCandidate(sequenceID: sequenceID, data: jpeg)
                ProductCameraFusionStore.deleteFused(sequenceID: sequenceID)
            } else {
                try? ProductCameraFusionStore.writeRejectedCandidate(sequenceID: sequenceID, data: jpeg)
                ProductCameraFusionStore.deleteFused(sequenceID: sequenceID)
            }
            let mapSize = ProductCameraFusionRenderer.workingSize(
                width: max(liveCanvas.width, 1),
                height: max(liveCanvas.height, 1),
                maxLongEdge: ProductCameraFusionPolicy.current.contactSheetMaxLongEdge
            )
            if let plane = ProductCameraFusionRenderer.planeMapImage(
                map: focusMap,
                width: mapSize.0,
                height: mapSize.1
            ), let png = ProductCameraFoundationImageIO.encodePNG(cgImage: plane) {
                try? ProductCameraFusionStore.writePlaneMap(sequenceID: sequenceID, data: png)
            }
            if let bestData = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: best.role) {
                try? ProductCameraFusionStore.writeBestSingle(sequenceID: sequenceID, data: bestData)
            }
            if let bestWorkingJPEG {
                try? ProductCameraFusionStore.writeBestWorking(sequenceID: sequenceID, data: bestWorkingJPEG)
            }
            if let rendererBaselineJPEG {
                try? ProductCameraFusionStore.writeRendererBaseline(sequenceID: sequenceID, data: rendererBaselineJPEG)
            }
            encodedCandidate = nil
            setFlags { $0.encodedCandidateBytes = false }
            setFlags { $0.contactSheet = true }
            writeContactSheetFromThumbnails(sequenceID: sequenceID, classification: classification)
            setFlags { $0.contactSheet = false }
            annotateQualityCropSources(
                quality: &qualityReport,
                classification: classification,
                workingWidth: liveCanvas.width,
                workingHeight: liveCanvas.height
            )
            writeQualityArtifacts(
                sequenceID: sequenceID,
                quality: qualityReport,
                mapPNG: qualityMapPNG,
                fusedWidth: liveCanvas.width,
                fusedHeight: liveCanvas.height
            )
            ProductCameraFoundationTelemetry.logFusion(
                "CANDIDATE_WRITE_END",
                "sequence=\(sequenceID.uuidString) outcome=success"
            )
        } else {
            encodedCandidate = nil
            setFlags { $0.encodedCandidateBytes = false }
            ProductCameraFusionStore.deleteFused(sequenceID: sequenceID)
            let writeOutcome = current() ? "failure" : "cancellation"
            ProductCameraFoundationTelemetry.logFusion(
                "CANDIDATE_WRITE_END",
                "sequence=\(sequenceID.uuidString) outcome=\(writeOutcome)"
            )
            if !didEncode || testingFailWrite {
                classification = .fusionFailed
                reason = testingFailWrite ? "writeFailed" : "encodeFailed"
            }
        }

        hold(.cleanup)
        memory("cleanup")
        let accepted = candidateAccepted && ProductCameraFusionStore.hasFusedJPEG(sequenceID)
        return finish(
            classification: accepted ? .fusionImproved : classification,
            reason: accepted ? nil : reason,
            candidateRendered: ProductCameraFusionStore.hasRejectedCandidateJPEG(sequenceID)
                || ProductCameraFusionStore.hasFusedJPEG(sequenceID)
                || ProductCameraFusionStore.hasNoGainCandidateJPEG(sequenceID),
            candidateAccepted: accepted,
            validation: validation,
            quality: qualityReport,
            transforms: transforms,
            sourceSize: (best.encodedPixelWidth, best.encodedPixelHeight),
            fusedSize: (fusedWidth, fusedHeight)
        )
    }

    private static func writeContactSheetFromThumbnails(
        sequenceID: UUID,
        classification: ProductCameraFusionClassification
    ) {
        let root = ProductCameraFusionStore.directoryURL(sequenceID: sequenceID)
        func thumb(at url: URL, captured: Bool = false) -> CGImage? {
            guard let data = try? Data(contentsOf: url) else { return nil }
            let maxEdge = ProductCameraFusionPolicy.current.contactSheetMaxLongEdge
            if url.pathExtension.lowercased() == "png",
               let image = ProductCameraFoundationImageIO.workingProxyCGImage(from: data, maxLongEdge: maxEdge) {
                return ProductCameraFusionCanonicalWorking.fromTopLeftImage(image)?.cgImage()
                    ?? ProductCameraFusionCanonicalWorking.materialize(image)?.cgImage()
            }
            let canonical = captured
                ? ProductCameraFusionCanonicalWorking.decode(from: data, maxLongEdge: maxEdge)
                : ProductCameraFusionCanonicalWorking.reopenEncoded(from: data, maxLongEdge: maxEdge)
            return canonical?.cgImage()
        }
        func thumb(_ name: String) -> CGImage? {
            thumb(at: root.appendingPathComponent(name))
        }
        let best = thumb(
            at: ProductCameraFusionStore.qualityDirectoryURL(sequenceID: sequenceID)
                .appendingPathComponent(ProductCameraFusionStore.bestWorkingFileName)
        )
            ?? thumb(at: root.appendingPathComponent(ProductCameraFusionStore.bestSingleFileName), captured: true)
            ?? {
                guard let data = ProductCameraAdaptiveBracketStore.encodedData(
                    sequenceID: sequenceID,
                    role: .baseline
                ),
                      let canonical = ProductCameraFusionCanonicalWorking.decode(
                        from: data,
                        maxLongEdge: ProductCameraFusionPolicy.current.contactSheetMaxLongEdge
                      )
                else { return nil }
                return canonical.cgImage()
            }()
        let candidateName: String = {
            switch classification {
            case .fusionImproved: return ProductCameraFusionStore.fusedFileName
            case .fusionNoMeaningfulGain: return ProductCameraFusionStore.noGainFileName
            default: return ProductCameraFusionStore.rejectedFileName
            }
        }()
        let candidate = thumb(candidateName)
        let plane = thumb(ProductCameraFusionStore.planeMapFileName)
        guard let best, let sheet = ProductCameraFusionRenderer.contactSheet(
            bestSingle: best,
            candidate: candidate,
            planeMap: plane
        ), let jpeg = ProductCameraFoundationImageIO.encodeJPEG(cgImage: sheet) else { return }
        try? ProductCameraFusionStore.writeContactSheet(sequenceID: sequenceID, data: jpeg)
    }

    private static func writeQualityArtifacts(
        sequenceID: UUID,
        quality: ProductCameraFusionQualityReport?,
        mapPNG: Data?,
        fusedWidth: Int,
        fusedHeight: Int
    ) {
        guard let quality, !quality.diagnosticFailed else { return }
        if let mapPNG {
            try? ProductCameraFusionStore.writeQualityMap(sequenceID: sequenceID, data: mapPNG)
        }
        guard !quality.crops.isEmpty else { return }
        let root = ProductCameraFusionStore.directoryURL(sequenceID: sequenceID)
        let maxEdge = max(fusedWidth, fusedHeight, 1)
        func writeCrops(from url: URL, side: String) {
            autoreleasepool {
                guard let data = try? Data(contentsOf: url),
                      let canonical = ProductCameraFusionCanonicalWorking.reopenEncoded(
                        from: data,
                        maxLongEdge: maxEdge
                      )
                else { return }
                ProductCameraFoundationTelemetry.logFusion(
                    "QUALITY_CROP_SOURCE",
                    "sequence=\(sequenceID.uuidString) side=\(side) pixels=\(canonical.width)x\(canonical.height) orientation=\(ProductCameraFoundationImageIO.jpegOrientation(from: data)?.rawValue ?? 1) space=\(ProductCameraFusionWorkingSpace.name) hash=\(canonical.pixelHash)"
                )
                for crop in quality.crops {
                    let rect = CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
                    guard let jpeg = ProductCameraFusionQualityEvaluator.cropJPEG(
                        pixels: canonical.pixels,
                        width: canonical.width,
                        height: canonical.height,
                        bytesPerRow: canonical.bytesPerRow,
                        rect: rect
                    ) else {
                        continue
                    }
                    try? ProductCameraFusionStore.writeQualityCrop(
                        sequenceID: sequenceID,
                        index: crop.index,
                        side: side,
                        data: jpeg
                    )
                }
            }
        }
        writeCrops(
            from: ProductCameraFusionStore.qualityDirectoryURL(sequenceID: sequenceID)
                .appendingPathComponent(ProductCameraFusionStore.bestWorkingFileName),
            side: "best"
        )
        if FileManager.default.fileExists(
            atPath: root.appendingPathComponent(ProductCameraFusionStore.fusedFileName).path
        ) {
            writeCrops(from: root.appendingPathComponent(ProductCameraFusionStore.fusedFileName), side: "fused")
        } else if FileManager.default.fileExists(
            atPath: root.appendingPathComponent(ProductCameraFusionStore.noGainFileName).path
        ) {
            writeCrops(from: root.appendingPathComponent(ProductCameraFusionStore.noGainFileName), side: "fused")
        } else {
            writeCrops(from: root.appendingPathComponent(ProductCameraFusionStore.rejectedFileName), side: "fused")
        }
    }

    private static func annotateQualityCropSources(
        quality: inout ProductCameraFusionQualityReport?,
        classification: ProductCameraFusionClassification,
        workingWidth: Int,
        workingHeight: Int
    ) {
        guard var report = quality else { return }
        let fusedName: String
        switch classification {
        case .fusionImproved: fusedName = ProductCameraFusionStore.fusedFileName
        case .fusionNoMeaningfulGain: fusedName = ProductCameraFusionStore.noGainFileName
        default: fusedName = ProductCameraFusionStore.rejectedFileName
        }
        let bestSource = ProductCameraFusionStore.zipPrefix(
            path: "\(ProductCameraFusionStore.qualityFolderName)/\(ProductCameraFusionStore.bestWorkingFileName)"
        )
        let fusedSource = ProductCameraFusionStore.zipPrefix(path: fusedName)
        report.crops = report.crops.map { crop in
            var updated = crop
            updated.space = ProductCameraFusionWorkingSpace.name
            updated.workingWidth = workingWidth
            updated.workingHeight = workingHeight
            updated.bestSource = bestSource
            updated.fusedSource = fusedSource
            updated.bestSourceWidth = workingWidth
            updated.bestSourceHeight = workingHeight
            updated.fusedSourceWidth = workingWidth
            updated.fusedSourceHeight = workingHeight
            updated.bestOrientationNormalization = "bakedCanonicalUp"
            updated.fusedOrientationNormalization = "bakedCanonicalUp"
            updated.transform = "proxyToWorkingUniformScale"
            return updated
        }
        quality = report
    }

    private static func scheduleDrainLog(sequenceID: UUID) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
            ProductCameraFoundationTelemetry.logFusionMemory(
                "drain",
                "sequence=\(sequenceID.uuidString)"
            )
        }
    }

    private static func scheduleDelayedMemory(sequenceID: UUID) {
        let flags = bufferFlags()
        func sample(_ label: String) {
            ProductCameraFoundationTelemetry.logFusionMemory(
                label,
                "sequence=\(sequenceID.uuidString) outputBuffer=\(flags.outputBuffer) sourceRaster=\(flags.sourceRaster) validationRaster=\(flags.validationRaster) subjectMaskProxy=\(flags.subjectMaskProxy) subjectMaskRaster=\(flags.subjectMaskRaster) contactSheet=\(flags.contactSheet) encodedCandidateBytes=\(flags.encodedCandidateBytes)"
            )
        }
        sample("terminal")
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1) {
            sample("terminal+1s")
        }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 3) {
            sample("terminal+3s")
        }
        scheduleDrainLog(sequenceID: sequenceID)
    }

    private static func claimTerminal(generation: UInt64) -> Bool {
        state.withLock { box in
            if box.terminalGeneration == generation { return false }
            if generation != box.generation && generation != box.armedGeneration { return false }
            box.terminalGeneration = generation
            if box.armedGeneration == generation {
                box.armedSequenceID = nil
            }
            return true
        }
    }

    static func completeTimeoutIfNeeded(sequenceID: UUID, reason: String) {
        let generation = state.withLock { box -> UInt64? in
            guard box.armedSequenceID == sequenceID else { return nil }
            return box.armedGeneration
        }
        guard let generation else { return }
        finishTimeout(sequenceID: sequenceID, generation: generation, reason: reason)
    }

    private static func markSubjectMaskABIncompleteIfNeeded() {
        state.withLock { box in
            box.diagnosticsIncomplete = true
            guard var report = box.subjectMaskAB else { return }
            let finished = ProductCameraFusionSubjectMaskAB.b1QualityCompleted(report)
                || !ProductCameraFusionSubjectMaskAB.needsB1Render(report)
            if !finished {
                report.incomplete = true
                report.verdict = .adaptiveMaskInconclusive
                box.subjectMaskAB = report
            }
        }
    }

    private static func runSubjectMaskABExperiment(
        sequenceID: UUID,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        controlMap: ProductCameraFocusMap,
        planeScores: [[Double]],
        tapPoint: CGPoint?,
        policy: ProductCameraFusionPolicy,
        bestWorkingJPEG: Data?,
        bestValidation: CGImage?,
        controlCanvas: ProductCameraFusionRenderer.Canvas?,
        shouldContinue: () -> Bool
    ) -> ProductCameraFusionSubjectMaskABReport {
        let started = ProcessInfo.processInfo.systemUptime
        let beginMB = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        var peakMB = beginMB
        func memory() {
            peakMB = max(peakMB, ProductCameraFoundationTelemetry.observedResidentMegabytes())
        }
        let computed = ProductCameraFusionSubjectMaskAB.compute(
            frames: frames,
            controlMap: controlMap,
            planeScores: planeScores,
            tapPoint: tapPoint,
            policy: policy,
            shouldContinue: shouldContinue
        )
        var report = computed.report
        var experimentalRenderMs = 0
        var qualityMs = 0
        var artifactMs = 0
        var cancelled = report.cancelled || !shouldContinue()
        let experimentalHasContribution = ProductCameraFusionSubjectMaskAB.complementContributes(
            computed.experimentalMap
        )

        if !cancelled, experimentalHasContribution {
            let renderStarted = ProcessInfo.processInfo.systemUptime
            autoreleasepool {
                guard shouldContinue(), let jpeg = bestWorkingJPEG else { return }
                let canonicalBest: CanonicalFusionWorkingImage?
                if controlCanvas != nil {
                    canonicalBest = ProductCameraFusionCanonicalWorking.reopenEncoded(
                        from: jpeg,
                        maxLongEdge: policy.workingMaxLongEdge
                    )
                } else {
                    canonicalBest = ProductCameraFusionCanonicalWorking.decode(
                        from: jpeg,
                        maxLongEdge: policy.workingMaxLongEdge
                    )
                }
                guard let canonicalBest else { return }
                memory()
                let built = ProductCameraFusionRenderer.makeCanvas(from: canonicalBest)
                for (index, frame) in frames.enumerated() where index > 0 {
                    guard shouldContinue() else {
                        cancelled = true
                        built.releasePixels()
                        return
                    }
                    guard ProductCameraFocusMapBuilder.hasContribution(
                        plane: index,
                        map: computed.experimentalMap
                    ) else { continue }
                    guard let data = ProductCameraAdaptiveBracketStore.encodedData(
                        sequenceID: sequenceID,
                        role: frame.role
                    ),
                          let plane = ProductCameraFusionCanonicalWorking.decode(
                            from: data,
                            maxLongEdge: policy.workingMaxLongEdge
                          ),
                          var transform = transforms[frame.captureID]
                    else { continue }
                    transform.resolveWorking(width: built.width, height: built.height)
                    memory()
                    _ = ProductCameraFusionRenderer.blendPlane(
                        canvas: built,
                        source: plane,
                        planeIndex: index,
                        transform: transform,
                        map: computed.experimentalMap,
                        shouldContinue: shouldContinue
                    )
                }
                let fusedProxy = ProductCameraFusionRenderer.validationProxy(
                    from: built,
                    maxLongEdge: policy.validationProxyMaxLongEdge,
                    shouldContinue: shouldContinue
                )
                let bestForQuality = bestValidation ?? bestWorkingJPEG.flatMap {
                    ProductCameraFoundationImageIO.workingProxyCGImage(
                        from: $0,
                        maxLongEdge: policy.validationProxyMaxLongEdge
                    )
                }
                if shouldContinue(), let fusedProxy, let bestForQuality {
                    let qualityStarted = ProcessInfo.processInfo.systemUptime
                    var originalMap = computed.experimentalMap
                    originalMap.productMask = controlMap.productMask
                    originalMap.subjectBinary = controlMap.subjectBinary
                    originalMap.subjectAlpha = controlMap.subjectAlpha
                    originalMap.subjectWidth = controlMap.subjectWidth
                    originalMap.subjectHeight = controlMap.subjectHeight
                    originalMap.subjectCoveragePercent = controlMap.subjectCoveragePercent
                    let originalEval = ProductCameraFusionQualityEvaluator.evaluate(
                        fused: fusedProxy,
                        bestSingle: bestForQuality,
                        map: originalMap,
                        transforms: transforms,
                        frames: frames,
                        bestSingleCaptureID: frames.first?.captureID,
                        validation: nil,
                        policy: policy,
                        workingWidth: built.width,
                        workingHeight: built.height,
                        shouldContinue: shouldContinue
                    )
                    let expandedEval = ProductCameraFusionQualityEvaluator.evaluate(
                        fused: fusedProxy,
                        bestSingle: bestForQuality,
                        map: computed.experimentalMap,
                        transforms: transforms,
                        frames: frames,
                        bestSingleCaptureID: frames.first?.captureID,
                        validation: nil,
                        policy: policy,
                        workingWidth: built.width,
                        workingHeight: built.height,
                        shouldContinue: shouldContinue
                    )
                    report.originalMaskQuality = ProductCameraFusionSubjectMaskAB.qualityView(
                        from: originalEval.report
                    )
                    report.expandedMaskQuality = ProductCameraFusionSubjectMaskAB.qualityView(
                        from: expandedEval.report
                    )
                    report.addedRegionQuality = ProductCameraFusionSubjectMaskAB.addedRegionQuality(
                        fused: fusedProxy,
                        best: bestForQuality,
                        addedCells: computed.addedConnected,
                        controlMask: controlMap.productMask,
                        grid: controlMap.grid,
                        policy: policy
                    )
                    qualityMs = max(
                        0,
                        Int(((ProcessInfo.processInfo.systemUptime - qualityStarted) * 1000).rounded())
                    )
                }
                let artifactStarted = ProcessInfo.processInfo.systemUptime
                let wrote = ProductCameraFusionSubjectMaskAB.writeArtifacts(
                    sequenceID: sequenceID,
                    control: controlMap,
                    experimental: computed.experimentalMap,
                    addedCells: computed.addedConnected,
                    cells: computed.cells,
                    bestPixels: canonicalBest.pixels,
                    controlPixels: controlCanvas?.pixels,
                    experimentalPixels: built.pixels,
                    sourcePlanePixels: built.pixels,
                    width: built.width,
                    height: built.height,
                    bytesPerRow: built.bytesPerRow
                )
                artifactMs = max(
                    0,
                    Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded())
                )
                _ = wrote
                built.releasePixels()
                memory()
            }
            experimentalRenderMs = max(
                0,
                Int(((ProcessInfo.processInfo.systemUptime - renderStarted) * 1000).rounded())
            )
        } else if !cancelled {
            let artifactStarted = ProcessInfo.processInfo.systemUptime
            _ = ProductCameraFusionSubjectMaskAB.writeArtifacts(
                sequenceID: sequenceID,
                control: controlMap,
                experimental: computed.experimentalMap,
                addedCells: computed.addedConnected,
                cells: computed.cells,
                bestPixels: nil,
                controlPixels: nil,
                experimentalPixels: nil,
                sourcePlanePixels: nil,
                width: 0,
                height: 0,
                bytesPerRow: 0
            )
            artifactMs = max(
                0,
                Int(((ProcessInfo.processInfo.systemUptime - artifactStarted) * 1000).rounded())
            )
        }

        if !shouldContinue() { cancelled = true }
        report.cancelled = cancelled
        report.incomplete = cancelled || state.withLock { $0.diagnosticsIncomplete }
        report.resultOfRecordUnchanged = true
        report.timings.experimentalRenderMs = experimentalRenderMs
        report.timings.qualityMs = qualityMs
        report.timings.artifactMs = artifactMs
        report.timings.totalMs = max(
            0,
            Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded())
        )
        let afterMB = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        peakMB = max(peakMB, afterMB)
        report.memory = ProductCameraFusionSubjectMaskABMemory(
            beginResidentMB: beginMB,
            peakResidentMB: peakMB,
            afterResidentMB: afterMB
        )
        report.verdict = ProductCameraFusionSubjectMaskAB.verdict(
            report: report,
            original: report.originalMaskQuality,
            expanded: report.expandedMaskQuality,
            added: report.addedRegionQuality,
            experimentalHasContribution: experimentalHasContribution
        )
        ProductCameraFoundationTelemetry.logFusion(
            "SUBJECT_MASK_AB_END",
            "sequence=\(sequenceID.uuidString) verdict=\(report.verdict.rawValue) added=\(report.addedCellCount) fartherRecovered=\(report.fartherRecovered) cancelled=\(report.cancelled) incomplete=\(report.incomplete) resultUnchanged=\(report.resultOfRecordUnchanged) totalMs=\(report.timings.totalMs)"
        )
        return report
    }

    private static func runFocusMapABExperiment(
        sequenceID: UUID,
        frames: [ProductCameraBracketFrameRecord],
        transforms: [UUID: ProductCameraFusionTransform],
        controlMap: ProductCameraFocusMap,
        registeredMap: ProductCameraFocusMap,
        controlScores: [[Double]],
        registeredScores: [[Double]],
        registeredCoverage: [[Double]],
        policy: ProductCameraFusionPolicy,
        bestWorkingJPEG: Data?,
        bestValidation: CGImage?,
        controlCanvas: ProductCameraFusionRenderer.Canvas?,
        controlQuality: ProductCameraFusionQualityReport?,
        controlRenderMs: Int,
        controlMapMs: Int,
        registeredMapMs: Int,
        controlQualityMs: Int,
        registeredMapCancelled: Bool,
        shouldContinue: () -> Bool
    ) -> ProductCameraFusionFocusMapABReport {
        let started = ProcessInfo.processInfo.systemUptime
        let beginMB = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        var peakMB = beginMB
        func memory() {
            peakMB = max(peakMB, ProductCameraFoundationTelemetry.observedResidentMegabytes())
        }
        ProductCameraFoundationTelemetry.logFusion(
            "FOCUS_MAP_AB_EVAL_BEGIN",
            "sequence=\(sequenceID.uuidString)"
        )
        var registeredQuality: ProductCameraFusionQualityReport?
        var registeredRenderMs = 0
        var registeredQualityMs = 0
        var controlJPEG: Data?
        var registeredJPEG: Data?
        var cancelled = registeredMapCancelled || !shouldContinue()

        if let controlCanvas {
            controlJPEG = ProductCameraFusionRenderer.encodeJPEG(from: controlCanvas, quality: 0.90)
        } else if let bestWorkingJPEG {
            controlJPEG = bestWorkingJPEG
        }

        if !cancelled,
           ProductCameraFocusMapBuilder.hasContribution(plane: 1, map: registeredMap)
            || (2..<frames.count).contains(where: {
                ProductCameraFocusMapBuilder.hasContribution(plane: $0, map: registeredMap)
            })
        {
            let renderStarted = ProcessInfo.processInfo.systemUptime
            autoreleasepool {
                guard shouldContinue(), let jpeg = bestWorkingJPEG else { return }
                let canonicalBest: CanonicalFusionWorkingImage?
                if controlCanvas != nil {
                    canonicalBest = ProductCameraFusionCanonicalWorking.reopenEncoded(
                        from: jpeg,
                        maxLongEdge: policy.workingMaxLongEdge
                    )
                } else {
                    canonicalBest = ProductCameraFusionCanonicalWorking.decode(
                        from: jpeg,
                        maxLongEdge: policy.workingMaxLongEdge
                    )
                }
                guard let canonicalBest else { return }
                memory()
                let built = ProductCameraFusionRenderer.makeCanvas(from: canonicalBest)
                for (index, frame) in frames.enumerated() where index > 0 {
                    guard shouldContinue() else {
                        cancelled = true
                        built.releasePixels()
                        return
                    }
                    guard ProductCameraFocusMapBuilder.hasContribution(plane: index, map: registeredMap) else {
                        continue
                    }
                    guard let data = ProductCameraAdaptiveBracketStore.encodedData(
                        sequenceID: sequenceID,
                        role: frame.role
                    ),
                          let plane = ProductCameraFusionCanonicalWorking.decode(
                            from: data,
                            maxLongEdge: policy.workingMaxLongEdge
                          ),
                          var transform = transforms[frame.captureID]
                    else { continue }
                    transform.resolveWorking(width: built.width, height: built.height)
                    memory()
                    _ = ProductCameraFusionRenderer.blendPlane(
                        canvas: built,
                        source: plane,
                        planeIndex: index,
                        transform: transform,
                        map: registeredMap,
                        shouldContinue: shouldContinue
                    )
                }
                registeredJPEG = ProductCameraFusionRenderer.encodeJPEG(from: built, quality: 0.90)
                let fusedProxy = ProductCameraFusionRenderer.validationProxy(
                    from: built,
                    maxLongEdge: policy.validationProxyMaxLongEdge,
                    shouldContinue: shouldContinue
                )
                let bestForQuality = bestValidation ?? bestWorkingJPEG.flatMap {
                    ProductCameraFoundationImageIO.workingProxyCGImage(
                        from: $0,
                        maxLongEdge: policy.validationProxyMaxLongEdge
                    )
                }
                if shouldContinue(), let fusedProxy, let bestForQuality {
                    let qualityStarted = ProcessInfo.processInfo.systemUptime
                    let evaluation = ProductCameraFusionQualityEvaluator.evaluate(
                        fused: fusedProxy,
                        bestSingle: bestForQuality,
                        map: registeredMap,
                        transforms: transforms,
                        frames: frames,
                        bestSingleCaptureID: frames.first?.captureID,
                        validation: nil,
                        policy: policy,
                        workingWidth: built.width,
                        workingHeight: built.height,
                        shouldContinue: shouldContinue
                    )
                    registeredQuality = evaluation.report
                    registeredQualityMs = max(
                        0,
                        Int(((ProcessInfo.processInfo.systemUptime - qualityStarted) * 1000).rounded())
                    )
                }
                if let controlCanvas {
                    ProductCameraFusionRegisteredFocusMap.writeDifferingRegionCrops(
                        sequenceID: sequenceID,
                        control: controlMap,
                        registered: registeredMap,
                        bestPixels: canonicalBest.pixels,
                        controlPixels: controlCanvas.pixels,
                        registeredPixels: built.pixels,
                        width: built.width,
                        height: built.height,
                        bytesPerRow: built.bytesPerRow
                    )
                }
                built.releasePixels()
                memory()
            }
            registeredRenderMs = max(
                0,
                Int(((ProcessInfo.processInfo.systemUptime - renderStarted) * 1000).rounded())
            )
        }

        if !shouldContinue() { cancelled = true }
        ProductCameraFusionRegisteredFocusMap.writeArtifacts(
            sequenceID: sequenceID,
            control: controlMap,
            registered: registeredMap,
            controlScores: controlScores,
            registeredScores: registeredScores,
            controlJPEG: controlJPEG,
            registeredJPEG: registeredJPEG
        )
        let afterMB = ProductCameraFoundationTelemetry.observedResidentMegabytes()
        peakMB = max(peakMB, afterMB)
        let totalMs = max(0, Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded()))
        let report = ProductCameraFusionRegisteredFocusMap.compare(
            control: controlMap,
            registered: registeredMap,
            controlScores: controlScores,
            registeredScores: registeredScores,
            registeredCoverage: registeredCoverage,
            frames: frames,
            policy: policy,
            controlQuality: controlQuality,
            registeredQuality: registeredQuality,
            timings: ProductCameraFusionFocusMapABTimings(
                controlMapMs: controlMapMs,
                registeredMapMs: registeredMapMs,
                controlRenderMs: controlRenderMs,
                registeredRenderMs: registeredRenderMs,
                controlQualityMs: controlQualityMs,
                registeredQualityMs: registeredQualityMs,
                totalMs: totalMs
            ),
            memory: ProductCameraFusionFocusMapABMemory(
                beginResidentMB: beginMB,
                peakResidentMB: peakMB,
                afterResidentMB: afterMB
            ),
            cancelled: cancelled
        )
        ProductCameraFoundationTelemetry.logFusion(
            "FOCUS_MAP_AB_END",
            "sequence=\(sequenceID.uuidString) verdict=\(report.verdict.rawValue) fartherRecovered=\(report.fartherPlaneRecovered) improved=\(report.registeredScoringMateriallyImprovedQuality) cancelled=\(report.cancelled) resultUnchanged=\(report.resultOfRecordUnchanged) totalMs=\(totalMs)"
        )
        return report
    }

    private static func startWatchdogs(
        sequenceID: UUID,
        generation: UInt64,
        policy: ProductCameraFusionTimeoutPolicy
    ) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + policy.overallSeconds) {
            let stillCore = state.withLock { box -> String? in
                guard box.coreWatchdogArmed,
                      box.armedGeneration == generation,
                      box.armedSequenceID == sequenceID,
                      !box.qualityCompleted
                else { return nil }
                return box.stage.rawValue
            }
            guard stillCore != nil else { return }
            finishTimeout(sequenceID: sequenceID, generation: generation, reason: "overallTimeout")
        }
    }

    private static func startValidationWatchdog(sequenceID: UUID, generation: UInt64, seconds: TimeInterval) {
        state.withLock { $0.validationWatchdogArmed = true }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            let stillValidating = state.withLock { box in
                box.validationWatchdogArmed
                    && !box.qualityCompleted
                    && box.generation == generation
                    && box.activeSequenceID == sequenceID
                    && (box.stage == .validate || box.stage == .quality)
            }
            guard stillValidating else { return }
            finishTimeout(sequenceID: sequenceID, generation: generation, reason: "validationTimeout")
        }
    }

    private static func startDiagnosticsWatchdog(
        sequenceID: UUID,
        generation: UInt64,
        seconds: TimeInterval
    ) {
        state.withLock { $0.diagnosticsWatchdogArmed = true }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + seconds) {
            cancelDiagnosticsIfNeeded(
                sequenceID: sequenceID,
                generation: generation,
                reason: "diagnosticsTimeout"
            )
        }
    }

    static func completeDiagnosticsTimeoutIfNeeded(sequenceID: UUID) {
        let generation = state.withLock { box -> UInt64? in
            guard box.diagnosticsWatchdogArmed, box.activeSequenceID == sequenceID || box.armedSequenceID == sequenceID else {
                return nil
            }
            return box.generation
        }
        guard let generation else { return }
        cancelDiagnosticsIfNeeded(
            sequenceID: sequenceID,
            generation: generation,
            reason: "diagnosticsTimeout"
        )
    }

    private static func cancelDiagnosticsIfNeeded(
        sequenceID: UUID,
        generation: UInt64,
        reason: String
    ) {
        let fired = state.withLock { box -> String? in
            guard box.diagnosticsWatchdogArmed,
                  box.generation == generation
            else { return nil }
            box.diagnosticsWatchdogArmed = false
            box.diagnosticsIncomplete = true
            box.diagnosticsTimeoutReason = reason
            box.timeoutStageOverride = box.stage.rawValue
            return box.stage.rawValue
        }
        guard let activeStage = fired else { return }
        testingLastDiagnosticsTimeoutReason = reason
        ProductCameraFoundationTelemetry.logFusion(
            "FUSION_WATCHDOG_FIRE",
            "activeStage=\(activeStage) reason=\(reason) generation=\(generation) sequence=\(sequenceID.uuidString)"
        )
    }

    private static func finishTimeout(sequenceID: UUID, generation: UInt64, reason: String) {
        let allowCoreTimeout = state.withLock { box -> (allowed: Bool, stage: String, ignored: String?) in
            if box.qualityCompleted || !box.coreWatchdogArmed {
                return (false, box.stage.rawValue, "ignoredCoreTimeoutAfterQuality")
            }
            return (true, box.stage.rawValue, nil)
        }
        if let ignored = allowCoreTimeout.ignored {
            if ignored == "overallTimeout" {
                testingLastDiagnosticsTimeoutReason = "overallTimeout"
            }
            ProductCameraFoundationTelemetry.logFusion(
                "FUSION_WATCHDOG_FIRE",
                "activeStage=\(allowCoreTimeout.stage) reason=\(ignored) generation=\(generation)"
            )
        }
        guard allowCoreTimeout.allowed else { return }
        ProductCameraFoundationTelemetry.logFusion(
            "FUSION_WATCHDOG_FIRE",
            "activeStage=\(allowCoreTimeout.stage) reason=\(reason) generation=\(generation)"
        )
        guard claimTerminal(generation: generation) else { return }
        testingTerminalCount += 1
        testingLastTerminalReason = reason
        let snapshot = state.withLock { box -> JobState in
            let captured = box
            box.cancelReason = reason
            box.finalizingFallbackPackage = true
            if box.activeSequenceID == sequenceID {
                box.activeSequenceID = nil
            }
            box.stage = .watchdog
            return captured
        }
        defer {
            state.withLock { $0.finalizingFallbackPackage = false }
        }
        let totalMs = elapsedMs(from: snapshot.beganAt)
        testingLastTotalMs = totalMs
        let folderExists = FileManager.default.fileExists(
            atPath: ProductCameraAdaptiveBracketStore.sequenceURL(sequenceID).path
        )
        let packageReady: Bool
        if folderExists {
            let lineage = resolveBestSingleLineage(
                sequenceID: sequenceID,
                captureID: snapshot.bestSingleCaptureID,
                role: snapshot.bestSingleRole
            )
            var transforms = snapshot.transforms
            if transforms.isEmpty, let id = lineage.captureID {
                let width = max(snapshot.sourceWidth, 1)
                let height = max(snapshot.sourceHeight, 1)
                transforms[id] = .identity(
                    proxyWidth: width,
                    proxyHeight: height,
                    workingWidth: snapshot.sourceWidth,
                    workingHeight: snapshot.sourceHeight
                )
            }
            let document = ProductCameraFusionAnalysisDocument(
                schemaVersion: ProductCameraFusionAnalysisDocument.currentSchemaVersion,
                policyVersion: snapshot.policy.version,
                sequenceID: sequenceID,
                classification: .fusionFailed,
                fallbackReason: reason,
                bestSingleCaptureID: lineage.captureID,
                eligibleCaptureIDs: snapshot.eligibleCaptureIDs,
                rejected: snapshot.rejected,
                transforms: transforms,
                policy: snapshot.policy,
                sourcePixelWidth: snapshot.sourceWidth,
                sourcePixelHeight: snapshot.sourceHeight,
                fusedPixelWidth: snapshot.fusedWidth,
                fusedPixelHeight: snapshot.fusedHeight,
                bestSingleProductSharpness: nil,
                fusedProductSharpness: nil,
                measuredImprovement: nil,
                sharpnessRatio: nil,
                sharpnessChangePercent: nil,
                validation: nil,
                candidateRendered: snapshot.candidateRendered,
                candidateAccepted: false,
                artifactChecksPassed: false,
                sharpnessAnalysisAvailable: false,
                fallbackIsResultOfRecord: true,
                memory: ProductCameraFusionMemorySnapshot(
                    beginResidentMB: 0,
                    peakResidentMB: ProductCameraFoundationTelemetry.observedResidentMegabytes(),
                    endingResidentMB: ProductCameraFoundationTelemetry.observedResidentMegabytes()
                ),
                durations: ProductCameraFusionDurations(
                    registrationMs: snapshot.registrationMs,
                    mappingMs: snapshot.mappingMs,
                    renderingMs: snapshot.renderingMs,
                    validationMs: snapshot.validationMs,
                    qualityMs: snapshot.qualityMs,
                    totalMs: totalMs
                ),
                subjectMaskSource: snapshot.subjectMaskSource,
                subjectMaskReliable: snapshot.subjectMaskReliable,
                subjectMaskReason: snapshot.subjectMaskReason,
                subjectCoveragePercent: snapshot.subjectCoveragePercent,
                timeoutStage: snapshot.stage.rawValue,
                validationCompleted: snapshot.validationCompleted,
                terminalExactOnce: true,
                resultOfRecord: "bestSingle",
                canonicalGeometry: snapshot.canonicalGeometry,
                effectiveness: snapshot.effectiveness,
                focusMapAB: snapshot.focusMapAB,
                adaptiveFusionAttribution: snapshot.adaptiveFusionAttribution,
                subjectMaskAB: snapshot.subjectMaskAB,
                sharpnessLossAnalysis: snapshot.sharpnessLoss,
                diagnosticsIncomplete: snapshot.diagnosticsIncomplete ? true : nil,
                diagnosticsTimeoutReason: snapshot.diagnosticsTimeoutReason,
                stageTimings: snapshot.stageTimings
            )
            packageReady = finalizeFallbackPackage(
                document: document,
                bestSingleRole: lineage.role
            )
        } else {
            packageReady = false
        }
        let finalizedReady = packageReady
        state.withLock { box in
            box.packageReady = finalizedReady
            box.packageFailed = !finalizedReady
        }
        testingLastPackageReady = packageReady
        ProductCameraFoundationTelemetry.logFusion(
            "BEST_SINGLE_FALLBACK",
            "reason=\(reason) sequence=\(sequenceID.uuidString)"
        )
        ProductCameraFoundationTelemetry.logFusion(
            "SUBJECT_MASK_RELEASED",
            "proxy=false raster=false"
        )
        _ = release(generation: generation, sequenceID: sequenceID)
        ProductCameraFoundationTelemetry.logFusion(
            "FUSION_END",
            "sequence=\(sequenceID.uuidString) class=\(ProductCameraFusionClassification.fusionFailed.rawValue) fused=false totalMs=\(totalMs)"
        )
        scheduleDelayedMemory(sequenceID: sequenceID)
    }

    private static func elapsedMs(from beganAt: TimeInterval) -> Int {
        guard beganAt > 0 else { return 0 }
        return max(0, Int(((ProcessInfo.processInfo.systemUptime - beganAt) * 1000).rounded()))
    }

    private static func resolveBestSingleLineage(
        sequenceID: UUID,
        captureID: UUID?,
        role: ProductCameraBracketRole?
    ) -> (captureID: UUID?, role: ProductCameraBracketRole?) {
        if let role, ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: role) != nil {
            return (captureID, role)
        }
        if let document = ProductCameraAdaptiveBracketStore.loadAnalysis(sequenceID: sequenceID) {
            if let id = captureID ?? document.bestSingleCaptureID,
               let frame = document.frames.first(where: { $0.captureID == id }) {
                return (frame.captureID, frame.role)
            }
            if let baseline = document.frames.first(where: { $0.role == .baseline }) {
                return (baseline.captureID, .baseline)
            }
            if let first = document.frames.first {
                return (first.captureID, first.role)
            }
        }
        let fallbackRoles: [ProductCameraBracketRole] = [
            .baseline,
            .nearerFocusPlane,
            .fartherFocusPlane,
            .optionalNearerFocusPlane,
            .optionalFartherFocusPlane
        ]
        if let role = fallbackRoles.first(where: {
            ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: $0) != nil
        }) {
            return (captureID, role)
        }
        return (captureID, role)
    }

    @discardableResult
    private static func finalizeFallbackPackage(
        document: ProductCameraFusionAnalysisDocument,
        bestSingleRole: ProductCameraBracketRole?
    ) -> Bool {
        let sequenceID = document.sequenceID
        let reason = document.fallbackReason ?? document.classification.rawValue
        ProductCameraFoundationTelemetry.logFusion(
            "FALLBACK_PACKAGE_BEGIN",
            "sequence=\(sequenceID.uuidString) reason=\(reason)"
        )
        if testingFailFallbackPackage {
            ProductCameraFoundationTelemetry.logFusion(
                "FALLBACK_PACKAGE_END",
                "sequence=\(sequenceID.uuidString) outcome=failure required=3 found=0 reason=testingFailFallbackPackage"
            )
            return false
        }

        var document = document
        let lineage = resolveBestSingleLineage(
            sequenceID: sequenceID,
            captureID: document.bestSingleCaptureID,
            role: bestSingleRole
        )
        document.bestSingleCaptureID = lineage.captureID ?? document.bestSingleCaptureID
        if document.transforms.isEmpty, let id = document.bestSingleCaptureID {
            let width = max(document.sourcePixelWidth, 1)
            let height = max(document.sourcePixelHeight, 1)
            document.transforms[id] = .identity(
                proxyWidth: width,
                proxyHeight: height,
                workingWidth: document.sourcePixelWidth,
                workingHeight: document.sourcePixelHeight
            )
        }

        var wroteBest = ProductCameraFusionStore.hasBestSingleJPEG(sequenceID)
        if !wroteBest, let role = lineage.role,
           let data = ProductCameraAdaptiveBracketStore.encodedData(sequenceID: sequenceID, role: role),
           !data.isEmpty {
            do {
                try ProductCameraFusionStore.writeBestSingle(sequenceID: sequenceID, data: data)
                wroteBest = true
            } catch {
                wroteBest = false
            }
        }
        if wroteBest {
            ProductCameraFoundationTelemetry.logFusion(
                "FALLBACK_ARTIFACT_WRITTEN",
                "name=\(ProductCameraFusionStore.bestSingleFileName)"
            )
        }

        var wroteAlignment = false
        do {
            try ProductCameraFusionStore.writeAlignment(sequenceID: sequenceID, transforms: document.transforms)
            wroteAlignment = true
            ProductCameraFoundationTelemetry.logFusion(
                "FALLBACK_ARTIFACT_WRITTEN",
                "name=\(ProductCameraFusionStore.alignmentFileName)"
            )
        } catch {
            wroteAlignment = false
        }

        var wroteAnalysis = false
        if wroteBest, wroteAlignment {
            do {
                try ProductCameraFusionStore.writeAnalysis(document)
                wroteAnalysis = true
                ProductCameraFoundationTelemetry.logFusion(
                    "FALLBACK_ARTIFACT_WRITTEN",
                    "name=\(ProductCameraFusionStore.analysisFileName)"
                )
            } catch {
                wroteAnalysis = false
            }
        }

        let counts = ProductCameraFusionStore.requiredFallbackFileCount(sequenceID: sequenceID)
        let success = wroteBest && wroteAlignment && wroteAnalysis && ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: sequenceID)
        ProductCameraFoundationTelemetry.logFusion(
            "FALLBACK_PACKAGE_END",
            "sequence=\(sequenceID.uuidString) outcome=\(success ? "success" : "failure") required=\(counts.required) found=\(counts.found)"
        )
        return success
    }

    @discardableResult
    private static func release(generation: UInt64, sequenceID: UUID) -> Bool {
        let once = state.withLock { box -> Bool in
            if box.lastReleasedGeneration == generation { return false }
            if generation != box.generation && generation != box.armedGeneration { return false }
            box.lastReleasedGeneration = generation
            box.flags = ProductCameraFusionBufferFlags()
            box.retainedSourceRasters = 0
            box.retainedTiles = 0
            box.retainedContactSheet = false
            if box.activeSequenceID == sequenceID {
                box.activeSequenceID = nil
            }
            box.cleanupCount += 1
            return true
        }
        testingLastReleaseFlags = state.withLock { $0.flags }
        ProductCameraFoundationTelemetry.logFusion(
            "FUSION_RELEASED",
            "sequence=\(sequenceID.uuidString) outputBuffer=false sourceRaster=false validationRaster=false continuousMasks=false registrationProxies=false contactSheet=false encodedCandidateBytes=false subjectMaskProxy=false subjectMaskRaster=false activeDelegates=0 exactOnce=\(once)"
        )
        return once
    }
}
#endif
