#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionSubjectMaskTests: XCTestCase {
    override func tearDown() {
        ProductCameraFusionEngine.testingHoldStage = nil
        ProductCameraFusionEngine.testingHold = nil
        ProductCameraFusionEngine.testingForceTransform = nil
        ProductCameraFusionEngine.testingRejectRegistration = false
        ProductCameraFusionEngine.testingOverrideSubjectMask = nil
        ProductCameraFusionEngine.testingForceVisionFailure = false
        ProductCameraAdaptiveBracketStore.deleteAll()
        super.tearDown()
    }

    func testForbiddenFixedCenterCoverageIsExactly390625() {
        XCTAssertEqual(ProductCameraFusionSubjectMask.forbiddenFixedCenterCoveragePercent, 39.0625, accuracy: 0.0000001)
        let auto = ProductCameraFocusMapBuilder.productMask(grid: 32, tapPoint: nil)
        let coverage = Double(auto.filter { $0 }.count) / Double(auto.count) * 100
        XCTAssertEqual(coverage, 39.0625, accuracy: 0.0000001)
    }

    func testBottleRemoteBoxAndSmallObjectHaveDifferentRealCoverage() {
        let bottle = mask(CGRect(x: 0.42, y: 0.18, width: 0.16, height: 0.64))
        let remote = mask(CGRect(x: 0.30, y: 0.38, width: 0.40, height: 0.16))
        let box = mask(CGRect(x: 0.28, y: 0.28, width: 0.44, height: 0.44))
        let small = mask(CGRect(x: 0.40, y: 0.40, width: 0.18, height: 0.18))
        let values = [bottle.coveragePercent, remote.coveragePercent, box.coveragePercent, small.coveragePercent]
        XCTAssertTrue(bottle.reliable && remote.reliable && box.reliable && small.reliable)
        XCTAssertEqual(Set(values.map { String(format: "%.4f", $0) }).count, 4)
        for value in values {
            XCTAssertNotEqual(value, 39.0625, accuracy: 0.0001)
            XCTAssertGreaterThan(value, 1.5)
            XCTAssertLessThan(value, 78)
        }
    }

    func testFixed390625FallbackIsImpossibleFromSubjectMaskPath() {
        let empty = ProductCameraFusionSubjectMask.evaluate(
            binary: [Bool](repeating: false, count: 64 * 64),
            width: 64,
            height: 64,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(empty.reliable)
        XCTAssertNotEqual(empty.coveragePercent, 39.0625, accuracy: 0.0001)
        XCTAssertEqual(empty.source, .unavailable)
    }

    func testTexturedBackgroundOutsideMaskNeverSelectsNonBestPlane() {
        var best = [Double](repeating: 0.20, count: 64)
        var complement = [Double](repeating: 0.95, count: 64)
        let subject = mask(CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30), width: 8, height: 8)
        let cells = subject.gridCells(grid: 8, occupancyThreshold: 0.35)
        for i in 0..<64 where cells[i] {
            best[i] = 0.40
            complement[i] = 0.41
        }
        var map = ProductCameraFocusMapBuilder.build(
            planeScores: [best, complement],
            bestSingleIndex: 0,
            productMask: cells
        )
        map.attachSubjectMask(subject)
        for cell in 0..<64 where !cells[cell] {
            XCTAssertEqual(map.planeIndex[cell], 0)
        }
        XCTAssertEqual(
            ProductCameraFocusMapBuilder.weight(plane: 1, x: 0, y: 0, width: 32, height: 32, map: map),
            0,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            ProductCameraFocusMapBuilder.weight(plane: 0, x: 0, y: 0, width: 32, height: 32, map: map),
            1,
            accuracy: 0.0001
        )
    }

    func testMultiComponentProductMaskIsReliable() {
        var binary = [Bool](repeating: false, count: 64 * 64)
        fill(&binary, width: 64, rect: CGRect(x: 0.18, y: 0.20, width: 0.22, height: 0.55))
        fill(&binary, width: 64, rect: CGRect(x: 0.58, y: 0.35, width: 0.20, height: 0.30))
        let mask = ProductCameraFusionSubjectMask.evaluate(
            binary: binary,
            width: 64,
            height: 64,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertTrue(mask.reliable)
        XCTAssertEqual(mask.componentCount, 2)
        XCTAssertNotEqual(mask.coveragePercent, 39.0625, accuracy: 0.0001)
    }

    func testTransparentReflectiveVisionFailureFallsBackSafely() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceVisionFailure = true
        let auto = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: nil,
            shouldContinue: { true }
        )
        XCTAssertEqual(auto.classification, .fusionUnavailable)
        XCTAssertNotEqual(auto.fallbackReason, "ok")
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNotEqual(analysis.subjectCoveragePercent ?? 0, 39.0625, accuracy: 0.0001)
        XCTAssertEqual(analysis.subjectMaskSource, "unavailable")
        XCTAssertEqual(analysis.subjectMaskReliable, false)
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
    }

    func testEmptyHugeTinyBorderHeavyAndNoisyMasksAreRejected() {
        let empty = ProductCameraFusionSubjectMask.evaluate(
            binary: [Bool](repeating: false, count: 32 * 32),
            width: 32,
            height: 32,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(empty.reliable)
        XCTAssertEqual(empty.reason, "empty")

        let huge = ProductCameraFusionSubjectMask.evaluate(
            binary: [Bool](repeating: true, count: 32 * 32),
            width: 32,
            height: 32,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(huge.reliable)
        XCTAssertTrue(huge.reason == "coverageTooLarge" || huge.reason == "excessiveBorderTouch")

        var tiny = [Bool](repeating: false, count: 64 * 64)
        tiny[32 * 64 + 32] = true
        let tinyMask = ProductCameraFusionSubjectMask.evaluate(
            binary: tiny,
            width: 64,
            height: 64,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(tinyMask.reliable)
        XCTAssertTrue(["coverageTooSmall", "fragmented"].contains(tinyMask.reason))

        var border = [Bool](repeating: false, count: 32 * 32)
        for i in 0..<32 {
            border[i] = true
            border[(31) * 32 + i] = true
            border[i * 32] = true
            border[i * 32 + 31] = true
        }
        let borderMask = ProductCameraFusionSubjectMask.evaluate(
            binary: border,
            width: 32,
            height: 32,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(borderMask.reliable)
        XCTAssertTrue(["excessiveBorderTouch", "coverageTooSmall", "fragmented"].contains(borderMask.reason))

        var noisy = [Bool](repeating: false, count: 64 * 64)
        for i in stride(from: 0, to: 64 * 64, by: 17) { noisy[i] = true }
        let noisyMask = ProductCameraFusionSubjectMask.evaluate(
            binary: noisy,
            width: 64,
            height: 64,
            source: .vision,
            tapPoint: nil,
            generation: 1,
            sequenceID: UUID()
        )
        XCTAssertFalse(noisyMask.reliable)
        XCTAssertEqual(noisyMask.reason, "fragmented")
    }

    func testTapGuidedFallbackOnlyWhenValidTapExists() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceVisionFailure = true
        let tapped = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.52, y: 0.48),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.subjectMaskSource, "tapGuided")
        XCTAssertEqual(analysis.subjectMaskReliable, true)
        XCTAssertNotEqual(analysis.subjectCoveragePercent ?? 0, 39.0625, accuracy: 0.0001)
        XCTAssertNotEqual(tapped.classification, .fusionImproved)
    }

    func testAutoWithoutReliableVisionMaskDoesNotUseBroadCenter() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceVisionFailure = true
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: nil,
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertNotEqual(analysis.subjectMaskSource, "tapGuided")
        XCTAssertNotEqual(analysis.subjectCoveragePercent ?? -1, 39.0625, accuracy: 0.0001)
        XCTAssertEqual(analysis.classification, .fusionUnavailable)
    }

    func testRegistrationConfidence399999RejectedAnd400000Accepted() {
        let low = ProductCameraFusionRegistrationGate.evaluate(
            confidence: 0.399999,
            displacement: 1.0,
            residualBefore: 1.0,
            residualAfter: 0.5,
            inliers: 0.8,
            localDisagreement: 0.2,
            policy: .current
        )
        XCTAssertFalse(low.accepted)
        XCTAssertEqual(low.reason, "lowConfidence")
        XCTAssertFalse(ProductCameraFusionPolicy.current.acceptsRegistrationConfidence(0.399999))

        let high = ProductCameraFusionRegistrationGate.evaluate(
            confidence: 0.400000,
            displacement: 1.0,
            residualBefore: 1.0,
            residualAfter: 0.5,
            inliers: 0.8,
            localDisagreement: 0.2,
            policy: .current
        )
        XCTAssertTrue(high.accepted)
        XCTAssertNil(high.reason)
        XCTAssertTrue(ProductCameraFusionPolicy.current.acceptsRegistrationConfidence(0.400000))
        XCTAssertFalse(ProductCameraFusionPlanner.acceptsRegisteredTransform(
            .proxyTranslation(0, 0, proxyWidth: 32, proxyHeight: 32, confidence: 0.399999)
        ))
        var accepted = ProductCameraFusionTransform.proxyTranslation(
            0, 0, proxyWidth: 32, proxyHeight: 32, confidence: 0.400000
        )
        accepted.accepted = true
        XCTAssertTrue(ProductCameraFusionPlanner.acceptsRegisteredTransform(accepted))
    }

    func testRawSubjectGainMeasuredOnlyInsideMask() throws {
        let width = 32
        let height = 32
        var best = [UInt8](repeating: 40, count: height * width * 4)
        var fused = best
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width * 4 + x * 4
                best[i + 3] = 255
                fused[i + 3] = 255
                let fine = ((x / 2) + (y / 2)) % 2 == 0 ? 255 : 0
                let coarse = ((x / 8) + (y / 8)) % 2 == 0 ? 200 : 40
                if x < 16 {
                    best[i] = UInt8(coarse); best[i + 1] = UInt8(coarse); best[i + 2] = UInt8(coarse)
                    fused[i] = UInt8(fine); fused[i + 1] = UInt8(fine); fused[i + 2] = UInt8(fine)
                } else {
                    best[i] = UInt8(fine); best[i + 1] = UInt8(fine); best[i + 2] = UInt8(fine)
                    fused[i] = UInt8(coarse); fused[i + 1] = UInt8(coarse); fused[i + 2] = UInt8(coarse)
                }
            }
        }
        let bestImage = try XCTUnwrap(ProductCameraFusionBitmap.makeTopLeftImage(pixels: best, width: width, height: height, bytesPerRow: width * 4))
        let fusedImage = try XCTUnwrap(ProductCameraFusionBitmap.makeTopLeftImage(pixels: fused, width: width, height: height, bytesPerRow: width * 4))
        var map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        map.attachSubjectMask(mask(CGRect(x: 0.0, y: 0.0, width: 0.50, height: 1.0), width: width, height: height))
        let validation = ProductCameraFusionValidator.validate(
            fused: fusedImage,
            bestSingle: bestImage,
            map: map,
            expectedWidth: width,
            expectedHeight: height
        )
        XCTAssertGreaterThan(validation.sharpnessChangePercent ?? 0, 0)
        XCTAssertNotEqual(validation.bestSingleSharpness.productCoveragePercent, 39.0625, accuracy: 0.0001)
    }

    func testBackgroundUnchangedOutsideMask() throws {
        let best = try XCTUnwrap(image(width: 32, height: 32, fill: 120))
        let canvas = try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best))
        let before = canvas.pixels
        var map = ProductCameraFocusMapBuilder.build(
            planeScores: [
                [Double](repeating: 0.2, count: 64),
                [Double](repeating: 0.9, count: 64)
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: false, count: 64)
        )
        map.attachSubjectMask(mask(CGRect(x: 0.4, y: 0.4, width: 0.2, height: 0.2), width: 32, height: 32))
        for x in 0..<32 {
            XCTAssertEqual(
                ProductCameraFocusMapBuilder.weight(plane: 1, x: x, y: 0, width: 32, height: 32, map: map),
                0,
                accuracy: 0.0001
            )
        }
        XCTAssertEqual(canvas.pixels, before)
        let fusedImage = try XCTUnwrap(
            ProductCameraFusionBitmap.makeTopLeftImage(
                pixels: canvas.pixels,
                width: canvas.width,
                height: canvas.height,
                bytesPerRow: canvas.bytesPerRow
            )
        )
        let validation = ProductCameraFusionValidator.validate(
            fused: fusedImage,
            bestSingle: best,
            map: map,
            expectedWidth: 32,
            expectedHeight: 32
        )
        XCTAssertEqual(validation.changedBackgroundPercent ?? 1, 0, accuracy: 0.001)
        canvas.releasePixels()
    }

    func testMaskFeatheringDoesNotCreateOutsideHalo() {
        let subject = mask(CGRect(x: 0.35, y: 0.35, width: 0.30, height: 0.30), width: 64, height: 64)
        var map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: subject.gridCells(grid: 8, occupancyThreshold: 0.35),
            planeCount: 2
        )
        map.attachSubjectMask(subject)
        for y in 0..<4 {
            for x in 0..<64 {
                XCTAssertEqual(
                    ProductCameraFocusMapBuilder.weight(plane: 1, x: x, y: y, width: 64, height: 64, map: map),
                    0,
                    accuracy: 0.0001
                )
            }
        }
    }

    func testCancellationAndStaleMaskCallbacks() throws {
        let first = try seedComplementary()
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(true, sequenceID: first.id)
        let second = try seedComplementary()
        XCTAssertNotNil(ProductCameraAdaptiveBracketStore.encodedData(sequenceID: first.id, role: .baseline))
        XCTAssertNotNil(ProductCameraAdaptiveBracketStore.encodedData(sequenceID: second.id, role: .baseline))
        var newer: ProductCameraFusionJobResult?
        ProductCameraFusionEngine.testingHoldStage = .subjectMask
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.testingHoldStage = nil
            ProductCameraFusionEngine.testingHold = nil
            ProductCameraFusionEngine.testingForceVisionFailure = true
            newer = ProductCameraFusionEngine.run(
                sequenceID: second.id,
                frames: second.frames,
                bestSingleID: second.frames[0].captureID,
                tapPoint: nil,
                shouldContinue: { true }
            )
        }
        let stale = ProductCameraFusionEngine.run(
            sequenceID: first.id,
            frames: first.frames,
            bestSingleID: first.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(stale.classification, .fusionFailed)
        XCTAssertEqual(stale.fallbackReason, "cancelledDuringSubjectMask")
        XCTAssertNotNil(newer)
        XCTAssertNotEqual(newer?.sequenceID, first.id)
        XCTAssertFalse(ProductCameraFusionEngine.bufferFlags().subjectMaskRaster)
        XCTAssertFalse(ProductCameraFusionEngine.bufferFlags().subjectMaskProxy)
    }

    func testRepeatedSequencesReleaseMaskRaster() throws {
        for _ in 0..<2 {
            let seeded = try seedComplementary()
            ProductCameraFusionEngine.testingForceVisionFailure = true
            _ = ProductCameraFusionEngine.run(
                sequenceID: seeded.id,
                frames: seeded.frames,
                bestSingleID: seeded.frames[0].captureID,
                tapPoint: CGPoint(x: 0.5, y: 0.5),
                shouldContinue: { true }
            )
            let flags = ProductCameraFusionEngine.bufferFlags()
            XCTAssertFalse(flags.subjectMaskProxy)
            XCTAssertFalse(flags.subjectMaskRaster)
            XCTAssertFalse(flags.sourceRaster)
            XCTAssertEqual(ProductCameraFusionEngine.retainedRasters().sources, 0)
        }
        XCTAssertFalse(ProductCameraFusionEngine.testingLastReleaseFlags.subjectMaskRaster)
        XCTAssertFalse(ProductCameraFusionEngine.testingLastReleaseFlags.subjectMaskProxy)
    }

    func testProductionPickerUnchanged() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
        XCTAssertTrue(SystemCameraViewController.self is UINavigationControllerDelegate.Type)
    }

    func testForcedLowConfidenceTransformIsRejected() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingOverrideSubjectMask = mask(
            CGRect(x: 0.20, y: 0.20, width: 0.55, height: 0.60)
        )
        ProductCameraFusionEngine.testingForceTransform = .proxyTranslation(
            0,
            0,
            proxyWidth: 96,
            proxyHeight: 72,
            confidence: 0.399999
        )
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionRejectedAlignment)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertTrue(analysis.transforms.values.contains { $0.rejectionReason == "lowConfidence" && $0.accepted == false })
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
    }

    private func mask(
        _ rect: CGRect,
        width: Int = 64,
        height: Int = 64
    ) -> ProductCameraSubjectMask {
        ProductCameraFusionSubjectMask.rectMask(normalized: rect, width: width, height: height)
    }

    private func fill(_ binary: inout [Bool], width: Int, rect: CGRect) {
        let height = binary.count / width
        let x0 = Int(rect.minX * CGFloat(width))
        let y0 = Int(rect.minY * CGFloat(height))
        let x1 = Int(rect.maxX * CGFloat(width))
        let y1 = Int(rect.maxY * CGFloat(height))
        for y in y0..<y1 {
            for x in x0..<x1 {
                binary[y * width + x] = true
            }
        }
    }

    private func image(width: Int, height: Int, fill: UInt8) -> CGImage? {
        var pixels = [UInt8](repeating: fill, count: height * width * 4)
        for i in stride(from: 0, to: pixels.count, by: 4) {
            pixels[i + 3] = 255
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func seedComplementary() throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        let baseline = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.20, y: 0.20, width: 0.35, height: 0.60)
        )
        let complement = ProductCameraBracketFixture.complementaryJPEG(
            region: CGRect(x: 0.50, y: 0.20, width: 0.35, height: 0.60)
        )
        _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: .baseline, data: baseline)
        _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: .nearerFocusPlane, data: complement)
        let frames = [
            frame(.baseline, lens: 0.40, class: .baseline),
            frame(.nearerFocusPlane, lens: 0.34, class: .usefulComplement)
        ]
        return (id, frames)
    }

    private func frame(
        _ role: ProductCameraBracketRole,
        lens: Float,
        class classification: ProductCameraBracketClassification
    ) -> ProductCameraBracketFrameRecord {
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
#endif
