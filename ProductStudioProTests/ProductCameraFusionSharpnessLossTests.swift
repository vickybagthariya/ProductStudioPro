#if DEBUG
import CoreGraphics
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionSharpnessLossTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.10, y: 0.10, width: 0.80, height: 0.80),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testProxyWinAlsoWinsAtWorkingScale() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyProxyWorking(proxyMargin: 0.080, workingMargin: 0.050),
            .proxyAndWorkingAgree
        )
        let report = analyze(
            best: blurBuffer(),
            alternate: checkerBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        XCTAssertFalse(report.cells.isEmpty)
        XCTAssertEqual(report.cells[0].agreement, .proxyAndWorkingAgree)
        XCTAssertGreaterThan(report.proxyWorking.workingWinPercent, 50)
    }

    func testProxyFalsePositive() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyProxyWorking(proxyMargin: 0.080, workingMargin: -0.040),
            .proxyFalsePositive
        )
        let report = analyze(
            best: checkerBuffer(),
            alternate: blurBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        XCTAssertEqual(report.cells[0].agreement, .proxyFalsePositive)
        XCTAssertGreaterThan(report.proxyWorking.falsePositivePercent, 50)
        XCTAssertEqual(report.dominantLossStage, .proxyMetricFalsePositive)
    }

    func testRegistrationDestroysRealSharpnessGain() {
        var transform = ProductCameraFusionTransform.identity(proxyWidth: 64, proxyHeight: 64)
        transform.translationProxyX = 40
        transform.translationProxyY = 0
        transform.translationWorkingX = 40
        transform.translationWorkingY = 0
        let localized = localizedChecker()
        let report = analyze(
            best: blurBuffer(),
            alternate: localized,
            transform: transform,
            proxyGain: 0.22
        )
        XCTAssertFalse(report.regions.isEmpty)
        let region = report.regions[0]
        XCTAssertGreaterThan(region.stages.source, region.stages.best + 0.010)
        XCTAssertLessThanOrEqual(region.stages.registered, region.stages.best + 0.005)
        XCTAssertTrue(
            region.dominantStage == .registrationResampleLoss
                || region.dominantStage == .registrationPrecisionLoss
        )
    }

    func testRegistrationPreservesGain() {
        let report = analyze(
            best: blurBuffer(),
            alternate: checkerBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        let region = report.regions[0]
        XCTAssertGreaterThan(region.stages.source, region.stages.best)
        XCTAssertGreaterThan(region.stages.registered, region.stages.best)
        XCTAssertGreaterThan(region.registrationLossPercent, -25)
    }

    func testHardReplacementPreservesGain() {
        let best = blurBuffer()
        let sharp = checkerBuffer()
        let map = ownedMap()
        let hard = ProductCameraFusionSharpnessLoss.hardReplacePixels(
            bestPixels: best.pixels,
            sourcePixels: sharp.pixels,
            plane: 1,
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            map: map,
            width: 64,
            height: 64,
            bytesPerRow: 256,
            sourceWidth: 64,
            sourceHeight: 64,
            sourceBytesPerRow: 256
        )
        let rect = CGRect(x: 0, y: 0, width: 16, height: 16)
        let bestScore = ProductCameraFusionSharpnessLoss.localSharpness(
            pixels: best.pixels, width: 64, height: 64, bytesPerRow: 256, rect: rect
        )
        let hardScore = ProductCameraFusionSharpnessLoss.localSharpness(
            pixels: hard, width: 64, height: 64, bytesPerRow: 256, rect: rect
        )
        XCTAssertGreaterThan(hardScore, bestScore)
    }

    func testHardReplacementRegresses() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyRegion(
                stages: stages(best: 0.08, source: 0.14, registered: 0.13, hard: 0.05, feathered: 0.05, encoded: 0.05),
                feather: feather(mean: 1, below25: 0),
                boundary: boundary()
            ),
            .hardReplacementRegression
        )
        let best = checkerBuffer()
        let blur = blurBuffer()
        let hard = ProductCameraFusionSharpnessLoss.hardReplacePixels(
            bestPixels: best.pixels,
            sourcePixels: blur.pixels,
            plane: 1,
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            map: fullyOwnedMap(),
            width: 64,
            height: 64,
            bytesPerRow: 256,
            sourceWidth: 64,
            sourceHeight: 64,
            sourceBytesPerRow: 256
        )
        let rect = CGRect(x: 8, y: 8, width: 48, height: 48)
        XCTAssertLessThan(
            ProductCameraFusionSharpnessLoss.localSharpness(
                pixels: hard, width: 64, height: 64, bytesPerRow: 256, rect: rect
            ),
            ProductCameraFusionSharpnessLoss.localSharpness(
                pixels: best.pixels, width: 64, height: 64, bytesPerRow: 256, rect: rect
            )
        )
    }

    func testFeatherBlendDestroysHardReplaceGain() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyRegion(
                stages: stages(best: 0.06, source: 0.14, registered: 0.13, hard: 0.13, feathered: 0.05, encoded: 0.05),
                feather: feather(mean: 0.28, below25: 40, mid: 30),
                boundary: boundary()
            ),
            .featherDilution
        )
    }

    func testFeatherBlendPreservesGain() {
        let classified = ProductCameraFusionSharpnessLoss.classifyRegion(
            stages: stages(best: 0.06, source: 0.14, registered: 0.13, hard: 0.13, feathered: 0.125, encoded: 0.124),
            feather: feather(mean: 0.92, below25: 2),
            boundary: boundary(interior: 0.13, featherEdge: 0.12, interiorCount: 40, featherCount: 4)
        )
        XCTAssertTrue(classified == .noMeaningfulLoss || classified == .mixed)
        let weights = ProductCameraFusionSharpnessLoss.featherWeights(
            map: ownedMap(),
            plane: 1,
            rect: CGRect(x: 2, y: 2, width: 12, height: 12),
            width: 64,
            height: 64
        )
        XCTAssertGreaterThan(weights.max, 0.75)
    }

    func testBoundaryOnlyRegression() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyRegion(
                stages: stages(best: 0.06, source: 0.14, registered: 0.13, hard: 0.13, feathered: 0.07, encoded: 0.07),
                feather: feather(mean: 0.70, below25: 10, mid: 10),
                boundary: boundary(interior: 0.13, featherEdge: 0.04, interiorCount: 30, featherCount: 18)
            ),
            .boundaryBlendRegression
        )
    }

    func testEncodeRoundTripUnchanged() {
        XCTAssertEqual(
            ProductCameraFusionSharpnessLoss.classifyRegion(
                stages: stages(best: 0.08, source: 0.12, registered: 0.12, hard: 0.12, feathered: 0.12, encoded: 0.05),
                feather: feather(mean: 0.9, below25: 0),
                boundary: boundary()
            ),
            .encodeLoss
        )
        let unchanged = ProductCameraFusionSharpnessLoss.classifyRegion(
            stages: stages(best: 0.08, source: 0.12, registered: 0.12, hard: 0.12, feathered: 0.12, encoded: 0.12),
            feather: feather(mean: 0.9, below25: 0),
            boundary: boundary()
        )
        XCTAssertNotEqual(unchanged, .encodeLoss)
        let report = analyze(
            best: checkerBuffer(),
            alternate: checkerBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        if let delta = report.encodeRoundtripDelta {
            XCTAssertLessThan(abs(delta), 0.08)
        }
    }

    func testLargeTranslationFixture() {
        var transform = ProductCameraFusionTransform.identity(proxyWidth: 64, proxyHeight: 64)
        transform.translationProxyX = 48
        transform.translationProxyY = -48
        transform.translationWorkingX = 48
        transform.translationWorkingY = -48
        transform.residualAfter = 2.4
        let report = analyze(
            best: blurBuffer(),
            alternate: localizedChecker(),
            transform: transform,
            proxyGain: 0.22
        )
        XCTAssertEqual(report.regions[0].translationWorkingX, 48, accuracy: 0.01)
        XCTAssertEqual(report.regions[0].translationWorkingY, -48, accuracy: 0.01)
        XCTAssertTrue(
            report.regions[0].dominantStage == .registrationPrecisionLoss
                || report.regions[0].dominantStage == .registrationResampleLoss
        )
    }

    func testResultOfRecordUnchanged() throws {
        let seeded = try seedComplementaryOnDisk()
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.schemaVersion, 11)
        XCTAssertEqual(analysis.resultOfRecord, result.candidateAccepted ? "fused" : "bestSingle")
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        let loss = try XCTUnwrap(analysis.sharpnessLossAnalysis)
        XCTAssertTrue(loss.resultOfRecordUnchanged)
        XCTAssertTrue(loss.effectivenessDeferred)
        XCTAssertEqual(analysis.effectiveness?.resultOfRecordUnchanged, true)
    }

    func testDiagnosticsTimeoutDoesNotAffectControl() throws {
        let seeded = try seedComplementaryOnDisk()
        var snapshot: ProductCameraFusionSharpnessLossReport?
        ProductCameraFusionEngine.testingHoldStage = .effectiveness
        ProductCameraFusionEngine.testingHold = {
            snapshot = ProductCameraFusionEngine.testingSnapshotSharpnessLoss()
            ProductCameraFusionEngine.completeDiagnosticsTimeoutIfNeeded(sequenceID: seeded.id)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.diagnosticsIncomplete, true)
        XCTAssertEqual(analysis.diagnosticsTimeoutReason, "diagnosticsTimeout")
        XCTAssertEqual(analysis.resultOfRecord, analysis.quality?.resultOfRecord)
        XCTAssertNotEqual(analysis.fallbackReason, "diagnosticsTimeout")
        let loss = try XCTUnwrap(analysis.sharpnessLossAnalysis)
        XCTAssertEqual(loss.regions.count, snapshot?.regions.count)
        XCTAssertEqual(loss.dominantLossStage, snapshot?.dominantLossStage)
        XCTAssertTrue(loss.resultOfRecordUnchanged)
        let log = ProductCameraFusionEngine.testingDiagnosticsStageLog
        XCTAssertTrue(log.contains(ProductCameraFusionStage.sharpnessLoss.rawValue))
        XCTAssertLessThan(
            log.firstIndex(of: ProductCameraFusionStage.sharpnessLoss.rawValue) ?? .max,
            log.firstIndex(of: ProductCameraFusionStage.subjectMaskAB.rawValue) ?? .min
        )
    }

    func testBoundedAnalysisRuntime() {
        let started = ProcessInfo.processInfo.systemUptime
        _ = analyze(
            best: blurBuffer(),
            alternate: checkerBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertLessThan(elapsed, 2.0)
    }

    func testCanonicalGeometryRemainsCorrect() {
        let report = analyze(
            best: blurBuffer(),
            alternate: checkerBuffer(),
            transform: .identity(proxyWidth: 64, proxyHeight: 64),
            proxyGain: 0.22
        )
        let region = report.regions[0]
        XCTAssertEqual(region.workingRect.count, 4)
        XCTAssertGreaterThan(region.workingRect[2], 0)
        XCTAssertGreaterThan(region.workingRect[3], 0)
        XCTAssertLessThanOrEqual(region.workingRect[0] + region.workingRect[2], 64 + 1)
        XCTAssertLessThanOrEqual(region.workingRect[1] + region.workingRect[3], 64 + 1)
        XCTAssertEqual(region.stages.best.isNaN, false)
        XCTAssertEqual(region.stages.source.isNaN, false)
        XCTAssertEqual(region.stages.registered.isNaN, false)
        XCTAssertEqual(region.stages.hardReplace.isNaN, false)
        XCTAssertEqual(region.stages.feathered.isNaN, false)
        XCTAssertEqual(region.stages.encoded.isNaN, false)
    }

    // MARK: - Helpers

    private func analyze(
        best: (pixels: [UInt8], width: Int, height: Int, bpr: Int),
        alternate: (pixels: [UInt8], width: Int, height: Int, bpr: Int),
        transform: ProductCameraFusionTransform,
        proxyGain: Double
    ) -> ProductCameraFusionSharpnessLossReport {
        let frames = makeFrames()
        ProductCameraFusionSharpnessLoss.testingPlaneImages[1] = alternate
        let scores = planeScores(gain: proxyGain)
        return ProductCameraFusionSharpnessLoss.analyze(
            sequenceID: nil,
            frames: frames,
            transforms: [frames[1].captureID: transform],
            focusMap: ownedMap(),
            planeScores: scores,
            bestPixels: best.pixels,
            fusedPixels: blend(best.pixels, alternate.pixels),
            width: 64,
            height: 64,
            bytesPerRow: 256,
            writeArtifacts: false
        )
    }

    private func fullyOwnedMap() -> ProductCameraFocusMap {
        ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
    }

    private func ownedMap() -> ProductCameraFocusMap {
        var planes = [Int](repeating: 0, count: 64)
        var mask = [Bool](repeating: true, count: 64)
        for cell in [0, 1, 8, 9] {
            planes[cell] = 1
        }
        for i in 0..<64 where ![0, 1, 8, 9].contains(i) && i % 8 > 5 {
            mask[i] = false
        }
        return ProductCameraFocusMap(grid: 8, planeIndex: planes, productMask: mask, planeCount: 2)
    }

    private func planeScores(gain: Double) -> [[Double]] {
        var baseline = [Double](repeating: 0.18, count: 64)
        var alternate = [Double](repeating: 0.18, count: 64)
        for cell in [0, 1, 8, 9] {
            alternate[cell] = 0.18 + gain
        }
        return [baseline, alternate]
    }

    private func makeFrames() -> [ProductCameraBracketFrameRecord] {
        [
            frame(role: .baseline, class: .baseline),
            frame(role: .nearerFocusPlane, class: .usefulComplement)
        ]
    }

    private func frame(
        role: ProductCameraBracketRole,
        class classification: ProductCameraBracketClassification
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
            encodedByteSize: 64 * 64 * 4,
            sha256: "test",
            fileName: role.fileName,
            metrics: nil,
            motion: nil,
            classification: classification,
            classificationReasons: classification == .usefulComplement ? ["contiguousProductGain=5"] : []
        )
    }

    private func checkerBuffer() -> (pixels: [UInt8], width: Int, height: Int, bpr: Int) {
        buffer(checker: true)
    }

    private func blurBuffer() -> (pixels: [UInt8], width: Int, height: Int, bpr: Int) {
        buffer(checker: false)
    }

    private func localizedChecker() -> (pixels: [UInt8], width: Int, height: Int, bpr: Int) {
        var pixels = [UInt8](repeating: 110, count: 64 * 64 * 4)
        for y in 0..<16 {
            for x in 0..<16 {
                let value: UInt8 = ((x / 2) + (y / 2)) % 2 == 0 ? 15 : 240
                let i = (y * 64 + x) * 4
                pixels[i] = value
                pixels[i + 1] = value
                pixels[i + 2] = value
                pixels[i + 3] = 255
            }
        }
        return (pixels, 64, 64, 256)
    }

    private func buffer(checker: Bool) -> (pixels: [UInt8], width: Int, height: Int, bpr: Int) {
        var pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        for y in 0..<64 {
            for x in 0..<64 {
                let value: UInt8
                if checker {
                    value = ((x / 2) + (y / 2)) % 2 == 0 ? 20 : 235
                } else {
                    value = 120
                }
                let i = (y * 64 + x) * 4
                pixels[i] = value
                pixels[i + 1] = value
                pixels[i + 2] = value
                pixels[i + 3] = 255
            }
        }
        return (pixels, 64, 64, 256)
    }

    private func blend(_ best: [UInt8], _ alternate: [UInt8]) -> [UInt8] {
        var out = best
        for i in stride(from: 0, to: min(best.count, alternate.count), by: 4) {
            out[i] = UInt8((Int(best[i]) + Int(alternate[i])) / 2)
            out[i + 1] = UInt8((Int(best[i + 1]) + Int(alternate[i + 1])) / 2)
            out[i + 2] = UInt8((Int(best[i + 2]) + Int(alternate[i + 2])) / 2)
            out[i + 3] = 255
        }
        return out
    }

    private func stages(
        best: Double,
        source: Double,
        registered: Double,
        hard: Double,
        feathered: Double,
        encoded: Double
    ) -> ProductCameraFusionSharpnessLossStages {
        ProductCameraFusionSharpnessLossStages(
            best: best,
            source: source,
            registered: registered,
            hardReplace: hard,
            feathered: feathered,
            encoded: encoded
        )
    }

    private func feather(mean: Double, below25: Double, mid: Double = 0) -> ProductCameraFusionFeatherWeights {
        ProductCameraFusionFeatherWeights(
            mean: mean,
            min: 0.05,
            max: 1,
            percentAbove0_75: max(0, 100 - below25 - mid),
            percent0_50To0_75: 0,
            percent0_25To0_50: mid,
            percentBelow0_25: below25
        )
    }

    private func boundary(
        interior: Double = 0.10,
        featherEdge: Double = 0.09,
        interiorCount: Int = 20,
        featherCount: Int = 4
    ) -> ProductCameraFusionBoundarySplit {
        ProductCameraFusionBoundarySplit(
            interiorSharpness: interior,
            featherBoundarySharpness: featherEdge,
            subjectBoundarySharpness: 0.08,
            mapCellBoundarySharpness: 0.08,
            interiorCount: interiorCount,
            featherBoundaryCount: featherCount
        )
    }

    private func seedComplementaryOnDisk() throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let baseline = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        let complement = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60)
        )
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data) in [
            (ProductCameraBracketRole.baseline, ProductCameraBracketClassification.baseline, Float(0.40), baseline),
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
                focusPoint: "0.50,0.50",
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
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        return (id, frames)
    }
}
#endif
