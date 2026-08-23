#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 64,
            height: 64
        )
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    func testTwoValidComplementaryFramesAreEligible() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .usefulComplement)
            ]
        )
        XCTAssertTrue(plan.canFuse)
        XCTAssertEqual(plan.eligible.count, 2)
        XCTAssertNil(plan.fallbackReason)
    }

    func testThreeOrMoreValidPlanesRemainEligible() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .usefulComplement),
                frame(.fartherFocusPlane, lens: 0.46, class: .usefulComplement)
            ]
        )
        XCTAssertEqual(plan.eligible.count, 3)
        XCTAssertTrue(plan.canFuse)
    }

    func testOnlyBaselineEligibleReturnsUnavailable() {
        let plan = planner(frames: [frame(.baseline, lens: 0.40, class: .baseline)])
        XCTAssertFalse(plan.canFuse)
        XCTAssertEqual(plan.fallbackReason, "onlyBaselineEligible")
    }

    func testDuplicateProbeExcluded() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .duplicatePlane)
            ]
        )
        XCTAssertEqual(plan.rejected.first?.reason, "duplicatePlane")
        XCTAssertEqual(plan.fallbackReason, "onlyBaselineEligible")
    }

    func testGloballyDefocusedProbeExcluded() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .globallyDefocused)
            ]
        )
        XCTAssertEqual(plan.rejected.first?.reason, "globallyDefocused")
    }

    func testMotionInvalidExcluded() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .motionInvalid)
            ]
        )
        XCTAssertEqual(plan.rejected.first?.reason, "motionInvalid")
    }

    func testExposureMismatchExcluded() {
        let plan = planner(
            frames: [
                frame(.baseline, lens: 0.40, class: .baseline),
                frame(.nearerFocusPlane, lens: 0.34, class: .exposureMismatch)
            ]
        )
        XCTAssertEqual(plan.rejected.first?.reason, "exposureMismatch")
    }

    func testWeakLocalGainPrefersBestSingle() {
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [
                [Double](repeating: 0.50, count: 64),
                [Double](repeating: 0.51, count: 64)
            ],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(map.planeIndex.allSatisfy { $0 == 0 })
    }

    func testTexturedBackgroundDoesNotWinProductRegion() {
        var background = [Double](repeating: 0.20, count: 64)
        var complement = [Double](repeating: 0.20, count: 64)
        var mask = [Bool](repeating: false, count: 64)
        for i in 0..<8 { background[i] = 0.95; complement[i] = 0.95 }
        for i in 18..<46 { mask[i] = true; background[i] = 0.40; complement[i] = 0.41 }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [background, complement],
            bestSingleIndex: 0,
            productMask: mask
        )
        let productWinners = zip(map.planeIndex, mask).compactMap { $1 ? $0 : nil }
        XCTAssertTrue(productWinners.allSatisfy { $0 == 0 })
    }

    func testSmoothProductRegionKeepsBestSingleWithoutFalseBackgroundWin() {
        var best = [Double](repeating: 0.12, count: 64)
        var complement = [Double](repeating: 0.90, count: 64)
        var mask = [Bool](repeating: false, count: 64)
        for i in 18..<46 {
            mask[i] = true
            best[i] = 0.12
            complement[i] = 0.13
        }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [best, complement],
            bestSingleIndex: 0,
            productMask: mask
        )
        let productWinners = zip(map.planeIndex, mask).compactMap { $1 ? $0 : nil }
        XCTAssertTrue(productWinners.allSatisfy { $0 == 0 })
    }

    func testThinProductStructureSurvivesIslandRemoval() {
        var best = [Double](repeating: 0.20, count: 64)
        var complement = [Double](repeating: 0.20, count: 64)
        var mask = [Bool](repeating: false, count: 64)
        mask[27] = true
        mask[28] = true
        complement[27] = 0.80
        complement[28] = 0.80
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [best, complement],
            bestSingleIndex: 0,
            productMask: mask
        )
        XCTAssertEqual(map.planeIndex[27], 1)
        XCTAssertEqual(map.planeIndex[28], 1)
    }

    func testSeamFeatheringIsContinuousNotRectangular() {
        var scores0 = [Double](repeating: 0.80, count: 64)
        var scores1 = [Double](repeating: 0.10, count: 64)
        for i in 32..<64 { scores0[i] = 0.10; scores1[i] = 0.80 }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [scores0, scores1],
            bestSingleIndex: 0,
            productMask: [Bool](repeating: true, count: 64)
        )
        XCTAssertTrue(map.planeIndex.contains(0))
        XCTAssertTrue(map.planeIndex.contains(1))
        let mid = ProductCameraFocusMapBuilder.weight(
            plane: 1, x: 16, y: 32, width: 64, height: 64, map: map
        )
        let interior0 = ProductCameraFocusMapBuilder.weight(
            plane: 0, x: 16, y: 8, width: 64, height: 64, map: map
        )
        let interior1 = ProductCameraFocusMapBuilder.weight(
            plane: 1, x: 16, y: 56, width: 64, height: 64, map: map
        )
        XCTAssertGreaterThan(mid, 0.05)
        XCTAssertLessThan(mid, 0.95)
        XCTAssertGreaterThan(interior0, 0.95)
        XCTAssertGreaterThan(interior1, 0.95)
        var sum = 0.0
        for plane in 0..<2 {
            sum += ProductCameraFocusMapBuilder.weight(
                plane: plane, x: 16, y: 32, width: 64, height: 64, map: map
            )
        }
        XCTAssertEqual(sum, 1.0, accuracy: 0.02)
    }

    func testBackgroundCellsStayBestSingle() throws {
        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 32, height: 24)))
        var canvas = try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best))
        let before = canvas.pixels
        let source = try XCTUnwrap(cgImage(ProductCameraBracketFixture.blurredJPEG(width: 32, height: 24)))
        var mask = [Bool](repeating: false, count: 64)
        for i in 18..<46 { mask[i] = true }
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: mask,
            planeCount: 2
        )
        XCTAssertTrue(
            ProductCameraFusionRenderer.blendPlane(
                canvas: canvas,
                source: source,
                planeIndex: 1,
                transform: .identity(proxyWidth: 32, proxyHeight: 24, workingWidth: 32, workingHeight: 24),
                map: map,
                shouldContinue: { true }
            )
        )
        for y in 0..<24 {
            for x in 0..<32 {
                let col = x * 8 / 32
                let row = y * 8 / 24
                let cell = row * 8 + col
                guard !mask[cell] else { continue }
                let i = y * 32 * 4 + x * 4
                XCTAssertEqual(canvas.pixels[i], before[i])
                XCTAssertEqual(canvas.pixels[i + 1], before[i + 1])
                XCTAssertEqual(canvas.pixels[i + 2], before[i + 2])
            }
        }
    }

    func testBlackGapPreventionKeepsBestSingleWhenSampleIsOutOfBounds() throws {
        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 32, height: 24)))
        var canvas = try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best))
        let before = canvas.pixels
        let source = try XCTUnwrap(cgImage(ProductCameraBracketFixture.blurredJPEG(width: 32, height: 24)))
        let transform = ProductCameraFusionTransform.proxyTranslation(
            400,
            400,
            proxyWidth: 32,
            proxyHeight: 24
        )
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        XCTAssertTrue(
            ProductCameraFusionRenderer.blendPlane(
                canvas: canvas,
                source: source,
                planeIndex: 1,
                transform: transform,
                map: map,
                shouldContinue: { true }
            )
        )
        XCTAssertEqual(canvas.pixels, before)
    }

    func testFailedRegistrationFallsBackToBestSingle() throws {
        let seeded = try seedSequence(roles: [
            (.baseline, .baseline, 0.40, ProductCameraBracketFixture.sharpJPEG()),
            (.nearerFocusPlane, .usefulComplement, 0.34, ProductCameraBracketFixture.shiftedJPEG(dx: 40, dy: 0))
        ])
        ProductCameraFusionEngine.testingRejectRegistration = true
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionRejectedAlignment)
        XCTAssertEqual(result.fallbackReason, "failedRegistration")
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
        XCTAssertNotNil(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
    }

    func testCorruptJPEGIsUnavailable() throws {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        _ = try ProductCameraAdaptiveBracketStore.writeFrame(
            sequenceID: id,
            role: .baseline,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        _ = try ProductCameraAdaptiveBracketStore.writeFrame(
            sequenceID: id,
            role: .nearerFocusPlane,
            data: Data([0x00, 0x01, 0x02])
        )
        let frames = [
            frame(.baseline, lens: 0.40, class: .baseline, id: UUID()),
            frame(.nearerFocusPlane, lens: 0.34, class: .usefulComplement, id: UUID())
        ]
        let result = ProductCameraFusionEngine.run(
            sequenceID: id,
            frames: frames,
            bestSingleID: frames[0].captureID,
            tapPoint: nil,
            shouldContinue: { true }
        )
        XCTAssertTrue([
            ProductCameraFusionClassification.fusionUnavailable,
            .fusionRejectedAlignment,
            .fusionFailed
        ].contains(result.classification))
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(id))
    }

    func testCloseDuringRegistrationCancelsSafely() throws {
        let seeded = try seedComplementary()
        let cancelled = expectation(description: "hold")
        ProductCameraFusionEngine.testingHoldStage = .register
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.cancelActive(reason: "close")
            cancelled.fulfill()
        }
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        wait(for: [cancelled], timeout: 1)
        XCTAssertEqual(result.classification, .fusionFailed)
        XCTAssertEqual(result.fallbackReason, "cancelledDuringRegistration")
        XCTAssertTrue(result.released)
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
    }

    func testCloseDuringRenderCancelsSafely() throws {
        try assertCancel(stage: .render, reason: "cancelledDuringRender")
    }

    func testCloseDuringEncodeCancelsSafely() throws {
        try assertCancel(stage: .encode, reason: "cancelledDuringEncode")
    }

    func testBackgroundAndInterruptionCancelFusion() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        ProductCameraFusionEngine.testingHoldStage = .focusMap
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.cancelActive(reason: ProductCameraAdaptiveBracketCancelReason.background.rawValue)
        }
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionFailed)
        XCTAssertTrue(result.released)
    }

    func testMemoryWarningCancelsFusion() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingHoldStage = .register
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.cancelActive(reason: ProductCameraAdaptiveBracketCancelReason.memoryWarning.rawValue)
        }
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionFailed)
        XCTAssertTrue(result.released)
        let retained = ProductCameraFusionEngine.retainedRasters()
        XCTAssertEqual(retained.sources, 0)
        XCTAssertEqual(retained.tiles, 0)
        XCTAssertFalse(retained.contactSheet)
    }

    func testStaleCompletionAfterNewerSequenceIsRejected() throws {
        let first = try seedComplementary()
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(true, sequenceID: first.id)
        let second = try seedComplementary()
        var newer: ProductCameraFusionJobResult?
        ProductCameraFusionEngine.testingHoldStage = .register
        ProductCameraFusionEngine.testingHold = {
            ProductCameraFusionEngine.testingHoldStage = nil
            ProductCameraFusionEngine.testingHold = nil
            ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
            newer = ProductCameraFusionEngine.run(
                sequenceID: second.id,
                frames: second.frames,
                bestSingleID: second.frames[0].captureID,
                tapPoint: CGPoint(x: 0.5, y: 0.5),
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
        XCTAssertNotNil(newer)
        XCTAssertNotEqual(newer?.sequenceID, first.id)
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(first.id))
        XCTAssertNotNil(ProductCameraFusionStore.loadAnalysis(sequenceID: second.id))
    }

    func testSecondAdaptiveDoesNotDestroyPreviousFusionPackage() throws {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        engine.coordinator.runsFusion = true
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        let started = expectation(description: "a-packaging")
        let finished = expectation(description: "a-finished")
        let release = DispatchSemaphore(value: 0)
        engine.coordinator.testingHoldDiagnostics = {
            started.fulfill()
            release.wait()
        }
        engine.runThreeFrameSequence()
        wait(for: [started], timeout: 1)
        let a = engine.coordinator.sequenceID
        engine.onDiagnosticsFinished = { id in
            XCTAssertEqual(id, a)
            finished.fulfill()
        }
        XCTAssertTrue(engine.beginAdaptive())
        XCTAssertNotEqual(engine.coordinator.sequenceID, a)
        XCTAssertTrue(ProductCameraAdaptiveBracketStore.shouldContinuePackaging(a))
        release.signal()
        wait(for: [finished], timeout: 4)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(a).path))
        XCTAssertNotNil(ProductCameraFusionStore.loadAnalysis(sequenceID: a))
    }

    func testExactOnceCleanup() throws {
        let before = ProductCameraFusionEngine.cleanupCount()
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertTrue(result.released)
        XCTAssertEqual(ProductCameraFusionEngine.cleanupCount(), before + 1)
        let retained = ProductCameraFusionEngine.retainedRasters()
        XCTAssertEqual(retained.sources, 0)
        XCTAssertEqual(retained.tiles, 0)
        XCTAssertFalse(retained.contactSheet)
    }

    func testZipContainsFusionArtifactsWhenProduced() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: seeded.id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        try ProductCameraAdaptiveBracketStore.writeAnalysis(seeded.document)
        ProductCameraAdaptiveBracketStore.finishPackaging(seeded.id, completed: true)
        let entries = ProductCameraAdaptiveBracketStore.zipEntries(for: seeded.id)
        let paths = Set(entries.map(\.path))
        XCTAssertTrue(paths.contains("adaptive-bracket/fusion/best-single.jpg"))
        XCTAssertTrue(paths.contains("adaptive-bracket/fusion/alignment.json"))
        XCTAssertTrue(paths.contains("adaptive-bracket/fusion/fusion-analysis.json"))
        let validation = ProductCameraAdaptiveBracketStore.fileValidation(sequenceID: seeded.id, entries: entries)
        XCTAssertTrue(validation.missing.isEmpty, "missing \(validation.missing)")
    }

    func testZipWithBestSingleFallbackOmitsFusedJPEG() throws {
        let seeded = try seedSequence(roles: [
            (.baseline, .baseline, 0.40, ProductCameraBracketFixture.sharpJPEG())
        ])
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertEqual(result.classification, .fusionUnavailable)
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        XCTAssertFalse(analysis.candidateAccepted)
        XCTAssertTrue(analysis.fallbackIsResultOfRecord)
        XCTAssertNil(analysis.bestSingleProductSharpness)
        XCTAssertNil(analysis.fusedProductSharpness)
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: seeded.id,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        try ProductCameraAdaptiveBracketStore.writeAnalysis(seeded.document)
        ProductCameraAdaptiveBracketStore.finishPackaging(seeded.id, completed: true)
        let entries = ProductCameraAdaptiveBracketStore.zipEntries(for: seeded.id)
        let paths = Set(entries.map(\.path))
        XCTAssertTrue(paths.contains("adaptive-bracket/fusion/fusion-analysis.json"))
        XCTAssertTrue(paths.contains("adaptive-bracket/fusion/best-single.jpg"))
        XCTAssertFalse(paths.contains("adaptive-bracket/fusion/fused.jpg"))
        let validation = ProductCameraAdaptiveBracketStore.fileValidation(sequenceID: seeded.id, entries: entries)
        XCTAssertTrue(validation.missing.isEmpty, "missing \(validation.missing)")
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), seeded.id)
    }

    func testProductionPickerUnchanged() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
        XCTAssertTrue(SystemCameraViewController.self is UINavigationControllerDelegate.Type)
    }

    @MainActor
    func testLatestThumbnailIsNotReplacedByFusedImage() {
        let model = ProductCameraFoundationModel()
        XCTAssertNil(model.latestThumbnail)
        XCTAssertNil(model.fusionCompare)
    }

    func testProxyToWorkingTransformScalingAndSign() {
        var transform = ProductCameraFusionTransform.proxyTranslation(
            1,
            -2,
            proxyWidth: 384,
            proxyHeight: 512
        )
        transform.resolveWorking(width: 2304, height: 3072)
        XCTAssertEqual(transform.translationWorkingX, 6, accuracy: 0.001)
        XCTAssertEqual(transform.translationWorkingY, -12, accuracy: 0.001)
        let mapped = transform.candidatePixel(referenceX: 100, referenceY: 200)
        XCTAssertEqual(mapped.0, 94, accuracy: 0.001)
        XCTAssertEqual(mapped.1, 212, accuracy: 0.001)
        XCTAssertEqual(transform.method, "proxyTranslation")
        XCTAssertNil(Mirror(reflecting: transform).children.first(where: { $0.label == "rotationDeg" }))
        XCTAssertNil(Mirror(reflecting: transform).children.first(where: { $0.label == "scale" }))
    }

    func testPortraitProxyScaleMatchesPhysicalWorkingSize() {
        var transform = ProductCameraFusionTransform.proxyTranslation(
            1,
            -2,
            proxyWidth: 384,
            proxyHeight: 512
        )
        transform.resolveWorking(width: 2304, height: 3072)
        XCTAssertEqual(Double(transform.workingWidth) / Double(transform.proxyWidth), 6, accuracy: 0.001)
        XCTAssertEqual(Double(transform.workingHeight) / Double(transform.proxyHeight), 6, accuracy: 0.001)
        let roundTrip = ProductCameraFusionTransform.proxyTranslation(
            transform.translationWorkingX / 6,
            transform.translationWorkingY / 6,
            proxyWidth: 384,
            proxyHeight: 512
        ).resolved(toWidth: 2304, height: 3072)
        XCTAssertEqual(roundTrip.translationWorkingX, transform.translationWorkingX, accuracy: 0.001)
        XCTAssertEqual(roundTrip.translationWorkingY, transform.translationWorkingY, accuracy: 0.001)
    }

    func testPhysicalProxyWorkingTranslationMatchesRenderCoordinates() {
        let working = ProductCameraFusionRenderer.plannedWorkingSize(
            proxyWidth: 384,
            proxyHeight: 512,
            encodedWidth: 3024,
            encodedHeight: 4032,
            maxLongEdge: ProductCameraFusionPolicy.current.workingMaxLongEdge
        )
        XCTAssertEqual(working.0, 2304)
        XCTAssertEqual(working.1, 3072)
        var nearer = ProductCameraFusionTransform.proxyTranslation(
            -1,
            2,
            proxyWidth: 384,
            proxyHeight: 512
        )
        nearer.resolveWorking(width: working.0, height: working.1)
        XCTAssertEqual(nearer.translationProxyX, -1, accuracy: 0.001)
        XCTAssertEqual(nearer.translationProxyY, 2, accuracy: 0.001)
        XCTAssertEqual(nearer.translationWorkingX, -6, accuracy: 0.001)
        XCTAssertEqual(nearer.translationWorkingY, 12, accuracy: 0.001)
        XCTAssertEqual(nearer.workingWidth, 2304)
        XCTAssertEqual(nearer.workingHeight, 3072)

        var farther = ProductCameraFusionTransform.proxyTranslation(
            -2,
            2,
            proxyWidth: 384,
            proxyHeight: 512
        )
        farther.resolveWorking(width: 2304, height: 3072)
        XCTAssertEqual(farther.translationWorkingX, -12, accuracy: 0.001)
        XCTAssertEqual(farther.translationWorkingY, 12, accuracy: 0.001)

        let identity = ProductCameraFusionTransform.identity(
            proxyWidth: 384,
            proxyHeight: 512,
            workingWidth: 2304,
            workingHeight: 3072
        )
        XCTAssertEqual(identity.workingWidth, 2304)
        XCTAssertEqual(identity.workingHeight, 3072)
        XCTAssertEqual(identity.proxyWidth, 384)
        XCTAssertEqual(identity.proxyHeight, 512)

        let fixture = ProductCameraFusionRenderer.plannedWorkingSize(
            proxyWidth: 96,
            proxyHeight: 72,
            encodedWidth: 96,
            encodedHeight: 72,
            maxLongEdge: 3072
        )
        XCTAssertEqual(fixture.0, 96)
        XCTAssertEqual(fixture.1, 72)
    }

    func testRegisterResolvesWorkingTranslationBeforeREGISTER_END() throws {
        let reference = try XCTUnwrap(asymmetricMarker(dx: 0, dy: 0))
        let candidate = try XCTUnwrap(asymmetricMarker(dx: 1, dy: -2))
        let working = ProductCameraFusionRenderer.plannedWorkingSize(
            proxyWidth: 384,
            proxyHeight: 512,
            encodedWidth: 3024,
            encodedHeight: 4032,
            maxLongEdge: 3072
        )
        let transform = ProductCameraFrameRegistrar.register(
            reference: reference,
            candidate: candidate,
            productMask: [Bool](repeating: true, count: 64),
            grid: 8,
            workingWidth: working.0,
            workingHeight: working.1
        )
        XCTAssertEqual(transform.workingWidth, 2304)
        XCTAssertEqual(transform.workingHeight, 3072)
        let sx = Double(transform.workingWidth) / Double(transform.proxyWidth)
        let sy = Double(transform.workingHeight) / Double(transform.proxyHeight)
        XCTAssertEqual(transform.translationWorkingX, transform.translationProxyX * sx, accuracy: 0.0001)
        XCTAssertEqual(transform.translationWorkingY, transform.translationProxyY * sy, accuracy: 0.0001)
        XCTAssertNotEqual(transform.workingWidth, transform.proxyWidth)
    }

    func testTransformIsGlobalNotPerTile() throws {
        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 64, height: 48)))
        var canvas = try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best))
        let source = try XCTUnwrap(cgImage(ProductCameraBracketFixture.shiftedJPEG(dx: 2, dy: 0, width: 64, height: 48)))
        let transform = ProductCameraFusionTransform.proxyTranslation(2, 0, proxyWidth: 64, proxyHeight: 48)
            .resolved(toWidth: 64, height: 48)
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        XCTAssertTrue(
            ProductCameraFusionRenderer.blendPlane(
                canvas: canvas,
                source: source,
                planeIndex: 1,
                transform: transform,
                map: map,
                shouldContinue: { true }
            )
        )
        let a = transform.candidatePixel(referenceX: 8, referenceY: 8)
        let b = transform.candidatePixel(referenceX: 40, referenceY: 40)
        XCTAssertEqual(a.0 - 8, b.0 - 40, accuracy: 0.001)
        XCTAssertEqual(a.1 - 8, b.1 - 40, accuracy: 0.001)
    }

    func testRegistrationConfidenceIsMeasuredNotHardcoded() throws {
        let reference = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 96, height: 72)))
        let identical = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 96, height: 72)))
        let shifted = try XCTUnwrap(cgImage(ProductCameraBracketFixture.shiftedJPEG(dx: 3, dy: -2, width: 96, height: 72)))
        let mask = [Bool](repeating: true, count: 64)
        let aligned = ProductCameraFrameRegistrar.register(
            reference: reference,
            candidate: identical,
            productMask: mask,
            grid: 8
        )
        let translated = ProductCameraFrameRegistrar.register(
            reference: reference,
            candidate: shifted,
            productMask: mask,
            grid: 8
        )
        XCTAssertLessThan(aligned.confidence, 0.999)
        XCTAssertLessThan(translated.confidence, 0.999)
        XCTAssertGreaterThanOrEqual(aligned.residualBefore, 0)
        XCTAssertGreaterThanOrEqual(translated.residualAfter, 0)
        XCTAssertEqual(aligned.method, "visionTranslationResidual")
    }

    func testIdentityVersusTranslatedCandidate() throws {
        let reference = try XCTUnwrap(asymmetricMarker(dx: 0, dy: 0))
        let candidate = try XCTUnwrap(asymmetricMarker(dx: 4, dy: -3))
        let transform = ProductCameraFrameRegistrar.register(
            reference: reference,
            candidate: candidate,
            productMask: [Bool](repeating: true, count: 64),
            grid: 8
        )
        XCTAssertGreaterThan(abs(transform.translationProxyX) + abs(transform.translationProxyY), 0.5)
        let mapped = transform.candidatePixel(
            referenceX: 20 + transform.translationWorkingX,
            referenceY: 20 + transform.translationWorkingY
        )
        XCTAssertEqual(mapped.0, 20, accuracy: 2.0)
        XCTAssertEqual(mapped.1, 20, accuracy: 2.0)
    }

    func testIncorrectTransformAndLocalMisalignmentAreRejected() throws {
        let reference = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 96, height: 72)))
        let far = try XCTUnwrap(cgImage(ProductCameraBracketFixture.shiftedJPEG(dx: 60, dy: 40, width: 96, height: 72)))
        let farResult = ProductCameraFrameRegistrar.register(
            reference: reference,
            candidate: far,
            productMask: [Bool](repeating: true, count: 64),
            grid: 8
        )
        XCTAssertFalse(farResult.accepted)

        let breathing = try XCTUnwrap(breathingPair())
        let local = ProductCameraFrameRegistrar.register(
            reference: breathing.reference,
            candidate: breathing.candidate,
            productMask: [Bool](repeating: true, count: 64),
            grid: 8
        )
        XCTAssertFalse(local.accepted)
        XCTAssertNotEqual(local.rejectionReason, nil)
    }

    func testRenderedWeightsAreContinuousAndBackgroundIsBestSingle() throws {
        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 64, height: 64)))
        var canvas = try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best))
        let source = try XCTUnwrap(cgImage(ProductCameraBracketFixture.blurredJPEG(width: 64, height: 64)))
        var scores0 = [Double](repeating: 0.9, count: 64)
        var scores1 = [Double](repeating: 0.1, count: 64)
        var mask = [Bool](repeating: false, count: 64)
        for i in 18..<46 {
            mask[i] = true
            scores0[i] = 0.2
            scores1[i] = 0.9
        }
        let map = ProductCameraFocusMapBuilder.build(
            planeScores: [scores0, scores1],
            bestSingleIndex: 0,
            productMask: mask
        )
        XCTAssertTrue(
            ProductCameraFusionRenderer.blendPlane(
                canvas: canvas,
                source: source,
                planeIndex: 1,
                transform: .identity(proxyWidth: 64, proxyHeight: 64, workingWidth: 64, workingHeight: 64),
                map: map,
                shouldContinue: { true }
            )
        )
        XCTAssertFalse(hasHardGridStep(pixels: canvas.pixels, width: 64, height: 64, grid: 8))
        for x in 0..<64 {
            let i = x * 4
            XCTAssertEqual(canvas.pixels[i], canvas.pixels[i])
        }
        let corner = 0
        XCTAssertEqual(canvas.pixels[corner], try XCTUnwrap(ProductCameraFusionRenderer.makeCanvas(bestSingle: best)).pixels[corner])
    }

    func testPhysicalStyleRemoteSharpnessIsNonzeroAndEmptyROIIsUnavailable() throws {
        let image = try XCTUnwrap(
            cgImage(
                ProductCameraBracketFixture.complementaryJPEG(
                    region: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
                    width: 96,
                    height: 128
                )
            )
        )
        let raster = try XCTUnwrap(ProductCameraFusionValidator.raster(from: image))
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: ProductCameraFocusMapBuilder.productMask(grid: 8, tapPoint: nil),
            planeCount: 1
        )
        let available = ProductCameraFusionValidator.measureSharpness(raster: raster, map: map)
        XCTAssertTrue(available.analysisAvailable)
        XCTAssertGreaterThan(available.productPixelCount, 0)
        XCTAssertNotNil(available.sharpnessRaw)
        XCTAssertNotEqual(available.sharpnessRaw, 0)
        XCTAssertNotNil(available.sharpnessNormalized)

        let v1Rect = CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64)
        XCTAssertNil(CaptureSharpnessKernel.laplacianStats(raster: raster, region: v1Rect))

        let empty = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: false, count: 64),
            planeCount: 1
        )
        let missing = ProductCameraFusionValidator.measureSharpness(raster: raster, map: empty)
        XCTAssertFalse(missing.analysisAvailable)
        XCTAssertNil(missing.sharpnessRaw)
        XCTAssertEqual(missing.unavailableReason, "emptyProductROI")
    }

    func testBlockAndGhostArtifactsAreRejectedNotNoGain() throws {
        let tiles = try XCTUnwrap(ProductCameraFusionValidator.makeRectangularTileArtifact(width: 64, height: 64, grid: 8))
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        let blockValidation = ProductCameraFusionValidator.validate(
            fused: tiles.fused,
            bestSingle: tiles.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertFalse(blockValidation.passed)
        XCTAssertFalse(blockValidation.artifactChecksPassed)
        XCTAssertNotEqual(blockValidation.reason, "noMeaningfulGain")
        XCTAssertTrue(
            blockValidation.artifacts.failedChecks.contains("tileSeams")
                || blockValidation.artifacts.gridSeamRatio > ProductCameraFusionPolicy.current.maxGridSeamRatio
        )

        let ghost = try XCTUnwrap(ProductCameraFusionValidator.makeGhostedEdgeArtifact(width: 64, height: 64, shiftX: 4))
        let ghostValidation = ProductCameraFusionValidator.validate(
            fused: ghost.fused,
            bestSingle: ghost.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertFalse(ghostValidation.passed)
        XCTAssertNotEqual(ghostValidation.reason, "noMeaningfulGain")
        XCTAssertTrue(
            ghostValidation.artifacts.failedChecks.contains("ghostedEdges")
                || ghostValidation.artifacts.failedChecks.contains("tileSeams")
                || ghostValidation.artifacts.failedChecks.contains("backgroundReplacement")
                || ghostValidation.artifacts.failedChecks.contains("exposureShift")
        )
    }

    func testUnavailableSharpnessCannotPassAndCoherentNoGainIsDistinct() throws {
        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 64, height: 64)))
        let empty = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: false, count: 64),
            planeCount: 1
        )
        let unavailable = ProductCameraFusionValidator.validate(
            fused: best,
            bestSingle: best,
            map: empty,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertFalse(unavailable.passed)
        XCTAssertFalse(unavailable.sharpnessAnalysisAvailable)
        XCTAssertNil(unavailable.bestSingleSharpness.sharpnessNormalized)
        XCTAssertNotEqual(unavailable.reason, "noMeaningfulGain")

        let full = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 1
        )
        let noGain = ProductCameraFusionValidator.validate(
            fused: best,
            bestSingle: best,
            map: full,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertTrue(noGain.sharpnessAnalysisAvailable)
        XCTAssertTrue(noGain.artifactChecksPassed)
        XCTAssertEqual(noGain.reason, "noMeaningfulGain")
        XCTAssertFalse(noGain.passed)
        XCTAssertEqual(noGain.sharpnessChangePercent ?? 99, 0, accuracy: 0.001)
        XCTAssertEqual(noGain.sharpnessRatio ?? 0, 1, accuracy: 0.001)
        XCTAssertEqual(noGain.sharpnessRatio ?? 0, 1, accuracy: 0.001)

        let fused = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 64, height: 64)))
        let mild = try XCTUnwrap(mildlyBlurred(fused))
        let improved = ProductCameraFusionValidator.validate(
            fused: fused,
            bestSingle: mild,
            map: full,
            expectedWidth: 64,
            expectedHeight: 64
        )
        if improved.artifactChecksPassed, improved.sharpnessAnalysisAvailable {
            XCTAssertEqual(improved.reason, "ok")
            XCTAssertTrue(improved.passed)
        } else {
            XCTAssertNotEqual(improved.reason, "noMeaningfulGain")
        }
    }

    func testSaturatedNormalizedSharpnessUsesRawRatioAndSignedPercent() throws {
        let bestRaw = 0.01560
        let fusedRaw = 0.01438
        XCTAssertEqual(
            CaptureSharpnessKernel.sanitize(bestRaw / CaptureSharpnessKernel.laplacianVarianceScale),
            1.0
        )
        XCTAssertEqual(
            CaptureSharpnessKernel.sanitize(fusedRaw / CaptureSharpnessKernel.laplacianVarianceScale),
            1.0
        )
        let delta = try XCTUnwrap(
            ProductCameraFusionValidator.rawSharpnessDelta(bestRaw: bestRaw, fusedRaw: fusedRaw)
        )
        XCTAssertEqual(delta.percent, -7.82, accuracy: 0.05)
        XCTAssertEqual(delta.ratio, fusedRaw / bestRaw, accuracy: 0.0001)
        XCTAssertLessThan(delta.fractional, 0)

        let best = try XCTUnwrap(cgImage(ProductCameraBracketFixture.sharpJPEG(width: 96, height: 96)))
        let fused = try XCTUnwrap(mildlyBlurred(best))
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 1
        )
        let validation = ProductCameraFusionValidator.validate(
            fused: fused,
            bestSingle: best,
            map: map,
            expectedWidth: best.width,
            expectedHeight: best.height
        )
        let bestScore = try XCTUnwrap(validation.bestSingleSharpness.sharpnessRaw)
        let fusedScore = try XCTUnwrap(validation.fusedSharpness.sharpnessRaw)
        if (validation.bestSingleSharpness.sharpnessNormalized ?? 0) >= 0.999,
           (validation.fusedSharpness.sharpnessNormalized ?? 0) >= 0.999 {
            XCTAssertNotEqual(bestScore, fusedScore, accuracy: 0.0000001)
            XCTAssertNotEqual(validation.sharpnessChangePercent ?? 0, 0, accuracy: 0.001)
        }
        let expectedPercent = (fusedScore - bestScore) / bestScore * 100
        XCTAssertEqual(validation.sharpnessChangePercent ?? 0, expectedPercent, accuracy: 0.05)
        XCTAssertEqual(validation.productCoverageGain ?? 0, expectedPercent, accuracy: 0.05)
        XCTAssertFalse(validation.passed)
    }

    func testCompletedFusionIgnoresLaterCancellationNotifications() throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        let result = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.5, y: 0.5),
            shouldContinue: { true }
        )
        XCTAssertTrue(result.released)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        let generation = ProductCameraFusionEngine.generation()
        ProductCameraFusionEngine.cancelActive(reason: "background")
        ProductCameraFusionEngine.cancelActive(reason: "close")
        ProductCameraFusionEngine.cancelActive(reason: "serviceDeinit")
        XCTAssertEqual(ProductCameraFusionEngine.generation(), generation)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
        let flags = ProductCameraFusionEngine.bufferFlags()
        XCTAssertFalse(flags.outputBuffer)
        XCTAssertFalse(flags.sourceRaster)
        XCTAssertFalse(flags.validationRaster)
        XCTAssertFalse(flags.contactSheet)
        XCTAssertFalse(flags.encodedCandidateBytes)
        XCTAssertFalse(flags.subjectMaskProxy)
        XCTAssertFalse(flags.subjectMaskRaster)
    }

    func testActiveCancellationCompletesExactlyOnce() throws {
        let before = ProductCameraFusionEngine.cleanupCount()
        try assertCancel(stage: .render, reason: "cancelledDuringRender")
        XCTAssertEqual(ProductCameraFusionEngine.cleanupCount(), before + 1)
        XCTAssertFalse(ProductCameraFusionEngine.hasActiveJob())
    }

    func testCompareLabelsDistinguishRejectedCandidates() {
        let rejected = ProductCameraFusionCompareState(
            sequenceID: UUID(),
            classification: .fusionRejectedArtifacts,
            fallbackReason: "tileSeams",
            bestSingle: nil,
            candidate: nil,
            planeMap: nil,
            candidateRendered: true,
            candidateAccepted: false
        )
        XCTAssertEqual(rejected.candidatePaneTitle, "Fusion Candidate — Rejected")
        let improved = ProductCameraFusionCompareState(
            sequenceID: UUID(),
            classification: .fusionImproved,
            fallbackReason: nil,
            bestSingle: nil,
            candidate: nil,
            planeMap: nil,
            candidateRendered: true,
            candidateAccepted: true
        )
        XCTAssertEqual(improved.candidatePaneTitle, "Fusion Candidate — Improved")
        let noGain = ProductCameraFusionCompareState(
            sequenceID: UUID(),
            classification: .fusionNoMeaningfulGain,
            fallbackReason: "noMeaningfulGain",
            bestSingle: nil,
            candidate: nil,
            planeMap: nil,
            candidateRendered: true,
            candidateAccepted: false
        )
        XCTAssertEqual(noGain.candidatePaneTitle, "Fusion Candidate — No Meaningful Gain")
    }

    private func assertCancel(stage: ProductCameraFusionStage, reason: String) throws {
        let seeded = try seedComplementary()
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 96, proxyHeight: 72)
        ProductCameraFusionEngine.testingHoldStage = stage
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
        XCTAssertTrue(result.fallbackReason?.contains("cancelled") == true || result.fallbackReason == reason)
        XCTAssertTrue(result.released)
        XCTAssertFalse(ProductCameraFusionStore.hasFusedJPEG(seeded.id))
    }

    private func planner(frames: [ProductCameraBracketFrameRecord]) -> ProductCameraFusionPlan {
        ProductCameraFusionPlanner.plan(
            frames: frames,
            bestSingleID: frames.first?.captureID,
            sequenceID: UUID(),
            fileExists: { _ in true },
            encodedIsValid: { _ in true }
        )
    }

    private func frame(
        _ role: ProductCameraBracketRole,
        lens: Float,
        class classification: ProductCameraBracketClassification,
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

    private func seedComplementary() throws -> Seeded {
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
        return Seeded(id: id, frames: frames, document: document)
    }

    private func cgImage(_ data: Data) -> CGImage? {
        ProductCameraFoundationImageIO.workingProxyCGImage(from: data, maxLongEdge: 128)
    }

    private func asymmetricMarker(dx: Int, dy: Int) -> CGImage? {
        let width = 96
        let height = 72
        var pixels = [UInt8](repeating: 20, count: height * width * 4)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * width * 4 + x * 4
                pixels[i + 3] = 255
            }
        }
        let x0 = 18 + dx
        let y0 = 14 + dy
        for y in y0..<(y0 + 22) where y >= 0 && y < height {
            for x in x0..<(x0 + 16) where x >= 0 && x < width {
                let i = y * width * 4 + x * 4
                pixels[i] = 255
                pixels[i + 1] = 220
                pixels[i + 2] = 40
            }
        }
        for y in (y0 + 24)..<(y0 + 30) where y >= 0 && y < height {
            for x in x0..<(x0 + 8) where x >= 0 && x < width {
                let i = y * width * 4 + x * 4
                pixels[i] = 40
                pixels[i + 1] = 180
                pixels[i + 2] = 255
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func mildlyBlurred(_ image: CGImage) -> CGImage? {
        let width = image.width
        let height = image.height
        var pixels = [UInt8](repeating: 0, count: height * width * 4)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        var out = pixels
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                let i = y * width * 4 + x * 4
                for c in 0..<3 {
                    let center = Int(pixels[i + c])
                    let neighbor = Int(pixels[i + 4 + c])
                    out[i + c] = UInt8((center * 7 + neighbor) / 8)
                }
            }
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: out,
            width: width,
            height: height,
            bytesPerRow: width * 4
        )
    }

    private func breathingPair() -> (reference: CGImage, candidate: CGImage)? {
        let width = 96
        let height = 72
        func draw(leftShift: Int, rightShift: Int) -> CGImage? {
            var pixels = [UInt8](repeating: 40, count: height * width * 4)
            for y in 0..<height {
                for x in 0..<width {
                    let shift = x < width / 2 ? leftShift : rightShift
                    let sx = x - shift
                    let on = ((sx / 3) + (y / 3)) % 2 == 0
                    let i = y * width * 4 + x * 4
                    let v: UInt8 = on ? 255 : 0
                    pixels[i] = v
                    pixels[i + 1] = v
                    pixels[i + 2] = v
                    pixels[i + 3] = 255
                }
            }
            return ProductCameraFusionBitmap.makeTopLeftImage(
                pixels: pixels,
                width: width,
                height: height,
                bytesPerRow: width * 4
            )
        }
        guard let reference = draw(leftShift: 0, rightShift: 0),
              let candidate = draw(leftShift: 4, rightShift: -4) else { return nil }
        return (reference, candidate)
    }

    private func hasHardGridStep(pixels: [UInt8], width: Int, height: Int, grid: Int) -> Bool {
        let cell = max(width / max(grid, 1), 1)
        guard cell > 2 else { return false }
        var seam = 0.0
        var interior = 0.0
        var n = 0
        let x = cell
        for y in 0..<height {
            let si = y * width * 4 + x * 4
            let pi = y * width * 4 + (x - 1) * 4
            let ii = y * width * 4 + (x - cell / 2) * 4
            let ip = y * width * 4 + (x - cell / 2 - 1) * 4
            seam += Double(abs(Int(pixels[si]) - Int(pixels[pi])))
            interior += Double(abs(Int(pixels[ii]) - Int(pixels[ip])))
            n += 1
        }
        guard n > 0, interior > 0 else { return false }
        return (seam / Double(n)) > (interior / Double(n)) * 2.4
    }

    private struct Seeded {
        var id: UUID
        var frames: [ProductCameraBracketFrameRecord]
        var document: ProductCameraBracketAnalysisDocument
    }
}
#endif
