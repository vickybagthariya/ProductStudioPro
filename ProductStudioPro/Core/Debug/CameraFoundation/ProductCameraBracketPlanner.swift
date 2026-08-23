#if DEBUG
import Foundation

/// Plans Adaptive probes in `AVCaptureDevice.lensPosition` space.
/// nearerFocusPlane = baseline - delta (closer focus). fartherFocusPlane = baseline + delta (farther focus).
enum ProductCameraBracketPlanner {
    static func initialPlan(
        baseline rawBaseline: Float,
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> ProductCameraBracketPlan {
        var skipped: [ProductCameraBracketSkip] = []
        var positions: [ProductCameraBracketPlannedPosition] = []

        let baseline = ProductCameraFocusMath.clampLensPosition(rawBaseline)
        positions.append(
            ProductCameraBracketPlannedPosition(
                role: .baseline,
                requestedPosition: baseline,
                reason: "observedBaseline"
            )
        )

        for direction in [ProductCameraBracketDirection.nearer, .farther] {
            let role = ProductCameraBracketRole.initialRole(for: direction)
            if let planned = probe(
                baseline: baseline,
                direction: direction,
                role: role,
                delta: policy.initialDelta,
                maxDistance: policy.maximumDistanceFromBaselineForInitialSet,
                existing: positions.map(\.requestedPosition),
                policy: policy
            ) {
                positions.append(planned)
                ProductCameraFoundationTelemetry.logBracket(
                    "PROBE_PLANNED",
                    "direction=\(direction.rawValue) requested=\(ProductCameraFocusMath.formatLens(planned.requestedPosition)) role=\(role.rawValue)"
                )
            } else {
                let reason = skipReason(
                    baseline: baseline,
                    direction: direction,
                    delta: policy.initialDelta,
                    maxDistance: policy.maximumDistanceFromBaselineForInitialSet,
                    existing: positions.map(\.requestedPosition),
                    policy: policy
                )
                skipped.append(ProductCameraBracketSkip(direction: direction, reason: reason))
                ProductCameraFoundationTelemetry.logBracket(
                    "PROBE_SKIPPED",
                    "direction=\(direction.rawValue) reason=\(reason)"
                )
            }
        }

        ProductCameraFoundationTelemetry.logBracket(
            "PLAN",
            "baseline=\(ProductCameraFocusMath.formatLens(baseline)) positions=\(ProductCameraBracketMath.formatPositions(positions.map(\.requestedPosition))) policyVersion=\(policy.version)"
        )
        return ProductCameraBracketPlan(
            policyVersion: policy.version,
            baseline: baseline,
            positions: positions,
            skipped: skipped
        )
    }

    static func expansionProbe(
        baseline: Float,
        direction: ProductCameraBracketDirection,
        existing: [Float],
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> ProductCameraBracketPlannedPosition? {
        guard existing.count < policy.maximumAutomaticFrames else {
            ProductCameraFoundationTelemetry.logBracket(
                "PROBE_SKIPPED",
                "direction=\(direction.rawValue) reason=maxFrames"
            )
            return nil
        }
        let role = ProductCameraBracketRole.optionalRole(for: direction)
        if let planned = probe(
            baseline: baseline,
            direction: direction,
            role: role,
            delta: policy.expansionDelta,
            maxDistance: policy.maximumDistanceFromBaselineForExpansion,
            existing: existing,
            policy: policy,
            expandFromBoundary: true
        ) {
            ProductCameraFoundationTelemetry.logBracket(
                "PROBE_ADDED",
                "direction=\(direction.rawValue) reason=complementaryEdgeDetail requested=\(ProductCameraFocusMath.formatLens(planned.requestedPosition))"
            )
            return planned
        }
        let reason = skipReason(
            baseline: baseline,
            direction: direction,
            delta: policy.expansionDelta,
            maxDistance: policy.maximumDistanceFromBaselineForExpansion,
            existing: existing,
            policy: policy,
            expandFromBoundary: true
        )
        ProductCameraFoundationTelemetry.logBracket(
            "PROBE_SKIPPED",
            "direction=\(direction.rawValue) reason=\(reason)"
        )
        return nil
    }

    static func shouldExpand(
        boundaryClassification: ProductCameraBracketClassification,
        complementaryEdgeDetail: Bool,
        motionValid: Bool,
        currentCount: Int,
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> Bool {
        guard currentCount < policy.maximumAutomaticFrames else { return false }
        guard motionValid else { return false }
        guard complementaryEdgeDetail else { return false }
        return boundaryClassification == .usefulComplement
    }

    static func isBaselineNearAutomaticBound(
        _ baseline: Float,
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> Bool {
        baseline <= policy.absoluteAutomaticLowerBound + policy.boundaryDiscoveryProximityToBound
            || baseline >= policy.absoluteAutomaticUpperBound - policy.boundaryDiscoveryProximityToBound
    }

    static func availableInitialDirections(in plan: ProductCameraBracketPlan) -> [ProductCameraBracketDirection] {
        plan.positions.compactMap { position in
            position.role.isInitialProbe ? position.role.direction : nil
        }
    }

    static func shouldDiscoverBoundary(
        classification: ProductCameraBracketClassification,
        motionValid: Bool,
        plan: ProductCameraBracketPlan,
        currentCount: Int,
        discoveryCountInDirection: Int,
        achievedPositions: [Float],
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> Bool {
        guard currentCount < policy.maximumAutomaticFrames else { return false }
        guard motionValid else { return false }
        guard classification == .duplicatePlane else { return false }
        guard isBaselineNearAutomaticBound(plan.baseline, policy: policy) else { return false }
        guard availableInitialDirections(in: plan).count == 1 else { return false }
        guard discoveryCountInDirection < policy.boundaryDiscoveryOffsetsFromBaseline.count else { return false }
        guard ProductCameraBracketMath.positionsAreDistinct(
            achievedPositions,
            minimumDelta: policy.minimumDistinctPositionDelta
        ) else { return false }
        return true
    }

    static func boundaryDiscoveryProbe(
        baseline: Float,
        direction: ProductCameraBracketDirection,
        existingRequested: [Float],
        existingActual: [Float],
        discoveryIndex: Int,
        policy: ProductCameraBracketPlanningPolicy = .current
    ) -> ProductCameraBracketPlannedPosition? {
        guard existingRequested.count < policy.maximumAutomaticFrames else {
            ProductCameraFoundationTelemetry.logBracket(
                "PROBE_SKIPPED",
                "direction=\(direction.rawValue) reason=maxFrames"
            )
            return nil
        }
        guard discoveryIndex >= 0, discoveryIndex < policy.boundaryDiscoveryOffsetsFromBaseline.count else {
            return nil
        }
        let offset = policy.boundaryDiscoveryOffsetsFromBaseline[discoveryIndex]
        let raw = baseline + direction.signedDelta(magnitude: offset)
        let discoveryReason = discoveryIndex == 0 ? "firstProbeDuplicate" : "stillDuplicate"
        let planned = finalizeProbe(
            raw: raw,
            baseline: baseline,
            direction: direction,
            role: .optionalRole(for: direction),
            maxDistance: policy.maximumDistanceFromBaselineForBoundaryDiscovery,
            existing: existingRequested + existingActual,
            policy: policy,
            reason: "boundaryDiscovery"
        )
        if let planned {
            ProductCameraFoundationTelemetry.logBracket(
                "BOUNDARY_DISCOVERY",
                "direction=\(direction.rawValue) reason=\(discoveryReason)"
            )
            ProductCameraFoundationTelemetry.logBracket(
                "PROBE_PLANNED",
                "requested=\(ProductCameraFocusMath.formatLens(planned.requestedPosition)) direction=\(direction.rawValue) reason=boundaryDiscovery"
            )
        } else {
            let reason = skipReason(
                baseline: baseline,
                direction: direction,
                delta: offset,
                maxDistance: policy.maximumDistanceFromBaselineForBoundaryDiscovery,
                existing: existingRequested + existingActual,
                policy: policy
            )
            ProductCameraFoundationTelemetry.logBracket(
                "PROBE_SKIPPED",
                "direction=\(direction.rawValue) reason=\(reason)"
            )
        }
        return planned
    }

    static func neverPlansForbiddenFarLensPosition(_ plan: ProductCameraBracketPlan) -> Bool {
        plan.positions.allSatisfy { $0.requestedPosition < 0.80 }
    }

    private static func probe(
        baseline: Float,
        direction: ProductCameraBracketDirection,
        role: ProductCameraBracketRole,
        delta: Float,
        maxDistance: Float,
        existing: [Float],
        policy: ProductCameraBracketPlanningPolicy,
        expandFromBoundary: Bool = false
    ) -> ProductCameraBracketPlannedPosition? {
        let origin = expandFromBoundary
            ? direction.extremePosition(of: existing, baseline: baseline)
            : baseline
        let raw = origin + direction.signedDelta(magnitude: delta)
        return finalizeProbe(
            raw: raw,
            baseline: baseline,
            direction: direction,
            role: role,
            maxDistance: maxDistance,
            existing: existing,
            policy: policy,
            reason: expandFromBoundary ? "complementaryEdgeDetail" : "initialProbe"
        )
    }

    private static func finalizeProbe(
        raw unclamped: Float,
        baseline: Float,
        direction: ProductCameraBracketDirection,
        role: ProductCameraBracketRole,
        maxDistance: Float,
        existing: [Float],
        policy: ProductCameraBracketPlanningPolicy,
        reason: String
    ) -> ProductCameraBracketPlannedPosition? {
        var raw = unclamped
        let unclampedDistance = abs(raw - baseline)
        raw = min(max(raw, policy.absoluteAutomaticLowerBound), policy.absoluteAutomaticUpperBound)
        if abs(raw - baseline) > maxDistance {
            raw = baseline + direction.signedDelta(magnitude: maxDistance)
            raw = min(max(raw, policy.absoluteAutomaticLowerBound), policy.absoluteAutomaticUpperBound)
        }
        if raw >= 0.80 {
            return nil
        }
        if !ProductCameraBracketMath.isValidLensPosition(raw) {
            return nil
        }
        if existing.contains(where: { abs($0 - raw) < policy.minimumDistinctPositionDelta }) {
            return nil
        }
        if unclampedDistance > maxDistance + 0.0001, abs(raw - baseline) < policy.minimumDistinctPositionDelta {
            return nil
        }
        return ProductCameraBracketPlannedPosition(
            role: role,
            requestedPosition: raw,
            reason: reason
        )
    }

    private static func skipReason(
        baseline: Float,
        direction: ProductCameraBracketDirection,
        delta: Float,
        maxDistance: Float,
        existing: [Float],
        policy: ProductCameraBracketPlanningPolicy,
        expandFromBoundary: Bool = false
    ) -> String {
        if existing.count >= policy.maximumAutomaticFrames {
            return "maxFrames"
        }
        let origin = expandFromBoundary
            ? direction.extremePosition(of: existing, baseline: baseline)
            : baseline
        var raw = origin + direction.signedDelta(magnitude: delta)
        if raw < policy.absoluteAutomaticLowerBound || raw > policy.absoluteAutomaticUpperBound {
            raw = min(max(raw, policy.absoluteAutomaticLowerBound), policy.absoluteAutomaticUpperBound)
            if existing.contains(where: { abs($0 - raw) < policy.minimumDistinctPositionDelta }) {
                return "bound"
            }
            return "bound"
        }
        if abs(raw - baseline) > maxDistance {
            return "bound"
        }
        if raw >= 0.80 {
            return "bound"
        }
        if existing.contains(where: { abs($0 - raw) < policy.minimumDistinctPositionDelta }) {
            return "duplicate"
        }
        return "noGain"
    }
}
#endif
