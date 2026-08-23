#if DEBUG
import CoreGraphics
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionRegisteredFocusMapTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 64, proxyHeight: 64)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testZeroTranslationMapsAreIdentical() {
        let sharp = raster(checker: CGRect(x: 8, y: 8, width: 48, height: 48))
        let control = ProductCameraBracketAnalyzer.tileMap(raster: sharp, grid: 8)
        let registered = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: sharp,
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        XCTAssertFalse(registered.cancelled)
        XCTAssertEqual(registered.scores.count, control.count)
        for i in control.indices {
            XCTAssertEqual(registered.scores[i], control[i], accuracy: 1e-6, "cell \(i)")
        }
        let mask = [Bool](repeating: true, count: 64)
        let controlMap = ProductCameraFocusMapBuilder.build(
            planeScores: [control, control],
            bestSingleIndex: 0,
            productMask: mask
        )
        let registeredMap = ProductCameraFocusMapBuilder.build(
            planeScores: [registered.scores, registered.scores],
            bestSingleIndex: 0,
            productMask: mask
        )
        XCTAssertEqual(controlMap.planeIndex, registeredMap.planeIndex)
    }

    func testTranslatedSharpFeatureControlMissesRegisteredFinds() {
        let maps = translatedFeatureMaps(dx: 24, dy: 0)
        XCTAssertEqual(maps.control.planeIndex[maps.home], 0)
        XCTAssertEqual(maps.registered.planeIndex[maps.home], 1)
    }

    func testTransformSignCorrectness() {
        let transform = ProductCameraFusionTransform.proxyTranslation(8, -4, proxyWidth: 64, proxyHeight: 64)
        let sample = ProductCameraFusionRegisteredFocusMap.sampleAlternate(
            referenceX: 20,
            referenceY: 12,
            transform: transform,
            rasterWidth: 64,
            rasterHeight: 64
        )
        XCTAssertEqual(sample?.0, 12)
        XCTAssertEqual(sample?.1, 16)
        XCTAssertEqual(ProductCameraFusionRegisteredFocusMap.equation, "candidatePx = referencePx - translation")
    }

    func testProxyWorkingScaleUsesProxyTranslationForScoring() {
        var transform = ProductCameraFusionTransform.proxyTranslation(
            3, 1, proxyWidth: 512, proxyHeight: 512
        )
        transform.resolveWorking(width: 3072, height: 3072)
        XCTAssertEqual(transform.translationWorkingX, 18, accuracy: 0.001)
        XCTAssertEqual(transform.translationWorkingY, 6, accuracy: 0.001)
        let sample = ProductCameraFusionRegisteredFocusMap.sampleAlternate(
            referenceX: 100,
            referenceY: 50,
            transform: transform,
            rasterWidth: 512,
            rasterHeight: 512
        )
        XCTAssertEqual(sample?.0, 97)
        XCTAssertEqual(sample?.1, 49)
    }

    func testPositiveXTranslation() {
        let maps = translatedFeatureMaps(dx: 16, dy: 0)
        XCTAssertEqual(maps.registered.planeIndex[maps.home], 1)
        let wrong = translatedFeatureMaps(dx: -16, dy: 0, scoreTranslation: 16)
        XCTAssertEqual(wrong.registered.planeIndex[wrong.home], 0)
    }

    func testNegativeXTranslation() {
        let maps = translatedFeatureMaps(dx: -16, dy: 0)
        XCTAssertEqual(maps.registered.planeIndex[maps.home], 1)
        let wrong = translatedFeatureMaps(dx: 16, dy: 0, scoreTranslation: -16)
        XCTAssertEqual(wrong.registered.planeIndex[wrong.home], 0)
    }

    func testPositiveYTranslation() {
        let maps = translatedFeatureMaps(dx: 0, dy: 16)
        XCTAssertEqual(maps.registered.planeIndex[maps.home], 1)
        let wrong = translatedFeatureMaps(dx: 0, dy: -16, scoreTranslationY: 16)
        XCTAssertEqual(wrong.registered.planeIndex[wrong.home], 0)
    }

    func testNegativeYTranslation() {
        let maps = translatedFeatureMaps(dx: 0, dy: -16)
        XCTAssertEqual(maps.registered.planeIndex[maps.home], 1)
        let wrong = translatedFeatureMaps(dx: 0, dy: 16, scoreTranslationY: -16)
        XCTAssertEqual(wrong.registered.planeIndex[wrong.home], 0)
    }

    func testOutOfBoundsRegionsCannotWin() {
        let blur = raster(checker: nil)
        let sharp = raster(checker: CGRect(x: 0, y: 0, width: 64, height: 64))
        let control = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: sharp, grid: 8)
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        let scored = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: sharp,
            transform: .proxyTranslation(80, 0, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        XCTAssertTrue(scored.scores.allSatisfy { $0 == ProductCameraFusionRegisteredFocusMap.invalidScore })
        let registered = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                scored.scores
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(control.planeIndex.contains(1))
        XCTAssertTrue(registered.planeIndex.allSatisfy { $0 == 0 })
    }

    func testSameEpsilonIslandPolicyPreserved() {
        var scores = [
            [Double](repeating: 0.20, count: 64),
            [Double](repeating: 0.20, count: 64)
        ]
        scores[1][10] = 0.50
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertFalse(map.planeIndex.contains(1))
        XCTAssertEqual(ProductCameraFusionPolicy.current.weakAdvantageEpsilon, 0.040)
        XCTAssertEqual(ProductCameraFusionPolicy.current.minIslandCellsProduct, 2)
    }

    func testSameBaselinePreferencePreserved() {
        let scores = [
            [Double](repeating: 0.40, count: 64),
            [Double](repeating: 0.40, count: 64)
        ]
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(map.planeIndex.allSatisfy { $0 == 0 })
    }

    func testSameCandidateOrderingPreserved() {
        var scores = [
            [Double](repeating: 0.20, count: 64),
            [Double](repeating: 0.80, count: 64),
            [Double](repeating: 0.80, count: 64)
        ]
        for i in 0..<64 { scores[2][i] = 0.90 }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(map.planeIndex.contains(2))
        XCTAssertFalse(map.planeIndex.contains(1))
    }

    func testRegisteredScoringCanRecoverFartherPlaneOwnership() {
        let blur = raster(checker: nil)
        let nearer = raster(checker: CGRect(x: 8, y: 40, width: 16, height: 16))
        let farther = raster(checker: CGRect(x: 32, y: 8, width: 16, height: 16))
        let control = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: nearer, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8)
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        let registeredFarther = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: farther,
            transform: .proxyTranslation(-24, 0, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        let registered = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: nearer, grid: 8),
                registeredFarther.scores
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(control.planeIndex.contains(1))
        XCTAssertFalse(control.planeIndex.contains(2))
        XCTAssertTrue(registered.planeIndex.contains(2))
        let report = ProductCameraFusionRegisteredFocusMap.compare(
            control: control,
            registered: registered,
            controlScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: nearer, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8)
            ],
            registeredScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: nearer, grid: 8),
                registeredFarther.scores
            ],
            registeredCoverage: [
                [Double](repeating: 1, count: 64),
                [Double](repeating: 1, count: 64),
                registeredFarther.validFraction
            ],
            frames: [
                dummyFrame(role: .baseline, class: .baseline),
                dummyFrame(role: .nearerFocusPlane, class: .usefulComplement, reasons: ["contiguousProductGain=5"]),
                dummyFrame(role: .fartherFocusPlane, class: .usefulComplement, reasons: ["contiguousProductGain=9"])
            ],
            timings: .zero
        )
        XCTAssertTrue(report.fartherPlaneRecovered)
        XCTAssertGreaterThan(report.planes[2].registeredSubjectPercent, 0)
        XCTAssertEqual(report.planes[2].controlSubjectPercent, 0)
    }

    func testRegisteredScoringCanRemainZeroWhenNoAlignedGainExists() {
        let blur = raster(checker: nil)
        let scored = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: blur,
            transform: .proxyTranslation(8, 0, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: blur, grid: 8),
                scored.scores
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(map.planeIndex.allSatisfy { $0 == 0 })
    }

    func testControlCandidateQualityUnchangedFromCurrentImplementation() throws {
        let seeded = try seedEnginePair()
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.40, y: 0.35),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        if let control = analysis.focusMapAB?.controlQuality, let quality = analysis.quality {
            XCTAssertEqual(control.qualityClass, quality.qualityClass.rawValue)
            XCTAssertEqual(control.decisionReason, quality.decisionReason)
            XCTAssertEqual(control.improvedTiles, quality.tiles.improvedCount)
            XCTAssertEqual(control.worsenedTiles, quality.tiles.worsenedCount)
        }
        XCTAssertEqual(analysis.resultOfRecord, result.candidateAccepted ? "fused" : "bestSingle")
    }

    func testABDiagnosticsDoNotAlterResultOfRecord() throws {
        let seeded = try seedEnginePair()
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.40, y: 0.35),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNotNil(
            analysis.focusMapAB,
            "class=\(analysis.classification.rawValue) reason=\(analysis.fallbackReason ?? "nil")"
        )
        XCTAssertEqual(analysis.focusMapAB?.resultOfRecordUnchanged, true)
        XCTAssertEqual(analysis.resultOfRecord, result.candidateAccepted ? "fused" : "bestSingle")
        if analysis.focusMapAB?.verdict == .registeredMapClearlyBetter {
            XCTAssertNotEqual(analysis.quality?.qualityClass, .fusionAccepted)
        }
    }

    func testCancellationDuringExperimentalMap() {
        let sharp = raster(checker: CGRect(x: 8, y: 8, width: 48, height: 48))
        let scored = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: sharp,
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            grid: 8,
            shouldContinue: { false }
        )
        XCTAssertTrue(scored.cancelled)
        XCTAssertTrue(scored.scores.isEmpty)
    }

    func testBoundedDiagnosticMemoryLifetime() {
        let sharp = raster(checker: CGRect(x: 8, y: 8, width: 48, height: 48))
        _ = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: sharp,
            transform: .proxyTranslation(6, 2, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        XCTAssertLessThan(ProductCameraFusionRegisteredFocusMap.testingLastAllocatedBytes, 64 * 64 * 4)
        ProductCameraFusionRegisteredFocusMap.resetTestingHooks()
        XCTAssertEqual(ProductCameraFusionRegisteredFocusMap.testingLastAllocatedBytes, 0)
    }

    func testOptimizedMatchesReferenceZeroTranslation() {
        assertOptimizedMatchesReference(dx: 0, dy: 0)
    }

    func testOptimizedMatchesReferencePositiveX() {
        assertOptimizedMatchesReference(dx: 8, dy: 0)
    }

    func testOptimizedMatchesReferenceNegativeX() {
        assertOptimizedMatchesReference(dx: -8, dy: 0)
    }

    func testOptimizedMatchesReferencePositiveY() {
        assertOptimizedMatchesReference(dx: 0, dy: 8)
    }

    func testOptimizedMatchesReferenceNegativeY() {
        assertOptimizedMatchesReference(dx: 0, dy: -8)
    }

    func testOptimizedMatchesReferenceDiagonal() {
        assertOptimizedMatchesReference(dx: -3, dy: -2)
    }

    func testOptimizedMatchesReferenceFractionalTranslation() {
        let sharp = raster(checker: CGRect(x: 8, y: 8, width: 48, height: 48))
        let transform = ProductCameraFusionTransform.proxyTranslation(
            2.5, -1.25, proxyWidth: 64, proxyHeight: 64
        )
        assertScoreEquivalence(raster: sharp, transform: transform, grid: 8)
    }

    func testOOBValidFractionNearThreshold() {
        let sharp = raster(checker: CGRect(x: 0, y: 0, width: 64, height: 64), width: 64, height: 64)
        let justBelow = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: sharp,
            transform: .proxyTranslation(8, 0, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        let edge = justBelow.validFraction[0]
        XCTAssertLessThan(edge, ProductCameraFusionRegisteredFocusMap.minimumValidFraction)
        XCTAssertEqual(justBelow.scores[0], ProductCameraFusionRegisteredFocusMap.invalidScore)
        let reference = ProductCameraFusionRegisteredFocusMap.tileMapReference(
            raster: sharp,
            transform: .proxyTranslation(8, 0, proxyWidth: 64, proxyHeight: 64),
            grid: 8
        )
        XCTAssertEqual(justBelow.scores[0], reference.scores[0])
        XCTAssertEqual(justBelow.validFraction[0], reference.validFraction[0], accuracy: 1e-9)
    }

    func testEpsilonBoundaryNear0040() {
        var scores = [
            [Double](repeating: 0.20, count: 64),
            [Double](repeating: 0.20, count: 64)
        ]
        for i in 0..<8 { scores[1][i] = 0.20 + 0.040 }
        let tie = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertFalse(tie.planeIndex.contains(1))
        for i in 0..<8 { scores[1][i] = 0.20 + 0.041 }
        let win = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(win.planeIndex.contains(1))
    }

    func testIslandCullBoundaryUnchanged() {
        var scores = [
            [Double](repeating: 0.20, count: 64),
            [Double](repeating: 0.20, count: 64)
        ]
        scores[1][10] = 0.80
        let culled = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(culled.planeIndex.allSatisfy { $0 == 0 })
        scores[1][10] = 0.80
        scores[1][11] = 0.80
        let kept = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(kept.planeIndex.contains(1))
    }

    func testOwnershipAndContributionEquivalence() {
        let baseline = raster(checker: nil)
        let alternate = raster(checker: CGRect(x: 8, y: 16, width: 24, height: 24))
        let transform = ProductCameraFusionTransform.proxyTranslation(
            -3, -2, proxyWidth: 64, proxyHeight: 64
        )
        let optimized = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: alternate, transform: transform, grid: 8
        )
        let reference = ProductCameraFusionRegisteredFocusMap.tileMapReference(
            raster: alternate, transform: transform, grid: 8
        )
        let mask = [Bool](repeating: true, count: 64)
        let optimizedMap = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: baseline, grid: 8),
                optimized.scores
            ],
            bestSingleIndex: 0,
            productMask: mask
        )
        let referenceMap = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: baseline, grid: 8),
                reference.scores
            ],
            bestSingleIndex: 0,
            productMask: mask
        )
        XCTAssertEqual(optimizedMap.planeIndex, referenceMap.planeIndex)
        XCTAssertEqual(
            ProductCameraFocusMapBuilder.contributedSubjectPercent(map: optimizedMap),
            ProductCameraFocusMapBuilder.contributedSubjectPercent(map: referenceMap)
        )
    }

    func testPhysicalSize384x512FixtureStaysBounded() {
        let width = 384
        let height = 512
        let grid = 32
        let baseline = raster(checker: CGRect(x: 140, y: 180, width: 80, height: 100), width: width, height: height)
        let nearer = raster(checker: CGRect(x: 148, y: 188, width: 80, height: 100), width: width, height: height)
        let farther = raster(checker: CGRect(x: 160, y: 196, width: 80, height: 100), width: width, height: height)
        let optional = raster(checker: CGRect(x: 172, y: 204, width: 80, height: 100), width: width, height: height)
        var product = [Bool](repeating: false, count: grid * grid)
        for row in 10..<22 {
            for col in 10..<22 { product[row * grid + col] = true }
        }
        let coverage = Double(product.filter { $0 }.count) / Double(grid * grid)
        XCTAssertGreaterThan(coverage, 0.05)
        XCTAssertLessThan(coverage, 0.20)
        let started = ProcessInfo.processInfo.systemUptime
        var registeredMs = 0
        for (raster, tx, ty, role) in [
            (nearer, -1.0, -1.0, "nearer"),
            (farther, -3.0, -2.0, "farther"),
            (optional, -5.0, -3.0, "optionalFarther")
        ] as [(CaptureSharpnessKernel.Raster, Double, Double, String)] {
            let scored = ProductCameraFusionRegisteredFocusMap.tileMap(
                raster: raster,
                transform: .proxyTranslation(tx, ty, proxyWidth: width, proxyHeight: height),
                grid: grid,
                productMask: product
            )
            registeredMs += scored.stats.durationMs
            XCTAssertFalse(scored.cancelled)
            XCTAssertEqual(scored.scores.count, grid * grid)
            XCTAssertTrue(scored.stats.usedIntegerFastPath, role)
            XCTAssertLessThan(scored.stats.durationMs, 2_000, "\(role) \(scored.stats.durationMs)ms")
        }
        _ = ProductCameraBracketAnalyzer.tileMap(raster: baseline, grid: grid)
        let totalMs = Int(((ProcessInfo.processInfo.systemUptime - started) * 1000).rounded())
        XCTAssertLessThan(registeredMs, 4_000)
        XCTAssertLessThan(totalMs, 6_000)
        print("Gate3B5a physical-size fixture registeredMapMs=\(registeredMs) totalMs=\(totalMs)")
    }

    // MARK: - Fixtures

    private func translatedFeatureMaps(
        dx: Int,
        dy: Int,
        scoreTranslation: Double? = nil,
        scoreTranslationY: Double? = nil
    ) -> (control: ProductCameraFocusMap, registered: ProductCameraFocusMap, home: Int) {
        let feature = CGRect(x: 24, y: 24, width: 16, height: 16)
        let home = 3 * 8 + 3
        let baseline = raster(checker: nil)
        let shifted = CGRect(
            x: feature.minX - CGFloat(dx),
            y: feature.minY - CGFloat(dy),
            width: feature.width,
            height: feature.height
        )
        let alternate = raster(checker: shifted)
        let control = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: baseline, grid: 8),
                ProductCameraBracketAnalyzer.tileMap(raster: alternate, grid: 8)
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        let transform = ProductCameraFusionTransform.proxyTranslation(
            scoreTranslation ?? Double(dx),
            scoreTranslationY ?? Double(dy),
            proxyWidth: 64,
            proxyHeight: 64
        )
        let registeredScores = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: alternate,
            transform: transform,
            grid: 8
        )
        let registered = ProductCameraFocusMapBuilder.build(
            planeScores: [
                ProductCameraBracketAnalyzer.tileMap(raster: baseline, grid: 8),
                registeredScores.scores
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        return (control, registered, home)
    }

    private func assertOptimizedMatchesReference(dx: Double, dy: Double) {
        let sharp = raster(checker: CGRect(x: 8, y: 8, width: 48, height: 48))
        let transform = ProductCameraFusionTransform.proxyTranslation(
            dx, dy, proxyWidth: 64, proxyHeight: 64
        )
        assertScoreEquivalence(raster: sharp, transform: transform, grid: 8)
    }

    private func assertScoreEquivalence(
        raster: CaptureSharpnessKernel.Raster,
        transform: ProductCameraFusionTransform,
        grid: Int
    ) {
        let optimized = ProductCameraFusionRegisteredFocusMap.tileMap(
            raster: raster, transform: transform, grid: grid
        )
        let reference = ProductCameraFusionRegisteredFocusMap.tileMapReference(
            raster: raster, transform: transform, grid: grid
        )
        XCTAssertEqual(optimized.cancelled, reference.cancelled)
        XCTAssertEqual(optimized.scores.count, reference.scores.count)
        for i in reference.scores.indices {
            XCTAssertEqual(optimized.scores[i], reference.scores[i], accuracy: 1e-6, "score cell \(i)")
            XCTAssertEqual(
                optimized.validFraction[i],
                reference.validFraction[i],
                accuracy: 1e-9,
                "coverage cell \(i)"
            )
        }
    }

    private func raster(checker: CGRect?, width: Int = 64, height: Int = 64) -> CaptureSharpnessKernel.Raster {
        var luma = [Double](repeating: 0.42, count: width * height)
        if let checker {
            let x0 = max(0, Int(checker.minX.rounded()))
            let y0 = max(0, Int(checker.minY.rounded()))
            let x1 = min(width, Int(checker.maxX.rounded()))
            let y1 = min(height, Int(checker.maxY.rounded()))
            for y in y0..<y1 {
                for x in x0..<x1 {
                    luma[y * width + x] = ((x + y) % 2 == 0) ? 0.04 : 0.96
                }
            }
        }
        return CaptureSharpnessKernel.Raster(
            originalPixelWidth: width,
            originalPixelHeight: height,
            width: width,
            height: height,
            luminance: luma
        )
    }

    private func dummyFrame(
        role: ProductCameraBracketRole,
        class classification: ProductCameraBracketClassification,
        reasons: [String] = []
    ) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: UUID(),
            role: role,
            requestedLensPosition: 0.4,
            actualLensPosition: 0.4,
            settleResult: "settled",
            settleElapsedMs: 1,
            settleStableMs: 1,
            focusLockElapsedMs: 1,
            exposure: ProductCameraBracketExposureSample(
                iso: 64,
                exposureDurationSeconds: 0.01,
                exposureBias: 0,
                whiteBalanceRed: 1,
                whiteBalanceGreen: 1,
                whiteBalanceBlue: 1,
                exposureMode: "locked",
                whiteBalanceMode: "locked"
            ),
            encodedPixelWidth: 64,
            encodedPixelHeight: 64,
            encodedByteSize: 1,
            sha256: "test",
            fileName: role.fileName,
            metrics: nil,
            motion: nil,
            classification: classification,
            classificationReasons: reasons
        )
    }

    private func seedEnginePair() throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let best = try XCTUnwrap(
            ProductCameraBracketFixture.complementaryJPEG(
                region: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
                width: 96,
                height: 72
            )
        )
        let complement = try XCTUnwrap(
            ProductCameraBracketFixture.complementaryJPEG(
                region: CGRect(x: 0.45, y: 0.20, width: 0.40, height: 0.60),
                width: 96,
                height: 72
            )
        )
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), best),
            (.nearerFocusPlane, .usefulComplement, 0.34, complement)
        ] as [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data)] {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            let info = ProductCameraFoundationImageIO.encodedInfo(from: data)
            frames.append(
                ProductCameraBracketFrameRecord(
                    captureID: UUID(),
                    role: role,
                    requestedLensPosition: lens,
                    actualLensPosition: lens,
                    settleResult: "settled",
                    settleElapsedMs: 1,
                    settleStableMs: 1,
                    focusLockElapsedMs: 1,
                    exposure: ProductCameraBracketExposureSample(
                        iso: 64,
                        exposureDurationSeconds: 0.01,
                        exposureBias: 0,
                        whiteBalanceRed: 1,
                        whiteBalanceGreen: 1,
                        whiteBalanceBlue: 1,
                        exposureMode: "locked",
                        whiteBalanceMode: "locked"
                    ),
                    encodedPixelWidth: info?.pixelWidth ?? 96,
                    encodedPixelHeight: info?.pixelHeight ?? 72,
                    encodedByteSize: data.count,
                    sha256: "test",
                    fileName: role.fileName,
                    metrics: nil,
                    motion: nil,
                    classification: classification,
                    classificationReasons: classification == .usefulComplement
                        ? ["contiguousProductGain=5"] : []
                )
            )
        }
        try ProductCameraAdaptiveBracketStore.writeAnalysis(
            ProductCameraBracketAnalysisDocument(
                schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
                policyVersion: 1,
                planningPolicyVersion: 2,
                sequenceID: id,
                deviceIdentifier: "test",
                deviceType: "builtInWideAngleCamera",
                baselineSource: .auto,
                baselinePosition: 0.4,
                focusPoint: "0.40,0.35",
                plannedPositions: frames.map(\.requestedLensPosition),
                actualPositions: frames.map(\.actualLensPosition),
                frames: frames,
                bestSingleCaptureID: frames[0].captureID,
                bestSingleReason: "validBaseline",
                beginResidentMB: 200,
                peakResidentMB: 210,
                preCleanupResidentMB: 210,
                postCleanupResidentMB: 205,
                endingResidentMB: 205,
                residentDeltaFromBeginMB: 10,
                userVisibleDurationMs: 4000,
                diagnosticCompletionDurationMs: 200,
                totalDurationMs: 4200,
                cancellationReason: nil,
                fallbackReason: nil,
                completed: true
            )
        )
        return (id, frames)
    }
}

private extension ProductCameraFusionFocusMapABTimings {
    static let zero = ProductCameraFusionFocusMapABTimings(
        controlMapMs: 0,
        registeredMapMs: 0,
        controlRenderMs: 0,
        registeredRenderMs: 0,
        controlQualityMs: 0,
        registeredQualityMs: 0,
        totalMs: 0
    )
}
#endif
