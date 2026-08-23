#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionQualityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    func testClearMultiRegionSharpnessImprovementIsAccepted() throws {
        let subject = Self.subjectRegion
        let best = try XCTUnwrap(checker(low: 110, high: 145, region: subject, background: 90))
        let base = try XCTUnwrap(checker(low: 110, high: 145, region: subject, background: 90))
        let fused = try XCTUnwrap(
            overlayChecker(on: base, low: 0, high: 255, region: CGRect(x: 0.18, y: 0.18, width: 0.28, height: 0.64))
                .flatMap {
                    overlayChecker(on: $0, low: 0, high: 255, region: CGRect(x: 0.54, y: 0.18, width: 0.28, height: 0.64))
                }
        )
        let map = try subjectMap(planes: twoPlaneSplit())
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertEqual(report.qualityClass, .fusionAccepted, report.decisionReason)
        XCTAssertGreaterThan(report.improvedSubjectPercent, 5)
        XCTAssertLessThan(report.worsenedSubjectPercent, report.improvedSubjectPercent)
        XCTAssertGreaterThan(report.tiles.improvedCount, 0)
        XCTAssertEqual(report.resultOfRecord, "fused")
        XCTAssertTrue(report.contributions.contains { $0.planeIndex != 0 && $0.meaningful })
    }

    func testTinyLocalGainIsNotMeaningful() throws {
        let best = try XCTUnwrap(checker(low: 110, high: 145, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(
            boostContrast(best, region: CGRect(x: 0.22, y: 0.22, width: 0.05, height: 0.05), amount: 12)
        )
        let map = try subjectMap(planes: twoPlaneSplit())
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertEqual(report.qualityClass, .fusionNoMeaningfulGain, report.decisionReason)
        XCTAssertEqual(report.resultOfRecord, "bestSingle")
    }

    func testLocalImprovementWithSignificantRegressionIsRejected() throws {
        let best = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 128))
        let fused = try XCTUnwrap(
            reduceContrast(best, region: CGRect(x: 0.18, y: 0.18, width: 0.32, height: 0.64), low: 70, high: 185)
        )
        let map = try subjectMap(planes: twoPlaneSplit())
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertEqual(report.qualityClass, .fusionRejectedSharpnessRegression, report.decisionReason)
        XCTAssertGreaterThan(report.tiles.worsenedCount, 0)
        XCTAssertEqual(report.resultOfRecord, "bestSingle")
    }

    func testGhostedEdgesAreRejectedAsArtifacts() throws {
        let pair = try XCTUnwrap(ProductCameraFusionValidator.makeGhostedEdgeArtifact(width: 96, height: 96, shiftX: 5))
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: twoPlaneSplit(),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        let validation = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 96,
            expectedHeight: 96
        )
        XCTAssertFalse(validation.artifactChecksPassed)
        XCTAssertNotEqual(validation.reason, "noMeaningfulGain")
        let report = evaluate(best: pair.best, fused: pair.fused, map: map, validation: validation).report
        XCTAssertEqual(report.qualityClass, .fusionRejectedArtifacts)
        XCTAssertFalse(report.artifacts.flagged.isEmpty)
        XCTAssertEqual(report.resultOfRecord, "bestSingle")
    }

    func testExcessiveBackgroundChangeIsRejected() throws {
        let best = try XCTUnwrap(checker(low: 30, high: 230, region: Self.subjectRegion, background: 80))
        let fused = try XCTUnwrap(checker(low: 30, high: 230, region: Self.subjectRegion, background: 200))
        let map = try subjectMap(planes: twoPlaneSplit())
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertEqual(report.qualityClass, .fusionRejectedBackgroundChange)
        XCTAssertGreaterThan(
            report.backgroundChangedPercent,
            ProductCameraFusionPolicy.current.maxBackgroundReplacementPercent
        )
        XCTAssertTrue(report.backgroundExceedsPolicy)
        XCTAssertEqual(report.resultOfRecord, "bestSingle")
    }

    func testRegistrationRiskRejectsOtherwiseSharperCandidate() throws {
        let best = try XCTUnwrap(checker(low: 90, high: 160, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 90))
        let complementID = UUID()
        let risky = ProductCameraFusionTransform(
            method: "proxyTranslation",
            translationProxyX: 8,
            translationProxyY: 6,
            translationWorkingX: 8,
            translationWorkingY: 6,
            proxyWidth: 96,
            proxyHeight: 96,
            workingWidth: 96,
            workingHeight: 96,
            residualBefore: 0.10,
            residualAfter: 0.22,
            edgeAgreement: 0.4,
            inlierCoverage: 0.6,
            residualImprovement: -0.12,
            confidence: 0.21,
            accepted: true,
            rejectionReason: nil
        )
        let map = try subjectMap(planes: twoPlaneSplit())
        let frames = [
            frame(.baseline, id: mapBestID),
            frame(.nearerFocusPlane, id: complementID)
        ]
        let report = ProductCameraFusionQualityEvaluator.evaluate(
            fused: fused,
            bestSingle: best,
            map: map,
            transforms: [mapBestID: .identity(proxyWidth: 96, proxyHeight: 96), complementID: risky],
            frames: frames,
            bestSingleCaptureID: mapBestID,
            validation: nil,
            workingWidth: 96,
            workingHeight: 96
        ).report
        XCTAssertEqual(report.qualityClass, .fusionRejectedRegistrationRisk)
        XCTAssertTrue(report.registrationRisk)
        XCTAssertEqual(report.registration.first(where: { $0.captureID == complementID })?.confidence, 0.21)
        XCTAssertEqual(report.resultOfRecord, "bestSingle")
    }

    func testStableBackgroundIsReportedAndCanAccept() throws {
        let best = try XCTUnwrap(checker(low: 100, high: 150, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 90))
        let map = try subjectMap(planes: twoPlaneSplit())
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertLessThan(report.backgroundChangedPercent, 0.05)
        XCTAssertFalse(report.backgroundExceedsPolicy)
        XCTAssertNotEqual(report.qualityClass, .fusionRejectedBackgroundChange)
        if report.qualityClass == .fusionAccepted {
            XCTAssertGreaterThan(report.improvedSubjectPercent, 5)
        }
    }

    func testMultipleMeaningfulPlaneContributionsAreReported() throws {
        let best = try XCTUnwrap(checker(low: 80, high: 170, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 90))
        var planes = [Int](repeating: 0, count: 64)
        for cell in 0..<64 {
            let col = cell % 8
            if col < 3 { planes[cell] = 0 }
            else if col < 6 { planes[cell] = 1 }
            else { planes[cell] = 2 }
        }
        let map = try subjectMap(planes: planes)
        let ids = [mapBestID, UUID(), UUID()]
        let frames = [
            frame(.baseline, id: ids[0]),
            frame(.nearerFocusPlane, id: ids[1]),
            frame(.fartherFocusPlane, id: ids[2])
        ]
        let report = ProductCameraFusionQualityEvaluator.evaluate(
            fused: fused,
            bestSingle: best,
            map: map,
            transforms: [
                ids[0]: .identity(proxyWidth: 96, proxyHeight: 96),
                ids[1]: .identity(proxyWidth: 96, proxyHeight: 96),
                ids[2]: .identity(proxyWidth: 96, proxyHeight: 96)
            ],
            frames: frames,
            bestSingleCaptureID: ids[0],
            validation: nil,
            workingWidth: 96,
            workingHeight: 96
        ).report
        let meaningful = report.contributions.filter(\.meaningful)
        XCTAssertGreaterThanOrEqual(meaningful.count, 2)
        XCTAssertTrue(report.contributions.contains { $0.planeIndex == 1 && $0.meaningful })
        XCTAssertTrue(report.contributions.contains { $0.planeIndex == 2 && $0.meaningful })
    }

    func testNegligibleAlternatePlaneContributionIsNotMeaningfulGain() throws {
        let best = try XCTUnwrap(checker(low: 90, high: 160, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 90))
        var planes = [Int](repeating: 0, count: 64)
        planes[27] = 1
        let map = try subjectMap(planes: planes)
        let report = evaluate(best: best, fused: fused, map: map).report
        XCTAssertEqual(report.qualityClass, .fusionNoMeaningfulGain)
        XCTAssertEqual(report.decisionReason, "negligibleAlternateContribution")
        XCTAssertTrue(report.contributions.contains { $0.planeIndex == 1 && !$0.meaningful })
    }

    func testComparisonCropsUseIdenticalCoordinates() throws {
        let best = try XCTUnwrap(checker(low: 100, high: 150, region: Self.subjectRegion, background: 90))
        let fused = try XCTUnwrap(checker(low: 0, high: 255, region: Self.subjectRegion, background: 90))
        let map = try subjectMap(planes: twoPlaneSplit())
        let evaluation = evaluate(best: best, fused: fused, map: map)
        XCTAssertFalse(evaluation.report.crops.isEmpty)
        XCTAssertLessThanOrEqual(evaluation.report.crops.count, 4)
        for crop in evaluation.report.crops {
            XCTAssertEqual(crop.space, ProductCameraFusionWorkingSpace.name)
            XCTAssertGreaterThan(crop.width, 0)
            XCTAssertGreaterThan(crop.height, 0)
            let rect = CGRect(x: crop.x, y: crop.y, width: crop.width, height: crop.height)
            let bestJPEG = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(from: best, rect: rect))
            let fusedJPEG = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(from: fused, rect: rect))
            let bestCrop = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: bestJPEG, maxLongEdge: 512))
            let fusedCrop = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: fusedJPEG, maxLongEdge: 512))
            XCTAssertEqual(bestCrop.width, fusedCrop.width)
            XCTAssertEqual(bestCrop.height, fusedCrop.height)
        }
        XCTAssertNotNil(evaluation.mapPNG)
    }

    func testQualityDiagnosticFailureFallsBackSafely() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingFailQuality = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionFailed)
        XCTAssertEqual(result.fallbackReason, "qualityDiagnosticsFailed")
        XCTAssertFalse(result.candidateAccepted)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: seeded.id))
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.quality?.qualityClass, .fusionFailed)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertTrue(analysis.fallbackIsResultOfRecord)
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.encodedCandidateBytes)
    }

    func testCancellationDuringQualityEvaluationFallsBack() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.testingHoldStage = .quality
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.cancelActive(reason: "close")
        }
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionFailed)
        XCTAssertTrue(
            result.fallbackReason == "cancelledDuringQuality"
                || result.fallbackReason == "cancelled"
                || result.fallbackReason?.contains("cancelled") == true
        )
        XCTAssertFalse(result.candidateAccepted)
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: seeded.id))
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
    }

    func testGate3B2TimeoutBehaviorRemainsCorrectDuringQuality() throws {
        let seeded = try seedComplementaryOnDisk()
        let policy = ProductCameraFusionTimeoutPolicy(
            version: 1,
            overallSeconds: 0.12,
            validationSeconds: 2,
            packagingSeconds: 2,
            proxySeconds: 1
        )
        ProductCameraFusionEngine.testingTimeoutPolicy = policy
        ProductCameraFusionEngine.testingHoldStage = .quality
        ProductCameraFusionEngine.testingHold = {
            Thread.sleep(forTimeInterval: policy.overallSeconds + 0.2)
        }
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            timeoutPolicy: policy,
            shouldContinue: { true }
        )
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        XCTAssertEqual(ProductCameraFusionEngine.testingLastTerminalReason, "overallTimeout")
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: seeded.id))
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.classification, .fusionFailed)
        XCTAssertFalse(analysis.candidateAccepted)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
        ProductCameraFusionEngine.completeTimeoutIfNeeded(sequenceID: seeded.id, reason: "overallTimeout")
        XCTAssertEqual(ProductCameraFusionEngine.testingTerminalCount, 1)
    }

    func testForceValidationTimeoutStillOwnsValidationWindow() throws {
        let seeded = try seedComplementaryOnDisk()
        ProductCameraFusionEngine.debugForceValidationTimeout = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertFalse(result.candidateAccepted)
        XCTAssertNotEqual(result.classification, .fusionImproved)
        XCTAssertTrue(ProductCameraFusionStore.hasRequiredFallbackFiles(sequenceID: seeded.id))
        XCTAssertFalse(ProductCameraFusionEngine.debugForceValidationTimeout)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNil(analysis.quality)
        XCTAssertEqual(analysis.resultOfRecord, "bestSingle")
    }

    // MARK: - Helpers

    private static let subjectRegion = CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64)

    private let mapBestID = UUID()

    private func evaluate(
        best: CGImage,
        fused: CGImage,
        map: ProductCameraFocusMap,
        validation: ProductCameraFusionValidation? = nil
    ) -> ProductCameraFusionQualityEvaluator.Evaluation {
        let complement = UUID()
        return ProductCameraFusionQualityEvaluator.evaluate(
            fused: fused,
            bestSingle: best,
            map: map,
            transforms: [
                mapBestID: .identity(proxyWidth: best.width, proxyHeight: best.height),
                complement: .identity(proxyWidth: fused.width, proxyHeight: fused.height)
            ],
            frames: [
                frame(.baseline, id: mapBestID),
                frame(.nearerFocusPlane, id: complement)
            ],
            bestSingleCaptureID: mapBestID,
            validation: validation,
            workingWidth: fused.width,
            workingHeight: fused.height
        )
    }

    private func subjectMap(planes: [Int], grid: Int = 8) throws -> ProductCameraFocusMap {
        let mask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
        XCTAssertTrue(mask.reliable)
        var map = ProductCameraFocusMap(
            grid: grid,
            planeIndex: planes,
            productMask: mask.gridCells(
                grid: grid,
                occupancyThreshold: ProductCameraSubjectMaskPolicy.current.cellOccupancyThreshold
            ),
            planeCount: (planes.max() ?? 0) + 1
        )
        map.attachSubjectMask(mask)
        return map
    }

    private func twoPlaneSplit(grid: Int = 8) -> [Int] {
        var planes = [Int](repeating: 0, count: grid * grid)
        for cell in 0..<(grid * grid) {
            planes[cell] = (cell % grid) < grid / 2 ? 0 : 1
        }
        return planes
    }

    private func checker(
        width: Int = 96,
        height: Int = 96,
        cell: Int = 2,
        low: UInt8,
        high: UInt8,
        region: CGRect? = nil,
        background: UInt8 = 128
    ) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                let nx = Double(x) / Double(width)
                let ny = Double(y) / Double(height)
                let inside = region.map { $0.contains(CGPoint(x: nx, y: ny)) } ?? true
                let on = ((x / cell) + (y / cell)) % 2 == 0
                let luma: UInt8 = inside ? (on ? high : low) : background
                pixels[i] = luma
                pixels[i + 1] = luma
                pixels[i + 2] = luma
                pixels[i + 3] = 255
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    private func reduceContrast(_ image: CGImage, region: CGRect, low: UInt8, high: UInt8) -> CGImage? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: height * width * 4)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        for y in 0..<height {
            for x in 0..<width {
                let nx = Double(x) / Double(width)
                let ny = Double(y) / Double(height)
                guard region.contains(CGPoint(x: nx, y: ny)) else { continue }
                let i = y * width * 4 + x * 4
                let luma: UInt8 = pixels[i] > 128 ? high : low
                pixels[i] = luma
                pixels[i + 1] = luma
                pixels[i + 2] = luma
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func boostContrast(_ image: CGImage, region: CGRect, amount: Int) -> CGImage? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: height * width * 4)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        for y in 0..<height {
            for x in 0..<width {
                let nx = Double(x) / Double(width)
                let ny = Double(y) / Double(height)
                guard region.contains(CGPoint(x: nx, y: ny)) else { continue }
                let i = y * width * 4 + x * 4
                let luma = Int(pixels[i])
                let boosted = luma >= 128
                    ? min(255, luma + amount)
                    : max(0, luma - amount)
                pixels[i] = UInt8(boosted)
                pixels[i + 1] = UInt8(boosted)
                pixels[i + 2] = UInt8(boosted)
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func overlayChecker(
        on image: CGImage,
        low: UInt8,
        high: UInt8,
        region: CGRect,
        cell: Int = 2
    ) -> CGImage? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: height * width * 4)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        for y in 0..<height {
            for x in 0..<width {
                let nx = Double(x) / Double(width)
                let ny = Double(y) / Double(height)
                guard region.contains(CGPoint(x: nx, y: ny)) else { continue }
                let i = y * width * 4 + x * 4
                let on = ((x / cell) + (y / cell)) % 2 == 0
                let luma: UInt8 = on ? high : low
                pixels[i] = luma
                pixels[i + 1] = luma
                pixels[i + 2] = luma
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func seedComplementaryOnDisk() throws -> Seeded {
        try seedSequence(roles: [
            (
                .baseline,
                .baseline,
                0.40,
                ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60))
            ),
            (
                .nearerFocusPlane,
                .usefulComplement,
                0.34,
                ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60))
            )
        ])
    }

    private func seedSequence(
        roles: [(ProductCameraBracketRole, ProductCameraBracketClassification, Float, Data)]
    ) throws -> Seeded {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        var frames: [ProductCameraBracketFrameRecord] = []
        for (role, classification, lens, data) in roles {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: data)
            var record = frame(role, lens: lens, class: classification)
            record.encodedByteSize = data.count
            frames.append(record)
        }
        let document = ProductCameraBracketAnalysisDocument(
            schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
            policyVersion: 1,
            planningPolicyVersion: 2,
            sequenceID: id,
            deviceIdentifier: "test",
            deviceType: "builtInWideAngleCamera",
            baselineSource: .auto,
            baselinePosition: frames[0].actualLensPosition,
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
        try ProductCameraAdaptiveBracketStore.writeAnalysis(document)
        return Seeded(id: id, frames: frames, document: document)
    }

    private func frame(
        _ role: ProductCameraBracketRole,
        lens: Float = 0.40,
        class classification: ProductCameraBracketClassification = .baseline,
        id: UUID = UUID()
    ) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: id,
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
            encodedPixelWidth: 96,
            encodedPixelHeight: 72,
            encodedByteSize: 100,
            sha256: "test",
            fileName: role.fileName,
            metrics: nil,
            motion: nil,
            classification: classification,
            classificationReasons: []
        )
    }
}

private struct Seeded {
    var id: UUID
    var frames: [ProductCameraBracketFrameRecord]
    var document: ProductCameraBracketAnalysisDocument
}
#endif
