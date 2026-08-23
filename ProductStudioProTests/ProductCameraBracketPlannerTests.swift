#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraBracketPlannerTests: XCTestCase {
    func testMiddleBaselinePlansNearerThenFarther() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.42)
        XCTAssertEqual(plan.policyVersion, 2)
        XCTAssertEqual(plan.positions.count, 3)
        XCTAssertEqual(plan.positions[0].role, .baseline)
        XCTAssertEqual(plan.positions[1].role, .nearerFocusPlane)
        XCTAssertEqual(plan.positions[2].role, .fartherFocusPlane)
        XCTAssertEqual(plan.positions[0].requestedPosition, Float(0.42), accuracy: 0.0001)
        XCTAssertEqual(plan.positions[1].requestedPosition, Float(0.36), accuracy: 0.0001)
        XCTAssertEqual(plan.positions[2].requestedPosition, Float(0.48), accuracy: 0.0001)
        XCTAssertTrue(ProductCameraBracketPlanner.neverPlansForbiddenFarLensPosition(plan))
        XCTAssertEqual(plan.positions[1].requestedPosition, 0.42 - 0.06, accuracy: 0.0001)
        XCTAssertEqual(plan.positions[2].requestedPosition, 0.42 + 0.06, accuracy: 0.0001)
    }

    func testBaselineExactlyZeroSkipsNearerAndPlansFarther() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.000)
        XCTAssertEqual(plan.positions.first?.requestedPosition ?? -1, Float(0), accuracy: 0.0001)
        XCTAssertFalse(plan.positions.contains(where: { $0.role == .nearerFocusPlane }))
        XCTAssertTrue(plan.skipped.contains(where: { $0.direction == .nearer && ($0.reason == "bound" || $0.reason == "duplicate") }))
        XCTAssertEqual(plan.positions.contains(where: { $0.role == .fartherFocusPlane }), true)
        let farther = plan.positions.first(where: { $0.role == .fartherFocusPlane })
        XCTAssertEqual(farther?.requestedPosition ?? -1, Float(0.06), accuracy: 0.0001)
        XCTAssertEqual(ProductCameraBracketPlanner.availableInitialDirections(in: plan), [.farther])
        XCTAssertTrue(ProductCameraBracketPlanner.isBaselineNearAutomaticBound(0))
    }

    func testBaselineNearLowerBoundSkipsNearer() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.03)
        XCTAssertEqual(plan.positions.first?.requestedPosition ?? -1, Float(0.03), accuracy: 0.0001)
        XCTAssertFalse(plan.positions.contains(where: { $0.role == .nearerFocusPlane }))
        XCTAssertTrue(plan.skipped.contains(where: { $0.direction == .nearer && ($0.reason == "bound" || $0.reason == "duplicate") }))
        XCTAssertTrue(plan.positions.contains(where: { $0.role == .fartherFocusPlane }))
        XCTAssertTrue(plan.positions.allSatisfy { $0.requestedPosition >= 0.02 || $0.role == .baseline })
        XCTAssertEqual(ProductCameraBracketPlanner.availableInitialDirections(in: plan).count, 1)
    }

    func testBaselineNearUpperAutomaticBoundNeverPlans085() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.74)
        XCTAssertTrue(ProductCameraBracketPlanner.neverPlansForbiddenFarLensPosition(plan))
        XCTAssertFalse(plan.positions.contains(where: { $0.requestedPosition >= 0.80 }))
        XCTAssertFalse(plan.positions.contains(where: { abs($0.requestedPosition - 0.85) < 0.01 }))
        for position in plan.positions {
            XCTAssertLessThanOrEqual(position.requestedPosition, 0.75)
        }
        XCTAssertFalse(plan.positions.contains(where: { $0.role == .fartherFocusPlane }))
        XCTAssertTrue(plan.positions.contains(where: { $0.role == .nearerFocusPlane }))
        XCTAssertEqual(ProductCameraBracketPlanner.availableInitialDirections(in: plan), [.nearer])
    }

    func testClampedProbesStayWithinInitialDistance() {
        let policy = ProductCameraBracketPlanningPolicy.current
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.50, policy: policy)
        for item in plan.positions where item.role != .baseline {
            XCTAssertLessThanOrEqual(abs(item.requestedPosition - 0.50), policy.maximumDistanceFromBaselineForInitialSet + 0.0001)
            XCTAssertGreaterThanOrEqual(abs(item.requestedPosition - 0.50), policy.minimumDistinctPositionDelta)
        }
    }

    func testMaximumFiveFramesAndExpansionRequiresGain() {
        let policy = ProductCameraBracketPlanningPolicy.current
        XCTAssertEqual(policy.maximumAutomaticFrames, 5)
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldExpand(
                boundaryClassification: .duplicatePlane,
                complementaryEdgeDetail: false,
                motionValid: true,
                currentCount: 3
            )
        )
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldExpand(
                boundaryClassification: .usefulComplement,
                complementaryEdgeDetail: true,
                motionValid: true,
                currentCount: 5
            )
        )
        XCTAssertTrue(
            ProductCameraBracketPlanner.shouldExpand(
                boundaryClassification: .usefulComplement,
                complementaryEdgeDetail: true,
                motionValid: true,
                currentCount: 3
            )
        )
        var existing: [Float] = [0.42, 0.36, 0.48]
        var added = 0
        while added < 4 {
            guard let extra = ProductCameraBracketPlanner.expansionProbe(
                baseline: 0.42,
                direction: added % 2 == 0 ? .nearer : .farther,
                existing: existing
            ) else { break }
            existing.append(extra.requestedPosition)
            added += 1
        }
        XCTAssertLessThanOrEqual(existing.count, 5)
        XCTAssertFalse(existing.contains(where: { $0 >= 0.80 }))
    }

    func testExpansionProbeMovesNearerInLensPosition() {
        let extra = ProductCameraBracketPlanner.expansionProbe(
            baseline: 0.42,
            direction: .nearer,
            existing: [0.42, 0.36, 0.48]
        )
        XCTAssertEqual(extra?.role, .optionalNearerFocusPlane)
        XCTAssertLessThan(extra?.requestedPosition ?? 1, 0.36)
        XCTAssertGreaterThanOrEqual(extra?.requestedPosition ?? 0, 0.02)
        XCTAssertLessThanOrEqual(abs((extra?.requestedPosition ?? 0) - 0.42), 0.15)
    }

    func testBoundaryDiscoveryFromZeroDuplicateFirstProbe() {
        let policy = ProductCameraBracketPlanningPolicy.current
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0, policy: policy)
        XCTAssertTrue(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .duplicatePlane,
                motionValid: true,
                plan: plan,
                currentCount: 2,
                discoveryCountInDirection: 0,
                achievedPositions: [0.0, 0.06],
                policy: policy
            )
        )
        let first = ProductCameraBracketPlanner.boundaryDiscoveryProbe(
            baseline: 0,
            direction: .farther,
            existingRequested: [0.0, 0.06],
            existingActual: [0.0, 0.06],
            discoveryIndex: 0,
            policy: policy
        )
        XCTAssertEqual(first?.requestedPosition ?? -1, Float(0.12), accuracy: 0.0001)
        XCTAssertEqual(first?.reason, "boundaryDiscovery")
        let second = ProductCameraBracketPlanner.boundaryDiscoveryProbe(
            baseline: 0,
            direction: .farther,
            existingRequested: [0.0, 0.06, 0.12],
            existingActual: [0.0, 0.06, 0.12],
            discoveryIndex: 1,
            policy: policy
        )
        XCTAssertEqual(second?.requestedPosition ?? -1, Float(0.18), accuracy: 0.0001)
        XCTAssertNil(
            ProductCameraBracketPlanner.boundaryDiscoveryProbe(
                baseline: 0,
                direction: .farther,
                existingRequested: [0.0, 0.06, 0.12, 0.18],
                existingActual: [0.0, 0.06, 0.12, 0.18],
                discoveryIndex: 2,
                policy: policy
            )
        )
    }

    func testBoundaryDiscoveryNearLowerBound() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.03)
        XCTAssertTrue(ProductCameraBracketPlanner.shouldDiscoverBoundary(
            classification: .duplicatePlane,
            motionValid: true,
            plan: plan,
            currentCount: 2,
            discoveryCountInDirection: 0,
            achievedPositions: [0.03, 0.09]
        ))
        let probe = ProductCameraBracketPlanner.boundaryDiscoveryProbe(
            baseline: 0.03,
            direction: .farther,
            existingRequested: [0.03, 0.09],
            existingActual: [0.03, 0.09],
            discoveryIndex: 0
        )
        XCTAssertEqual(probe?.requestedPosition ?? -1, Float(0.15), accuracy: 0.0001)
    }

    func testBoundaryDiscoveryNearUpperBoundGoesNearer() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0.74)
        XCTAssertTrue(ProductCameraBracketPlanner.shouldDiscoverBoundary(
            classification: .duplicatePlane,
            motionValid: true,
            plan: plan,
            currentCount: plan.positions.count,
            discoveryCountInDirection: 0,
            achievedPositions: plan.positions.map(\.requestedPosition)
        ))
        let probe = ProductCameraBracketPlanner.boundaryDiscoveryProbe(
            baseline: 0.74,
            direction: .nearer,
            existingRequested: plan.positions.map(\.requestedPosition),
            existingActual: plan.positions.map(\.requestedPosition),
            discoveryIndex: 0
        )
        XCTAssertEqual(probe?.requestedPosition ?? -1, Float(0.62), accuracy: 0.0001)
        XCTAssertLessThan(probe?.requestedPosition ?? 1, 0.74)
        XCTAssertFalse((probe?.requestedPosition ?? 0) >= 0.80)
    }

    func testBoundaryDiscoveryStopsForUsefulGloballyDefocusedOrIndistinct() {
        let plan = ProductCameraBracketPlanner.initialPlan(baseline: 0)
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .usefulComplement,
                motionValid: true,
                plan: plan,
                currentCount: 2,
                discoveryCountInDirection: 0,
                achievedPositions: [0, 0.06]
            )
        )
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .globallyDefocused,
                motionValid: true,
                plan: plan,
                currentCount: 2,
                discoveryCountInDirection: 0,
                achievedPositions: [0, 0.06]
            )
        )
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .duplicatePlane,
                motionValid: false,
                plan: plan,
                currentCount: 2,
                discoveryCountInDirection: 0,
                achievedPositions: [0, 0.06]
            )
        )
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .duplicatePlane,
                motionValid: true,
                plan: plan,
                currentCount: 2,
                discoveryCountInDirection: 0,
                achievedPositions: [0.0, 0.06, 0.06]
            )
        )
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .duplicatePlane,
                motionValid: true,
                plan: plan,
                currentCount: 5,
                discoveryCountInDirection: 0,
                achievedPositions: [0, 0.06]
            )
        )
        let middle = ProductCameraBracketPlanner.initialPlan(baseline: 0.42)
        XCTAssertFalse(
            ProductCameraBracketPlanner.shouldDiscoverBoundary(
                classification: .duplicatePlane,
                motionValid: true,
                plan: middle,
                currentCount: 3,
                discoveryCountInDirection: 0,
                achievedPositions: [0.42, 0.36, 0.48]
            )
        )
    }

    func testBoundaryDiscoveryEnforcesMaximumFive() {
        let policy = ProductCameraBracketPlanningPolicy.current
        XCTAssertNil(
            ProductCameraBracketPlanner.boundaryDiscoveryProbe(
                baseline: 0,
                direction: .farther,
                existingRequested: [0, 0.06, 0.12, 0.18, 0.24],
                existingActual: [0, 0.06, 0.12, 0.18, 0.24],
                discoveryIndex: 0,
                policy: policy
            )
        )
    }

    func testLegacyJSONMapsReversedFarNearRolesWithoutCrashing() throws {
        let old = """
        {
          "schemaVersion": 1,
          "policyVersion": 1,
          "planningPolicyVersion": 1,
          "sequenceID": "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE",
          "deviceIdentifier": "legacy",
          "deviceType": "builtInWideAngleCamera",
          "baselineSource": "auto",
          "baselinePosition": 0.0,
          "focusPoint": "0.50,0.50",
          "plannedPositions": [0.0, 0.06],
          "actualPositions": [0.0, 0.06],
          "frames": [
            {
              "captureID": "00000000-0000-0000-0000-000000000001",
              "role": "baseline",
              "requestedLensPosition": 0.0,
              "actualLensPosition": 0.0,
              "settleResult": "settled",
              "settleElapsedMs": 1,
              "settleStableMs": 1,
              "focusLockElapsedMs": 1,
              "exposure": {
                "iso": 64,
                "exposureDurationSeconds": 0.01,
                "exposureBias": 0,
                "whiteBalanceRed": 1,
                "whiteBalanceGreen": 1,
                "whiteBalanceBlue": 1,
                "exposureMode": "locked",
                "whiteBalanceMode": "locked"
              },
              "encodedPixelWidth": 64,
              "encodedPixelHeight": 48,
              "encodedByteSize": 10,
              "sha256": "abc",
              "fileName": "baseline.jpg",
              "classification": "baseline",
              "classificationReasons": []
            },
            {
              "captureID": "00000000-0000-0000-0000-000000000002",
              "role": "nearProbe",
              "requestedLensPosition": 0.06,
              "actualLensPosition": 0.06,
              "settleResult": "settled",
              "settleElapsedMs": 1,
              "settleStableMs": 1,
              "focusLockElapsedMs": 1,
              "exposure": {
                "iso": 64,
                "exposureDurationSeconds": 0.01,
                "exposureBias": 0,
                "whiteBalanceRed": 1,
                "whiteBalanceGreen": 1,
                "whiteBalanceBlue": 1,
                "exposureMode": "locked",
                "whiteBalanceMode": "locked"
              },
              "encodedPixelWidth": 64,
              "encodedPixelHeight": 48,
              "encodedByteSize": 10,
              "sha256": "def",
              "fileName": "near-1.jpg",
              "classification": "duplicatePlane",
              "classificationReasons": []
            }
          ],
          "bestSingleReason": "validBaseline",
          "peakResidentMB": 212.875,
          "beginResidentMB": 200.0,
          "endResidentMB": 210.0,
          "totalDurationMs": 3512,
          "completed": true
        }
        """.data(using: .utf8)!
        let document = try JSONDecoder().decode(ProductCameraBracketAnalysisDocument.self, from: old)
        XCTAssertEqual(document.frames[1].role, .fartherFocusPlane)
        XCTAssertEqual(document.endingResidentMB, 210.0, accuracy: 0.001)
        XCTAssertEqual(document.peakResidentMB, 212.875, accuracy: 0.001)
        XCTAssertEqual(document.residentDeltaFromBeginMB, 12.875, accuracy: 0.001)
        let skip = try JSONDecoder().decode(ProductCameraBracketSkip.self, from: Data(#"{"direction":"far","reason":"bound"}"#.utf8))
        XCTAssertEqual(skip.direction, .nearer)
        let farProbe = try JSONDecoder().decode(ProductCameraBracketRole.self, from: Data(#""farProbe""#.utf8))
        XCTAssertEqual(farProbe, .nearerFocusPlane)
    }
}
#endif
