#if DEBUG
import Foundation

enum ProductCameraFusionPlanner {
    static func plan(
        frames: [ProductCameraBracketFrameRecord],
        bestSingleID: UUID?,
        sequenceID: UUID,
        policy: ProductCameraFusionPolicy = .current,
        fileExists: (ProductCameraBracketRole) -> Bool,
        encodedIsValid: (ProductCameraBracketRole) -> Bool
    ) -> ProductCameraFusionPlan {
        let best = frames.first(where: { $0.captureID == bestSingleID })
            ?? frames.first(where: { $0.role == .baseline })
            ?? frames.first
        guard let best else {
            return ProductCameraFusionPlan(
                bestSingle: nil,
                eligible: [],
                decisions: [],
                fallbackReason: "missingBestSingle"
            )
        }
        if !fileExists(best.role) || !encodedIsValid(best.role) {
            return ProductCameraFusionPlan(
                bestSingle: best,
                eligible: [],
                decisions: [
                    ProductCameraFusionCandidateDecision(
                        captureID: best.captureID,
                        role: best.role,
                        classification: best.classification,
                        accepted: false,
                        reason: fileExists(best.role) ? "corruptJPEG" : "missingJPEG",
                        actualLensPosition: best.actualLensPosition
                    )
                ],
                fallbackReason: fileExists(best.role) ? "corruptBestSingleJPEG" : "missingBestSingleJPEG"
            )
        }

        var eligible: [ProductCameraBracketFrameRecord] = []
        var decisions: [ProductCameraFusionCandidateDecision] = []
        var acceptedLens: [Float] = []

        for frame in frames {
            let decision = evaluate(
                frame: frame,
                best: best,
                acceptedLens: acceptedLens,
                policy: policy,
                fileExists: fileExists,
                encodedIsValid: encodedIsValid
            )
            decisions.append(decision)
            if decision.accepted {
                eligible.append(frame)
                acceptedLens.append(frame.actualLensPosition)
                ProductCameraFoundationTelemetry.logFusion(
                    "CANDIDATE_ACCEPTED",
                    "sequence=\(sequenceID.uuidString) captureID=\(frame.captureID.uuidString) role=\(frame.role.rawValue) class=\(frame.classification.rawValue)"
                )
            } else {
                ProductCameraFoundationTelemetry.logFusion(
                    "CANDIDATE_REJECTED",
                    "sequence=\(sequenceID.uuidString) captureID=\(frame.captureID.uuidString) role=\(frame.role.rawValue) class=\(frame.classification.rawValue) reason=\(decision.reason)"
                )
            }
        }

        var fallback: String?
        if eligible.count < 2 {
            fallback = eligible.isEmpty ? "noEligibleFrames" : "onlyBaselineEligible"
            if eligible.count == 1, eligible[0].captureID == best.captureID {
                fallback = "onlyBaselineEligible"
            }
        } else if eligible.allSatisfy({ $0.captureID == best.captureID || $0.classification == .baseline })
            && eligible.filter({ $0.classification == .usefulComplement }).isEmpty {
            let complements = eligible.filter { $0.captureID != best.captureID }
            if complements.isEmpty {
                fallback = "onlyBaselineEligible"
            }
        }

        if fallback == nil,
           eligible.filter({ $0.captureID != best.captureID }).isEmpty {
            fallback = "onlyBaselineEligible"
        }

        return ProductCameraFusionPlan(
            bestSingle: best,
            eligible: eligible,
            decisions: decisions,
            fallbackReason: fallback
        )
    }

    static func acceptsRegisteredTransform(
        _ transform: ProductCameraFusionTransform,
        policy: ProductCameraFusionPolicy = .current
    ) -> Bool {
        transform.accepted && policy.acceptsRegistrationConfidence(transform.confidence)
    }

    static func evaluate(
        frame: ProductCameraBracketFrameRecord,
        best: ProductCameraBracketFrameRecord,
        acceptedLens: [Float],
        policy: ProductCameraFusionPolicy,
        fileExists: (ProductCameraBracketRole) -> Bool,
        encodedIsValid: (ProductCameraBracketRole) -> Bool
    ) -> ProductCameraFusionCandidateDecision {
        func rejected(_ reason: String) -> ProductCameraFusionCandidateDecision {
            ProductCameraFusionCandidateDecision(
                captureID: frame.captureID,
                role: frame.role,
                classification: frame.classification,
                accepted: false,
                reason: reason,
                actualLensPosition: frame.actualLensPosition
            )
        }
        if !fileExists(frame.role) {
            return rejected("missingJPEG")
        }
        if !encodedIsValid(frame.role) {
            return rejected("corruptJPEG")
        }
        switch frame.classification {
        case .globallyDefocused:
            return rejected("globallyDefocused")
        case .duplicatePlane:
            return rejected("duplicatePlane")
        case .motionInvalid:
            return rejected("motionInvalid")
        case .exposureMismatch:
            return rejected("exposureMismatch")
        case .analysisUnavailable:
            return rejected("analysisUnavailable")
        case .baseline, .usefulComplement:
            break
        }
        if frame.motion?.exceedsLimit == true {
            return rejected("motionInvalid")
        }
        if frame.captureID != best.captureID {
            let delta = abs(frame.actualLensPosition - best.actualLensPosition)
            if delta < policy.minDistinctLensDelta {
                return rejected("lensNotDistinct")
            }
            if acceptedLens.contains(where: { abs($0 - frame.actualLensPosition) < policy.minDistinctLensDelta }) {
                return rejected("lensNotDistinct")
            }
        }
        return ProductCameraFusionCandidateDecision(
            captureID: frame.captureID,
            role: frame.role,
            classification: frame.classification,
            accepted: true,
            reason: frame.captureID == best.captureID ? "bestSingle" : "usefulComplement",
            actualLensPosition: frame.actualLensPosition
        )
    }
}
#endif
