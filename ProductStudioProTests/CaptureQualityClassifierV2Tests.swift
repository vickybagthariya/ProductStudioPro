import XCTest
@testable import ProductStudioPro

final class CaptureQualityClassifierV2Tests: XCTestCase {

    // MARK: - Physical-device fixtures

    func testSevereBlurryCaptureIsClearlySoftViaGlobalAgreement() {
        let result = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: 0.195,
                center: 0.452,
                tileMedian: 0.130,
                tileMax: 0.589,
                subjectInterior: 0.789,
                subjectAvailable: true,
                analysisFailed: false
            )
        )
        XCTAssertEqual(result.diagnosticsVersion, 2)
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testModerateVisiblySoftCatalogCaptureRemainsUncertainOnV2() {
        // Pass 2.1 false-negative fixture. Physical capture 1BD917FF-8F5A-451E-A456-107E56A34C7D
        // was visibly soft (label text / lower detail) but subjectInterior saturated at 1.000.
        // Classifier v2 must stay uncertain — do not broaden global thresholds.
        let result = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: 0.619,
                center: 1.000,
                tileMedian: 0.239,
                tileMax: 1.000,
                subjectInterior: 1.000,
                subjectAvailable: true,
                analysisFailed: false
            )
        )
        XCTAssertEqual(result.diagnosticsVersion, 2)
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testSecondCaptureRemainsUncertain() {
        let result = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: 0.640,
                center: 1.000,
                tileMedian: 0.257,
                tileMax: 1.000,
                subjectInterior: 1.000,
                subjectAvailable: true,
                analysisFailed: false
            )
        )
        XCTAssertEqual(result.diagnosticsVersion, 2)
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testSharpReferenceIsClearlySharp() {
        let result = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: 1.000,
                center: 1.000,
                tileMedian: 0.851,
                tileMax: 1.000,
                subjectInterior: 1.000,
                subjectAvailable: true,
                analysisFailed: false
            )
        )
        XCTAssertEqual(result.diagnosticsVersion, 2)
        XCTAssertEqual(result.band, .clearlySharp)
        XCTAssertEqual(result.reasons, [.strongAgreementSharp])
    }

    // MARK: - Global route boundaries (at / just below / just above)

    private func globalBase(
        full: Double = 0.22,
        center: Double = 0.55,
        tileMedian: Double = 0.18,
        tileMax: Double? = 0.75,
        subjectInterior: Double? = 0.789,
        subjectAvailable: Bool = true
    ) -> CaptureQualityClassifier.Input {
        CaptureQualityClassifier.Input(
            fullFrame: full,
            center: center,
            tileMedian: tileMedian,
            tileMax: tileMax,
            subjectInterior: subjectInterior,
            subjectAvailable: subjectAvailable,
            analysisFailed: false
        )
    }

    func testGlobalRouteQualifiesAtEveryThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase())
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteQualifiesJustBelowFullFrameThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(full: 0.2199))
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteRejectsJustAboveFullFrameThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(full: 0.2201))
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testGlobalRouteQualifiesJustBelowCenterThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(center: 0.5499))
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteRejectsJustAboveCenterThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(center: 0.5501))
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testGlobalRouteQualifiesJustBelowTileMedianThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(tileMedian: 0.1799))
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteRejectsJustAboveTileMedianThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(tileMedian: 0.1801))
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testGlobalRouteQualifiesJustBelowTileMaxThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(tileMax: 0.7499))
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteRejectsJustAboveTileMaxThreshold() {
        let result = CaptureQualityClassifier.classify(globalBase(tileMax: 0.7501))
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertEqual(result.reasons, [.metricsDisagree])
    }

    func testMissingTileMaxCannotUseGlobalRoute() {
        let result = CaptureQualityClassifier.classify(globalBase(tileMax: nil))
        XCTAssertEqual(result.band, .uncertain)
        XCTAssertFalse(result.reasons.contains(.globalSevereAgreement))
    }

    func testInflatedSubjectInteriorDoesNotVetoGlobalRoute() {
        let result = CaptureQualityClassifier.classify(globalBase(subjectInterior: 1.0))
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    func testGlobalRouteFiresBeforeSubjectIsAvailable() {
        let result = CaptureQualityClassifier.classify(
            globalBase(subjectInterior: nil, subjectAvailable: false)
        )
        XCTAssertEqual(result.band, .clearlySoft)
        XCTAssertEqual(result.reasons, [.globalSevereAgreement])
    }

    // MARK: - Persistence / v1 compatibility

    func testV1SnapshotDecodesWithoutTileMaxAndIsNotRescored() throws {
        let v1 = CaptureQualitySnapshot(
            diagnosticsVersion: 1,
            measuredAt: Date(timeIntervalSince1970: 0),
            captureRevision: 1,
            captureSource: .systemCamera,
            confidenceBand: .uncertain,
            fullFrameScore: 0.195,
            centerScore: 0.452,
            subjectInteriorScore: 0.789,
            tileMedianScore: 0.130,
            tileMaxScore: nil,
            subjectMeasurementAvailable: true,
            userChoseUseAnyway: false
        )
        let encoded = try JSONEncoder().encode(v1)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(object["tileMaxScore"], "v1 payload must omit tileMax")

        let decoded = try JSONDecoder().decode(CaptureQualitySnapshot.self, from: encoded)
        XCTAssertEqual(decoded.diagnosticsVersion, 1)
        XCTAssertNil(decoded.tileMaxScore)
        XCTAssertEqual(decoded.confidenceBand, .uncertain)
        XCTAssertFalse(decoded.shouldShowCaptureWarning)
        XCTAssertFalse(decoded.shouldReportQueueBlur)
    }

    func testAnalysisFailureIsUnavailableNotClearlySoft() {
        let result = CaptureQualityClassifier.classify(
            CaptureQualityClassifier.Input(
                fullFrame: 0.195,
                center: 0.452,
                tileMedian: 0.130,
                tileMax: 0.589,
                subjectInterior: nil,
                subjectAvailable: false,
                analysisFailed: true
            )
        )
        XCTAssertEqual(result.band, .unavailable)
        XCTAssertEqual(result.reasons, [.analysisFailed])
    }
}
