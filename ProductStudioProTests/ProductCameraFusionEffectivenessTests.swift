#if DEBUG
import CoreGraphics
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionEffectivenessTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEffectiveness.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.10, y: 0.10, width: 0.80, height: 0.80),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 64, proxyHeight: 64)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEffectiveness.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testAlternateSourceSurvivesRegistration() throws {
        let best = try buffer(checker: false)
        let sharp = try buffer(checker: true)
        let frames = try frames(best: best, alternate: sharp, gain: 0.20)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = sharp
        let scores = planeScores(alternateGain: 0.20)
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: .identity(proxyWidth: 64, proxyHeight: 64)],
            focusMap: map,
            planeScores: scores,
            bestPixels: best.pixels,
            fusedPixels: sharp.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertGreaterThan(report.regions.first?.sourceGainPercent ?? 0, 5)
        XCTAssertGreaterThan(report.regions.first?.registeredGainPercent ?? -1, 0)
        XCTAssertLessThan(abs((report.regions.first?.resampleLossPercent ?? 99)), 25)
    }

    func testSourceGainLostDuringResampling() throws {
        let best = try buffer(checker: false)
        let sharp = try buffer(checker: true)
        let frames = try frames(best: best, alternate: sharp, gain: 0.25)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = sharp
        var blurred = sharp
        blurred.pixels = boxBlur(sharp.pixels, width: 64, height: 64, radius: 4)
        ProductCameraFusionEffectiveness.testingRegisteredImages[frames[1].captureID] = blurred
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: .identity(proxyWidth: 64, proxyHeight: 64)],
            focusMap: allBaselineMap(),
            planeScores: planeScores(alternateGain: 0.02),
            bestPixels: best.pixels,
            fusedPixels: best.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertFalse(report.regions.isEmpty)
        XCTAssertGreaterThan(report.regions.map(\.resampleLossPercent).max() ?? 0, 0)
    }

    func testAlternateWinsFocusMap() {
        let scores = planeScores(alternateGain: 0.20)
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        XCTAssertTrue(map.planeIndex.contains(1))
        XCTAssertGreaterThan(ProductCameraFocusMapBuilder.contributedSubjectPercent(map: map)[1], 0)
    }

    func testAlternateLosesFocusMapDespiteAdaptiveComplement() {
        let scores = planeScores(alternateGain: 0.02)
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        XCTAssertFalse(map.planeIndex.contains(1))
        let reason = ProductCameraFusionEffectiveness.zeroContributionReason(
            tilesWon: 0,
            strongestLosingMargin: 0.02,
            policy: .current
        )
        XCTAssertEqual(reason, "lostAtFineGridDespiteAdaptiveComplement")
    }

    func testBaselineTiePreference() {
        let scores = planeScores(alternateGain: 0)
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        XCTAssertTrue(map.planeIndex.allSatisfy { $0 == 0 })
        let audit = ProductCameraFusionEffectiveness.auditBaselineBias(
            planeScores: scores,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        XCTAssertEqual(audit.productionAlternateCells, 0)
        XCTAssertEqual(audit.alternateCellsWithoutEpsilon, 0)
    }

    func testHardReplacementImprovesButFeatherRegresses() throws {
        let best = try buffer(checker: false)
        let sharp = try buffer(checker: true)
        var fused = best
        for i in stride(from: 0, to: fused.pixels.count, by: 4) {
            fused.pixels[i] = UInt8((Int(best.pixels[i]) * 3 + Int(sharp.pixels[i])) / 4)
            fused.pixels[i + 1] = UInt8((Int(best.pixels[i + 1]) * 3 + Int(sharp.pixels[i + 1])) / 4)
            fused.pixels[i + 2] = UInt8((Int(best.pixels[i + 2]) * 3 + Int(sharp.pixels[i + 2])) / 4)
        }
        let frames = try frames(best: best, alternate: sharp, gain: 0.20)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = sharp
        var scores = planeScores(alternateGain: 0.20)
        scores[1][0] = 0.80
        scores[0][0] = 0.20
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: .identity(proxyWidth: 64, proxyHeight: 64)],
            focusMap: map,
            planeScores: scores,
            bestPixels: best.pixels,
            fusedPixels: fused.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertFalse(report.regions.isEmpty)
        if let region = report.regions.first {
            XCTAssertGreaterThan(region.hardReplaceSharpness, region.bestFinalSharpness - 0.01)
        }
    }

    func testFeatherBlendPreservesGain() throws {
        let best = try buffer(checker: false)
        let sharp = try buffer(checker: true)
        let frames = try frames(best: best, alternate: sharp, gain: 0.25)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = sharp
        let scores = planeScores(alternateGain: 0.25)
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: .identity(proxyWidth: 64, proxyHeight: 64)],
            focusMap: map,
            planeScores: scores,
            bestPixels: best.pixels,
            fusedPixels: sharp.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertGreaterThan(report.regions.first?.finalGainPercent ?? -1, 0)
    }

    func testZeroContributionPlaneExplanation() {
        let reason = ProductCameraFusionEffectiveness.zeroContributionReason(
            tilesWon: 0,
            strongestLosingMargin: 0,
            policy: .current
        )
        XCTAssertEqual(reason, "baselineTieOrBelowEpsilon")
    }

    func testMultiplePlanesOwnDistinctSubjectRegions() {
        var scores = [
            [Double](repeating: 0.20, count: 64),
            [Double](repeating: 0.10, count: 64),
            [Double](repeating: 0.10, count: 64)
        ]
        for i in 0..<32 { scores[1][i] = 0.80 }
        for i in 32..<64 { scores[2][i] = 0.80 }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: scores,
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64),
            policy: .current
        )
        XCTAssertTrue(map.planeIndex.contains(1))
        XCTAssertTrue(map.planeIndex.contains(2))
        let owned = ProductCameraFocusMapBuilder.contributedSubjectPercent(map: map)
        XCTAssertGreaterThan(owned[1], 20)
        XCTAssertGreaterThan(owned[2], 20)
    }

    func testCanonicalCropAlignmentRemainsCorrect() throws {
        let best = try buffer(checker: true)
        let frames = try frames(best: best, alternate: best, gain: 0)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = best
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [:],
            focusMap: allBaselineMap(),
            planeScores: planeScores(alternateGain: 0),
            bestPixels: best.pixels,
            fusedPixels: best.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertEqual(report.regions.first?.space, ProductCameraFusionWorkingSpace.name)
        XCTAssertGreaterThan(report.regions.first?.width ?? 0, 0)
    }

    func testEffectivenessDoesNotChangeResultOfRecord() throws {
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
        XCTAssertEqual(analysis.effectiveness?.resultOfRecordUnchanged, true)
        XCTAssertEqual(analysis.resultOfRecord, result.candidateAccepted ? "fused" : "bestSingle")
        XCTAssertNotEqual(analysis.quality?.qualityClass, nil)
    }

    func testQualityClassificationsRemainUnchanged() throws {
        let best = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(
            from: ProductCameraBracketFixture.complementaryJPEG(
                region: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
                width: 64,
                height: 64
            ),
            maxLongEdge: 64
        ))
        let fused = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(
            from: ProductCameraBracketFixture.complementaryJPEG(
                region: CGRect(x: 0.18, y: 0.18, width: 0.28, height: 0.64),
                width: 64,
                height: 64
            ),
            maxLongEdge: 64
        ))
        var map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int]((0..<64).map { $0 % 8 < 4 ? 0 : 1 }),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        map.attachSubjectMask(
            ProductCameraFusionSubjectMask.rectMask(
                normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
                width: 64,
                height: 64
            )
        )
        let report = ProductCameraFusionQualityEvaluator.evaluate(
            fused: fused,
            bestSingle: best,
            map: map,
            transforms: [:],
            frames: [],
            bestSingleCaptureID: nil,
            validation: nil,
            workingWidth: 64,
            workingHeight: 64
        ).report
        XCTAssertFalse(report.diagnosticFailed)
        XCTAssertNotEqual(report.qualityClass, .fusionAccepted)
    }

    func testCancellationDuringEffectiveness() throws {
        let best = try buffer(checker: false)
        let frames = try frames(best: best, alternate: best, gain: 0)
        let report = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [:],
            focusMap: allBaselineMap(),
            planeScores: planeScores(alternateGain: 0),
            bestPixels: best.pixels,
            fusedPixels: best.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256,
            shouldContinue: { false }
        )
        XCTAssertTrue(report.cancelled)
        XCTAssertTrue(report.resultOfRecordUnchanged)
        XCTAssertTrue(report.regions.isEmpty)
    }

    func testBoundedDiagnosticMemoryLifetime() throws {
        let best = try buffer(checker: false)
        let sharp = try buffer(checker: true)
        let frames = try frames(best: best, alternate: sharp, gain: 0.20)
        ProductCameraFusionEffectiveness.testingSourceImages[frames[1].captureID] = sharp
        _ = ProductCameraFusionEffectiveness.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: .identity(proxyWidth: 64, proxyHeight: 64)],
            focusMap: allBaselineMap(),
            planeScores: planeScores(alternateGain: 0.20),
            bestPixels: best.pixels,
            fusedPixels: sharp.pixels,
            width: 64,
            height: 64,
            bytesPerRow: 256
        )
        XCTAssertLessThan(ProductCameraFusionEffectiveness.testingLastAllocatedBytes, 2_000_000)
        ProductCameraFusionEffectiveness.resetTestingHooks()
        XCTAssertTrue(ProductCameraFusionEffectiveness.testingSourceImages.isEmpty)
    }

    private func buffer(checker: Bool) throws -> CanonicalFusionWorkingImage {
        let width = 64
        let height = 64
        var pixels = [UInt8](repeating: 90, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = (y * width + x) * 4
                let value: UInt8
                if checker {
                    value = ((x / 2) + (y / 2)) % 2 == 0 ? 20 : 235
                } else {
                    value = 120
                }
                pixels[i] = value
                pixels[i + 1] = value
                pixels[i + 2] = value
                pixels[i + 3] = 255
            }
        }
        return CanonicalFusionWorkingImage(
            width: width,
            height: height,
            bytesPerRow: width * 4,
            pixels: pixels,
            sourceEXIFOrientation: .up,
            sourceEncodedWidth: width,
            sourceEncodedHeight: height
        )
    }

    private func boxBlur(_ pixels: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
        var out = pixels
        let r = max(1, radius)
        for y in 0..<height {
            for x in 0..<width {
                var sum = 0
                var count = 0
                for dy in -r...r {
                    for dx in -r...r {
                        let sx = min(width - 1, max(0, x + dx))
                        let sy = min(height - 1, max(0, y + dy))
                        sum += Int(pixels[(sy * width + sx) * 4])
                        count += 1
                    }
                }
                let value = UInt8(sum / max(count, 1))
                let i = (y * width + x) * 4
                out[i] = value
                out[i + 1] = value
                out[i + 2] = value
                out[i + 3] = 255
            }
        }
        return out
    }

    private func translate(_ pixels: [UInt8], width: Int, height: Int, dx: Int, dy: Int) -> [UInt8] {
        var out = [UInt8](repeating: 90, count: pixels.count)
        for y in 0..<height {
            for x in 0..<width {
                let sx = min(width - 1, max(0, x - dx))
                let sy = min(height - 1, max(0, y - dy))
                let si = (sy * width + sx) * 4
                let di = (y * width + x) * 4
                out[di] = pixels[si]
                out[di + 1] = pixels[si + 1]
                out[di + 2] = pixels[si + 2]
                out[di + 3] = 255
            }
        }
        return out
    }

    private func frames(
        best: CanonicalFusionWorkingImage,
        alternate: CanonicalFusionWorkingImage,
        gain: Double
    ) throws -> [ProductCameraBracketFrameRecord] {
        let baselineMap = [Double](repeating: 0.20, count: 64)
        var altMap = [Double](repeating: 0.20, count: 64)
        for i in 0..<16 { altMap[i] = 0.20 + gain }
        return [
            frame(role: .baseline, class: .baseline, tiles: baselineMap, image: best),
            frame(
                role: .nearerFocusPlane,
                class: .usefulComplement,
                tiles: altMap,
                image: alternate,
                reasons: ["contiguousProductGain=5"]
            )
        ]
    }

    private func frame(
        role: ProductCameraBracketRole,
        class classification: ProductCameraBracketClassification,
        tiles: [Double],
        image: CanonicalFusionWorkingImage,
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
            encodedPixelWidth: image.width,
            encodedPixelHeight: image.height,
            encodedByteSize: image.pixels.count,
            sha256: "test",
            fileName: role.fileName,
            metrics: ProductCameraBracketFrameMetrics(
                fullFrameSharpness: 0.3,
                centerSharpness: 0.3,
                tileMedian: 0.3,
                tileMin: 0.1,
                tileMax: 0.8,
                tileMap: tiles,
                tileGrid: 8,
                productRegionScore: 0.3,
                edgeDetailCoverage: 0.4,
                saturationClipPercent: 0,
                extremelyDarkPercent: 0,
                globalDefocusScore: 0.2,
                analyzedWidth: 64,
                analyzedHeight: 64,
                proxyWidth: 64,
                proxyHeight: 64,
                analysisMs: 1
            ),
            motion: nil,
            classification: classification,
            classificationReasons: reasons
        )
    }

    private func planeScores(alternateGain: Double) -> [[Double]] {
        var baseline = [Double](repeating: 0.20, count: 64)
        var alternate = [Double](repeating: 0.20, count: 64)
        for i in 0..<16 {
            baseline[i] = 0.20
            alternate[i] = 0.20 + alternateGain
        }
        return [baseline, alternate]
    }

    private func allBaselineMap() -> ProductCameraFocusMap {
        ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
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
                    classificationReasons: classification == .usefulComplement ? ["contiguousProductGain=5"] : []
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
#endif
