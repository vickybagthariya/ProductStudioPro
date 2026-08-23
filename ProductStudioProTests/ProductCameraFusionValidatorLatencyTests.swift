#if DEBUG
import CoreGraphics
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionValidatorLatencyTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionValidator.resetTestingCounters()
        ProductCameraFusionEngine.resetTestingHooks()
    }

    override func tearDown() {
        ProductCameraFusionValidator.resetTestingCounters()
        ProductCameraFusionEngine.resetTestingHooks()
        super.tearDown()
    }

    func testValidatorReceivesOnlyProxySizedRasters() throws {
        let pair = try XCTUnwrap(solidPair(width: 384, height: 512, best: 90, fused: 96))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 192, height: 256))
        _ = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 384,
            expectedHeight: 512
        )
        let context = try XCTUnwrap(ProductCameraFusionValidator.testingLastContext)
        XCTAssertEqual(context.width, 384)
        XCTAssertEqual(context.height, 512)
        XCTAssertEqual(context.fused.originalPixelWidth, 384)
        XCTAssertEqual(context.fused.originalPixelHeight, 512)
        XCTAssertEqual(context.best.originalPixelWidth, 384)
        XCTAssertEqual(context.best.originalPixelHeight, 512)
        XCTAssertEqual(context.subjectMask.count, 384 * 512)
        XCTAssertEqual(context.absDelta.count, 384 * 512)
        XCTAssertLessThanOrEqual(max(context.width, context.height), ProductCameraFusionPolicy.current.validationProxyMaxLongEdge)
        XCTAssertNotEqual(context.width, 2304)
        XCTAssertNotEqual(context.height, 3072)
        XCTAssertNotEqual(context.fused.originalPixelWidth, 4032)
    }

    func testHelpersDoNotExpandProxyDimensions() throws {
        let pair = try XCTUnwrap(solidPair(width: 96, height: 128, best: 80, fused: 90))
        let image = pair.fused
        let raster = try XCTUnwrap(ProductCameraFusionValidator.raster(from: image))
        XCTAssertEqual(raster.width, 96)
        XCTAssertEqual(raster.height, 128)
        XCTAssertEqual(raster.originalPixelWidth, 96)
        XCTAssertEqual(raster.originalPixelHeight, 128)
        XCTAssertEqual(raster.luminance.count, 96 * 128)
    }

    func testPreparedLumaMaskAndDeltaAreReusedOncePerValidation() throws {
        let pair = try XCTUnwrap(solidPair(width: 96, height: 96, best: 88, fused: 92))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 48, height: 48))
        ProductCameraFusionValidator.resetTestingCounters()
        _ = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 96,
            expectedHeight: 96
        )
        XCTAssertEqual(ProductCameraFusionValidator.testingLumaExtractCount, 2)
        XCTAssertEqual(
            ProductCameraFusionValidator.testingSubjectMaskMaterializations,
            1,
            "ghost/background/sharpness must not resample the subject mask per pixel"
        )
        let context = try XCTUnwrap(ProductCameraFusionValidator.testingLastContext)
        XCTAssertEqual(context.absDelta.count, context.pixelCount)
        XCTAssertEqual(context.dilatedSubject.count, context.pixelCount)
        XCTAssertTrue(context.usesSubjectRaster)
    }

    func testCancellationInterruptsSharpnessTileLoop() throws {
        let image = try XCTUnwrap(checker(width: 128, height: 128, low: 70, high: 200))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 64, height: 64))
        ProductCameraFusionValidator.resetTestingCounters()
        let validation = ProductCameraFusionValidator.validate(
            fused: image,
            bestSingle: image,
            map: map,
            expectedWidth: 128,
            expectedHeight: 128,
            shouldContinue: { ProductCameraFusionValidator.testingCollapseTiles < 2 }
        )
        XCTAssertEqual(validation.reason, "cancelled")
        XCTAssertFalse(validation.passed)
        XCTAssertGreaterThan(ProductCameraFusionValidator.testingCollapseTiles, 0)
        XCTAssertLessThan(ProductCameraFusionValidator.testingCollapseTiles, 9)
    }

    func testCancellationInterruptsGhostArtifactLoop() throws {
        let pair = try XCTUnwrap(ProductCameraFusionValidator.makeGhostedEdgeArtifact(width: 192, height: 192, shiftX: 5))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 96, height: 96))
        ProductCameraFusionValidator.resetTestingCounters()
        let validation = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 192,
            expectedHeight: 192,
            shouldContinue: { ProductCameraFusionValidator.testingGhostRows < 4 }
        )
        XCTAssertEqual(validation.reason, "cancelled")
        XCTAssertFalse(validation.passed)
        XCTAssertGreaterThan(ProductCameraFusionValidator.testingGhostRows, 0)
        XCTAssertLessThan(ProductCameraFusionValidator.testingGhostRows, 192 - 4)
    }

    func testRepeatedValidationIsNumericallyStable() throws {
        let pair = try XCTUnwrap(ProductCameraFusionValidator.makeGhostedEdgeArtifact(width: 64, height: 64, shiftX: 4))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 32, height: 32))
        let first = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        let second = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertEqual(first.reason, second.reason)
        XCTAssertEqual(first.passed, second.passed)
        XCTAssertEqual(first.artifacts.failedChecks, second.artifacts.failedChecks)
        XCTAssertEqual(first.artifacts.ghostEdgeScore, second.artifacts.ghostEdgeScore, accuracy: 1e-12)
        XCTAssertEqual(first.artifacts.gridSeamRatio, second.artifacts.gridSeamRatio, accuracy: 1e-12)
        XCTAssertEqual(first.artifacts.blackGapPercent, second.artifacts.blackGapPercent, accuracy: 1e-12)
        XCTAssertEqual(
            first.artifacts.backgroundReplacementPercent,
            second.artifacts.backgroundReplacementPercent,
            accuracy: 1e-12
        )
        XCTAssertEqual(first.artifacts.meanAbsLumaDelta, second.artifacts.meanAbsLumaDelta, accuracy: 1e-12)
        if let firstGain = first.sharpnessChangePercent, let secondGain = second.sharpnessChangePercent {
            XCTAssertEqual(firstGain, secondGain, accuracy: 1e-12)
        } else {
            XCTAssertEqual(first.sharpnessChangePercent, second.sharpnessChangePercent)
        }
    }

    func testBackgroundChangeResultUnchangedOnIdenticalProxies() throws {
        let pair = try XCTUnwrap(solidPair(width: 64, height: 64, best: 128, fused: 128))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 32, height: 32))
        let validation = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertEqual(validation.artifacts.backgroundReplacementPercent, 0, accuracy: 1e-12)
        XCTAssertFalse(validation.artifacts.failedChecks.contains("backgroundReplacement"))
    }

    func testGhostSeamAndBlackGapClassificationsUnchanged() throws {
        let tiles = try XCTUnwrap(ProductCameraFusionValidator.makeRectangularTileArtifact(width: 64, height: 64, grid: 8))
        let tileValidation = ProductCameraFusionValidator.validate(
            fused: tiles.fused,
            bestSingle: tiles.best,
            map: fullMap(),
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertFalse(tileValidation.passed)
        XCTAssertNotEqual(tileValidation.reason, "noMeaningfulGain")
        XCTAssertTrue(
            tileValidation.artifacts.failedChecks.contains("tileSeams")
                || tileValidation.artifacts.gridSeamRatio > ProductCameraFusionPolicy.current.maxGridSeamRatio
        )

        let ghost = try XCTUnwrap(ProductCameraFusionValidator.makeGhostedEdgeArtifact(width: 64, height: 64, shiftX: 4))
        let ghostValidation = ProductCameraFusionValidator.validate(
            fused: ghost.fused,
            bestSingle: ghost.best,
            map: fullMap(),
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

        let black = try XCTUnwrap(blackGapPair())
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 32, height: 32))
        let blackValidation = ProductCameraFusionValidator.validate(
            fused: black.fused,
            bestSingle: black.best,
            map: map,
            expectedWidth: 64,
            expectedHeight: 64
        )
        XCTAssertGreaterThan(blackValidation.artifacts.blackGapPercent, 0)
    }

    func testPhysicalProxySizedValidationStaysWellUnderWatchdog() throws {
        let pair = try XCTUnwrap(checkerPair(width: 384, height: 512))
        var map = fullMap()
        map.attachSubjectMask(subjectMask(width: 192, height: 256))
        let started = ProcessInfo.processInfo.systemUptime
        let validation = ProductCameraFusionValidator.validate(
            fused: pair.fused,
            bestSingle: pair.best,
            map: map,
            expectedWidth: 384,
            expectedHeight: 512
        )
        let elapsed = ProcessInfo.processInfo.systemUptime - started
        XCTAssertNotEqual(validation.reason, "cancelled")
        XCTAssertLessThan(
            elapsed,
            2.5,
            "384x512 proxy validation must not approach the 8s watchdog; elapsed=\(elapsed)"
        )
        XCTAssertEqual(ProductCameraFusionValidator.testingSubjectMaskMaterializations, 1)
        let context = try XCTUnwrap(ProductCameraFusionValidator.testingLastContext)
        XCTAssertEqual(context.width, 384)
        XCTAssertEqual(context.height, 512)
    }

    private func fullMap() -> ProductCameraFocusMap {
        ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 0, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
    }

    private func subjectMask(width: Int, height: Int) -> ProductCameraSubjectMask {
        ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.15, y: 0.15, width: 0.70, height: 0.70),
            width: width,
            height: height
        )
    }

    private func solidPair(width: Int, height: Int, best: UInt8, fused: UInt8) -> (best: CGImage, fused: CGImage)? {
        guard let bestImage = fill(width: width, height: height, tone: best),
              let fusedImage = fill(width: width, height: height, tone: fused) else {
            return nil
        }
        return (bestImage, fusedImage)
    }

    private func checkerPair(width: Int, height: Int) -> (best: CGImage, fused: CGImage)? {
        guard let bestImage = checker(width: width, height: height, low: 70, high: 200),
              let fusedImage = checker(width: width, height: height, low: 20, high: 235) else {
            return nil
        }
        return (bestImage, fusedImage)
    }

    private func blackGapPair() -> (best: CGImage, fused: CGImage)? {
        guard let bestImage = fill(width: 64, height: 64, tone: 180) else { return nil }
        let bytesPerRow = 64 * 4
        var fused = [UInt8](repeating: 180, count: 64 * bytesPerRow)
        for y in 16..<48 {
            for x in 16..<48 {
                let i = y * bytesPerRow + x * 4
                fused[i] = 0
                fused[i + 1] = 0
                fused[i + 2] = 0
                fused[i + 3] = 255
            }
        }
        for i in stride(from: 3, to: fused.count, by: 4) { fused[i] = 255 }
        guard let fusedImage = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: fused,
            width: 64,
            height: 64,
            bytesPerRow: bytesPerRow
        ) else { return nil }
        return (bestImage, fusedImage)
    }

    private func fill(width: Int, height: Int, tone: UInt8) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: tone, count: height * bytesPerRow)
        for i in stride(from: 3, to: pixels.count, by: 4) {
            pixels[i] = 255
        }
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    private func checker(width: Int, height: Int, low: UInt8, high: UInt8) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                let tone = ((x / 4) + (y / 4)) % 2 == 0 ? low : high
                pixels[i] = tone
                pixels[i + 1] = tone
                pixels[i + 2] = tone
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
}
#endif
