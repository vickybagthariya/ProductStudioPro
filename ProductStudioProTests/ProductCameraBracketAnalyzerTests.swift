#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraBracketAnalyzerTests: XCTestCase {
    func testSharpBaselineClassifiesAsBaseline() {
        let data = ProductCameraBracketFixture.sharpJPEG()
        let metrics = ProductCameraBracketAnalyzer.analyzeEncodedJPEG(data, tapPoint: nil)
        XCTAssertNotNil(metrics)
        XCTAssertGreaterThan(metrics?.tileMedian ?? 0, 0)
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: metrics!,
            role: .baseline,
            baseline: nil,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: .unavailable,
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .baseline)
    }

    func testComplementaryNearerAndFartherPlanes() {
        let baseline = metrics(ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5)))
        let far = metrics(ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.18, y: 0.18, width: 0.28, height: 0.64)))
        let near = metrics(ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.54, y: 0.18, width: 0.28, height: 0.64)))
        let farResult = ProductCameraBracketAnalyzer.classify(
            metrics: boosted(far, versus: baseline, regionGain: 0.20),
            role: .nearerFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        let nearResult = ProductCameraBracketAnalyzer.classify(
            metrics: boosted(near, versus: baseline, regionGain: 0.20),
            role: .fartherFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        XCTAssertEqual(farResult.classification, .usefulComplement)
        XCTAssertEqual(nearResult.classification, .usefulComplement)
    }

    func testDuplicatePlane() {
        let baseline = metrics(ProductCameraBracketFixture.sharpJPEG())
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: baseline,
            role: .nearerFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .duplicatePlane)
    }

    func testGloballyDefocusedFartherFixture() {
        let baseline = metrics(ProductCameraBracketFixture.sharpJPEG())
        let near = metrics(ProductCameraBracketFixture.blurredJPEG())
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: near,
            role: .fartherFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .globallyDefocused)
    }

    func testTexturedBackgroundDoesNotCountAsComplement() {
        let baseline = metrics(ProductCameraBracketFixture.blurredJPEG())
        var textured = baseline
        let mask = ProductCameraBracketAnalyzer.productTileMask(grid: 8, tapPoint: nil, policy: .v1)
        textured.tileMap = baseline.tileMap.enumerated().map { index, value in
            mask[index] ? value : value + 0.8
        }
        textured.tileMax = 0.9
        textured.fullFrameSharpness = baseline.fullFrameSharpness + 0.15
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: textured,
            role: .nearerFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        XCTAssertNotEqual(result.classification, .usefulComplement)
        XCTAssertEqual(result.classification, .duplicatePlane)
    }

    func testExposureMismatch() {
        let baseline = metrics(ProductCameraBracketFixture.sharpJPEG())
        var drifted = lockedExposure()
        drifted.iso = 400
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: baseline,
            role: .nearerFocusPlane,
            baseline: baseline,
            exposure: drifted,
            lockedExposure: lockedExposure(),
            motion: matchedMotion(),
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .exposureMismatch)
    }

    func testExcessiveMotion() {
        let baseline = metrics(ProductCameraBracketFixture.sharpJPEG())
        let motion = ProductCameraBracketMotionEstimate(
            translationX: 80,
            translationY: 12,
            rotationDegrees: 0.2,
            confidence: 0.9,
            exceedsLimit: true,
            available: true
        )
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: boosted(baseline, versus: baseline, regionGain: 0.3),
            role: .fartherFocusPlane,
            baseline: baseline,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: motion,
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .motionInvalid)
    }

    func testAnalysisFailure() {
        XCTAssertNil(ProductCameraBracketAnalyzer.analyzeEncodedJPEG(Data("not-a-jpeg".utf8), tapPoint: nil))
        let result = ProductCameraBracketAnalyzer.classify(
            metrics: metrics(ProductCameraBracketFixture.sharpJPEG()),
            role: .nearerFocusPlane,
            baseline: nil,
            exposure: lockedExposure(),
            lockedExposure: lockedExposure(),
            motion: nil,
            tapPoint: nil
        )
        XCTAssertEqual(result.classification, .analysisUnavailable)
    }

    func testBestSingleFallsBackToBaseline() {
        let baselineID = UUID()
        let defocusedID = UUID()
        let frames = [
            frame(id: baselineID, role: .baseline, classification: .baseline, product: 0.4, median: 0.4),
            frame(id: defocusedID, role: .fartherFocusPlane, classification: .globallyDefocused, product: 0.9, median: 0.05)
        ]
        let best = ProductCameraBracketAnalyzer.selectBestSingle(frames: frames)
        XCTAssertEqual(best.id, baselineID)
        XCTAssertFalse(best.reason.isEmpty)
    }

    func testProxyIsBoundedAndReleased() {
        let data = ProductCameraBracketFixture.sharpJPEG(width: 128, height: 96)
        let proxy = ProductCameraFoundationImageIO.analysisProxyCGImage(from: data, maxLongEdge: 1024)
        XCTAssertNotNil(proxy)
        XCTAssertLessThanOrEqual(max(proxy?.width ?? 0, proxy?.height ?? 0), 1024)
        let metrics = ProductCameraBracketAnalyzer.analyzeEncodedJPEG(data, tapPoint: CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(metrics?.tileGrid, 8)
        XCTAssertEqual(metrics?.tileMap.count, 64)
    }

    private func metrics(_ data: Data) -> ProductCameraBracketFrameMetrics {
        ProductCameraBracketAnalyzer.analyzeEncodedJPEG(data, tapPoint: nil) ?? ProductCameraBracketFrameMetrics(
            fullFrameSharpness: 0,
            centerSharpness: 0,
            tileMedian: 0,
            tileMin: 0,
            tileMax: 0,
            tileMap: [Double](repeating: 0, count: 64),
            tileGrid: 8,
            productRegionScore: 0,
            edgeDetailCoverage: 0,
            saturationClipPercent: 0,
            extremelyDarkPercent: 0,
            globalDefocusScore: 1,
            analyzedWidth: 8,
            analyzedHeight: 8,
            proxyWidth: 8,
            proxyHeight: 8,
            analysisMs: 0
        )
    }

    private func boosted(
        _ candidate: ProductCameraBracketFrameMetrics,
        versus baseline: ProductCameraBracketFrameMetrics,
        regionGain: Double
    ) -> ProductCameraBracketFrameMetrics {
        var next = candidate
        let mask = ProductCameraBracketAnalyzer.productTileMask(grid: 8, tapPoint: nil, policy: .v1)
        next.tileMap = baseline.tileMap.enumerated().map { index, value in
            if mask[index] { return value + regionGain }
            return value
        }
        next.productRegionScore = baseline.productRegionScore + regionGain
        next.tileMedian = max(baseline.tileMedian * 0.8, candidate.tileMedian)
        next.fullFrameSharpness = max(baseline.fullFrameSharpness * 0.8, candidate.fullFrameSharpness)
        return next
    }

    private func lockedExposure() -> ProductCameraBracketExposureSample {
        ProductCameraBracketExposureSample(
            iso: 64,
            exposureDurationSeconds: 0.01,
            exposureBias: 0,
            whiteBalanceRed: 1.2,
            whiteBalanceGreen: 1.0,
            whiteBalanceBlue: 1.1,
            exposureMode: "locked",
            whiteBalanceMode: "locked"
        )
    }

    private func matchedMotion() -> ProductCameraBracketMotionEstimate {
        ProductCameraBracketMotionEstimate(
            translationX: 1.2,
            translationY: -0.8,
            rotationDegrees: 0.1,
            confidence: 0.8,
            exceedsLimit: false,
            available: true
        )
    }

    private func frame(
        id: UUID,
        role: ProductCameraBracketRole,
        classification: ProductCameraBracketClassification,
        product: Double,
        median: Double
    ) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: id,
            role: role,
            requestedLensPosition: 0.4,
            actualLensPosition: 0.4,
            settleResult: "settled",
            settleElapsedMs: 150,
            settleStableMs: 150,
            focusLockElapsedMs: 20,
            exposure: lockedExposure(),
            encodedPixelWidth: 64,
            encodedPixelHeight: 48,
            encodedByteSize: 100,
            sha256: "abc",
            fileName: role.fileName,
            metrics: ProductCameraBracketFrameMetrics(
                fullFrameSharpness: median,
                centerSharpness: product,
                tileMedian: median,
                tileMin: 0,
                tileMax: 1,
                tileMap: [Double](repeating: median, count: 64),
                tileGrid: 8,
                productRegionScore: product,
                edgeDetailCoverage: 0.2,
                saturationClipPercent: 0,
                extremelyDarkPercent: 0,
                globalDefocusScore: 0,
                analyzedWidth: 64,
                analyzedHeight: 48,
                proxyWidth: 64,
                proxyHeight: 48,
                analysisMs: 1
            ),
            motion: matchedMotion(),
            classification: classification,
            classificationReasons: []
        )
    }
}
#endif
