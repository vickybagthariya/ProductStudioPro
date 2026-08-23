#if DEBUG
import CoreGraphics
import CoreImage
import ImageIO
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionCanonicalGeometryTests: XCTestCase {
    override func setUp() {
        super.setUp()
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraFusionEngine.testingOverrideSubjectMask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
            width: 48,
            height: 64
        )
        ProductCameraFusionEngine.testingForceTransform = .identity(proxyWidth: 48, proxyHeight: 64)
    }

    override func tearDown() {
        ProductCameraFusionEngine.resetTestingHooks()
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    func testCanonicalDecoderEXIFUp() throws {
        try assertDecoder(orientation: .up, width: 48, height: 64)
    }

    func testCanonicalDecoderEXIFRight() throws {
        try assertDecoder(orientation: .right, width: 48, height: 64)
    }

    func testCanonicalDecoderEXIFLeft() throws {
        try assertDecoder(orientation: .left, width: 48, height: 64)
    }

    func testCanonicalDecoderEXIFDown() throws {
        try assertDecoder(orientation: .down, width: 48, height: 64)
    }

    func testBestWorkingMatchesRendererBaselinePixels() throws {
        let source = try fixtureJPEG(orientation: .right, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let compare = ProductCameraFusionCanonicalWorking.compare(
            lhsPixels: canonical.pixels,
            lhsWidth: canonical.width,
            lhsHeight: canonical.height,
            lhsBytesPerRow: canonical.bytesPerRow,
            rhsPixels: canvas.pixels,
            rhsWidth: canvas.width,
            rhsHeight: canvas.height,
            rhsBytesPerRow: canvas.bytesPerRow
        )
        XCTAssertTrue(compare.equal)
        XCTAssertEqual(compare.maxDelta, 0)
        XCTAssertEqual(compare.meanDelta, 0, accuracy: 0.0001)
        XCTAssertEqual(canonical.pixelHash, ProductCameraFusionCanonicalWorking.pixelHash(
            pixels: canvas.pixels,
            width: canvas.width,
            height: canvas.height,
            bytesPerRow: canvas.bytesPerRow
        ))
        let bestJPEG = try XCTUnwrap(canonical.encodeJPEG(quality: 0.92))
        let baselineJPEG = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas, quality: 0.92))
        let best = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: bestJPEG, maxLongEdge: 64))
        let baseline = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: baselineJPEG, maxLongEdge: 64))
        let jpegCompare = ProductCameraFusionCanonicalWorking.compare(lhs: best, rhs: baseline, exactTolerance: 2)
        XCTAssertTrue(jpegCompare.equal)
        XCTAssertFalse(jpegCompare.rotated180)
        XCTAssertFalse(jpegCompare.flippedVertical)
        XCTAssertFalse(jpegCompare.flippedHorizontal)
    }

    func testZeroContributionPortraitMatchesBestWorking() throws {
        try assertZeroContribution(width: 48, height: 64, orientation: .right)
    }

    func testZeroContributionLandscapeMatchesBestWorking() throws {
        try assertZeroContribution(width: 64, height: 48, orientation: .up)
    }

    func testNoNinetyDegreeRotation() throws {
        let compare = try geometryAfterZeroContribution(width: 48, height: 64, orientation: .left)
        XCTAssertFalse(compare.rotated90)
        XCTAssertTrue(compare.widthMatch)
        XCTAssertTrue(compare.heightMatch)
    }

    func testNoOneHundredEightyDegreeRotation() throws {
        let compare = try geometryAfterZeroContribution(width: 48, height: 64, orientation: .down)
        XCTAssertFalse(compare.rotated180)
        XCTAssertLessThanOrEqual(compare.maxDelta, 80)
        XCTAssertLessThan(compare.meanDelta, 12)
    }

    func testNoVerticalFlip() throws {
        let compare = try geometryAfterZeroContribution(width: 48, height: 64, orientation: .up)
        XCTAssertFalse(compare.flippedVertical)
    }

    func testNoHorizontalFlip() throws {
        let compare = try geometryAfterZeroContribution(width: 48, height: 64, orientation: .right)
        XCTAssertFalse(compare.flippedHorizontal)
    }

    func testNoMirror() throws {
        let compare = try geometryAfterZeroContribution(width: 48, height: 64, orientation: .left)
        XCTAssertFalse(compare.mirrored)
    }

    func testIdenticalCropRectMatchesBaselineOnlyRender() throws {
        let source = try fixtureJPEG(orientation: .right, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let fusedJPEG = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas, quality: 0.92))
        let fused = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: fusedJPEG, maxLongEdge: 64))
        let marker = try XCTUnwrap(findMarker(in: canonical))
        let rect = CGRect(x: marker.x - 4, y: marker.y - 4, width: 12, height: 12)
        let lossless = ProductCameraFusionCanonicalWorking.compare(
            lhsPixels: canonical.pixels,
            lhsWidth: canonical.width,
            lhsHeight: canonical.height,
            lhsBytesPerRow: canonical.bytesPerRow,
            rhsPixels: canvas.pixels,
            rhsWidth: canvas.width,
            rhsHeight: canvas.height,
            rhsBytesPerRow: canvas.bytesPerRow
        )
        XCTAssertEqual(lossless.maxDelta, 0)
        let bestCrop = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(
            pixels: canonical.pixels,
            width: canonical.width,
            height: canonical.height,
            bytesPerRow: canonical.bytesPerRow,
            rect: rect
        ))
        let fusedCrop = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(
            pixels: fused.pixels,
            width: fused.width,
            height: fused.height,
            bytesPerRow: fused.bytesPerRow,
            rect: rect
        ))
        let bestPixels = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: bestCrop, maxLongEdge: 32))
        let fusedPixels = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: fusedCrop, maxLongEdge: 32))
        let compare = ProductCameraFusionCanonicalWorking.compare(
            lhs: bestPixels,
            rhs: fusedPixels,
            exactTolerance: 48
        )
        XCTAssertTrue(compare.widthMatch)
        XCTAssertTrue(compare.heightMatch)
        XCTAssertFalse(compare.rotated180)
        XCTAssertFalse(compare.flippedVertical)
        XCTAssertFalse(compare.flippedHorizontal)
        XCTAssertLessThan(compare.meanDelta, 12)
        let sampled = canonical.sample(x: marker.x, y: marker.y)
        XCTAssertGreaterThan(Int(sampled.0), 200)
        XCTAssertLessThan(Int(sampled.1), 80)
        XCTAssertGreaterThan(Int(sampled.2), 200)
    }

    func testSubjectMaskCoordinateAlignment() throws {
        let source = try fixtureJPEG(orientation: .right, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let marker = try XCTUnwrap(findMarker(in: canonical))
        let mask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(
                x: CGFloat(marker.x - 2) / CGFloat(canonical.width),
                y: CGFloat(marker.y - 2) / CGFloat(canonical.height),
                width: 12.0 / CGFloat(canonical.width),
                height: 12.0 / CGFloat(canonical.height)
            ),
            width: canonical.width,
            height: canonical.height
        )
        XCTAssertEqual(mask.width, canonical.width)
        XCTAssertEqual(mask.height, canonical.height)
        let scaleX = Double(canonical.width) / Double(mask.width)
        let scaleY = Double(canonical.height) / Double(mask.height)
        XCTAssertEqual(scaleX, 1, accuracy: 0.0001)
        XCTAssertEqual(scaleY, 1, accuracy: 0.0001)
        XCTAssertTrue(mask.binary[marker.y * mask.width + marker.x])
        XCTAssertFalse(mask.binary[2 * mask.width + 2])
        XCTAssertGreaterThan(Int(canonical.sample(x: marker.x, y: marker.y).0), 200)
    }

    func testQualityMapCoordinateAlignment() throws {
        let source = try fixtureJPEG(orientation: .up, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        var map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        let marker = try XCTUnwrap(findMarker(in: canonical))
        map.attachSubjectMask(
            ProductCameraFusionSubjectMask.rectMask(
                normalized: CGRect(
                    x: CGFloat(marker.x - 2) / 48.0,
                    y: CGFloat(marker.y - 2) / 64.0,
                    width: 12.0 / 48.0,
                    height: 12.0 / 64.0
                ),
                width: 48,
                height: 64
            )
        )
        let proxyW = 24
        let proxyH = 32
        let scaleX = Double(canonical.width) / Double(proxyW)
        let scaleY = Double(canonical.height) / Double(proxyH)
        XCTAssertEqual(scaleX, 2, accuracy: 0.0001)
        XCTAssertEqual(scaleY, 2, accuracy: 0.0001)
        let tile = (
            max(0, marker.x - 4),
            max(0, marker.y - 4),
            min(canonical.width, marker.x + 8),
            min(canonical.height, marker.y + 8),
            true,
            false,
            true
        )
        let image = try XCTUnwrap(
            ProductCameraFusionQualityEvaluator.qualityMapImage(
                map: map,
                tiles: [tile],
                imageWidth: canonical.width,
                imageHeight: canonical.height,
                width: proxyW,
                height: proxyH
            )
        )
        XCTAssertEqual(image.width, proxyW)
        XCTAssertEqual(image.height, proxyH)
        let proxy = try XCTUnwrap(ProductCameraFusionCanonicalWorking.fromTopLeftImage(image))
        let mappedX = min(proxy.width - 1, marker.x / 2)
        let mappedY = min(proxy.height - 1, marker.y / 2)
        let invertedY = proxy.height - 1 - mappedY
        let atFeature = proxy.sample(x: mappedX, y: mappedY)
        let inverted = proxy.sample(x: mappedX, y: invertedY)
        XCTAssertGreaterThan(Int(atFeature.1), 120)
        if mappedY != invertedY {
            XCTAssertLessThan(Int(inverted.1), Int(atFeature.1))
        }
    }

    func testContactSheetOrientationAlignment() throws {
        let source = try fixtureJPEG(orientation: .right, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let bestJPEG = try XCTUnwrap(canonical.encodeJPEG(quality: 0.92))
        let fusedJPEG = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas, quality: 0.92))
        let best = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: bestJPEG, maxLongEdge: 64))
        let fused = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: fusedJPEG, maxLongEdge: 64))
        let sheet = try XCTUnwrap(
            ProductCameraFusionRenderer.contactSheet(
                bestSingle: try XCTUnwrap(best.cgImage()),
                candidate: fused.cgImage(),
                planeMap: nil
            )
        )
        let sheetPixels = try XCTUnwrap(ProductCameraFusionCanonicalWorking.materialize(sheet))
        let left = sheetPixels.sample(x: 8, y: 8)
        let right = sheetPixels.sample(x: canonical.width + 8, y: 8)
        XCTAssertLessThan(abs(Int(left.0) - Int(right.0)), 20)
        XCTAssertLessThan(abs(Int(left.1) - Int(right.1)), 20)
        XCTAssertLessThan(abs(Int(left.2) - Int(right.2)), 20)
        let opposite = sheetPixels.sample(x: 8, y: sheetPixels.height - 9)
        XCTAssertGreaterThan(abs(Int(left.0) - Int(opposite.0)) + abs(Int(left.2) - Int(opposite.2)), 80)
    }

    func testOriginalBestSingleLineagePreserved() throws {
        let original = try fixtureJPEG(orientation: .right, width: 48, height: 64)
        let sequenceID = UUID()
        try ProductCameraFusionStore.writeBestSingle(sequenceID: sequenceID, data: original)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: original, maxLongEdge: 64))
        let working = try XCTUnwrap(canonical.encodeJPEG(quality: 0.92))
        try ProductCameraFusionStore.writeBestWorking(sequenceID: sequenceID, data: working)
        try ProductCameraFusionStore.writeRendererBaseline(sequenceID: sequenceID, data: working)
        let written = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: sequenceID)
                .appendingPathComponent(ProductCameraFusionStore.bestSingleFileName)
        )
        XCTAssertEqual(written, original)
        XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: written), .right)
        XCTAssertNotEqual(working, original)
        XCTAssertNil(ProductCameraFoundationImageIO.jpegOrientation(from: working))
        XCTAssertTrue(ProductCameraFusionStore.hasBestWorking(sequenceID))
    }

    func testFusedCandidateReopensInCanonicalOrientation() throws {
        let source = try fixtureJPEG(orientation: .down, width: 48, height: 64)
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let jpeg = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas, quality: 0.92))
        XCTAssertNil(ProductCameraFoundationImageIO.jpegOrientation(from: jpeg))
        let reopened = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: jpeg, maxLongEdge: 64))
        let compare = ProductCameraFusionCanonicalWorking.compare(lhs: canonical, rhs: reopened, exactTolerance: 80)
        XCTAssertTrue(compare.widthMatch)
        XCTAssertTrue(compare.heightMatch)
        XCTAssertFalse(compare.rotated90)
        XCTAssertFalse(compare.rotated180)
        XCTAssertFalse(compare.flippedVertical)
        XCTAssertFalse(compare.flippedHorizontal)
        XCTAssertFalse(compare.mirrored)
        XCTAssertLessThanOrEqual(compare.maxDelta, 80)
        XCTAssertLessThan(compare.meanDelta, 12)
    }

    func testQualityNumericDecisionUnchangedForEquivalentFixtures() throws {
        let best = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(
            from: ProductCameraBracketFixture.complementaryJPEG(
                region: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64),
                width: 64,
                height: 64
            ),
            maxLongEdge: 64
        ))
        let fused = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(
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
            fused: try XCTUnwrap(fused.cgImage()),
            bestSingle: try XCTUnwrap(best.cgImage()),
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

    func testExportWritesMatchingBaselineArtifacts() throws {
        let best = try fixtureJPEG(orientation: .right, width: 96, height: 72)
        let complementVisual = try XCTUnwrap(
            ProductCameraFusionCanonicalWorking.decode(
                from: ProductCameraBracketFixture.complementaryJPEG(
                    region: CGRect(x: 0.45, y: 0.20, width: 0.40, height: 0.60),
                    width: 72,
                    height: 96
                ),
                maxLongEdge: 96
            )
        )
        let complement = try XCTUnwrap(complementVisual.encodeJPEG(quality: 0.92))
        let seeded = try seed(best: best, complement: complement)
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.40, y: 0.35),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        XCTAssertEqual(analysis.canonicalGeometry?.space, ProductCameraFusionWorkingSpace.name)
        XCTAssertEqual(analysis.canonicalGeometry?.baselineEqual, true)
        XCTAssertEqual(analysis.canonicalGeometry?.baselineMaxDelta, 0)
        let original = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.bestSingleFileName)
        )
        XCTAssertEqual(original, best)
        let bestWorking = try Data(
            contentsOf: ProductCameraFusionStore.qualityDirectoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.bestWorkingFileName)
        )
        let rendererBaseline = try Data(
            contentsOf: ProductCameraFusionStore.debugDirectoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.rendererBaselineFileName)
        )
        XCTAssertEqual(bestWorking, rendererBaseline)
        let decodedBest = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: bestWorking, maxLongEdge: 128))
        let decodedBaseline = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: rendererBaseline, maxLongEdge: 128))
        XCTAssertTrue(ProductCameraFusionCanonicalWorking.compare(lhs: decodedBest, rhs: decodedBaseline, exactTolerance: 0).equal)
    }

    private func assertDecoder(orientation: CGImagePropertyOrientation, width: Int, height: Int) throws {
        let visual = try XCTUnwrap(asymmetricFixture(width: width, height: height))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: orientation))
        if orientation == .up {
            XCTAssertTrue(
                ProductCameraFoundationImageIO.jpegOrientation(from: source) == .up
                    || ProductCameraFoundationImageIO.jpegOrientation(from: source) == nil
            )
        } else {
            XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: source), orientation)
        }
        let decoded = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: max(width, height)))
        XCTAssertEqual(decoded.width, width)
        XCTAssertEqual(decoded.height, height)
        let uprightJPEG = try XCTUnwrap(jpeg(from: visual, orientation: .up))
        let upright = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: uprightJPEG, maxLongEdge: max(width, height)))
        let compare = ProductCameraFusionCanonicalWorking.compare(lhs: decoded, rhs: upright, exactTolerance: 30)
        XCTAssertTrue(compare.widthMatch)
        XCTAssertTrue(compare.heightMatch)
        XCTAssertFalse(compare.rotated90)
        XCTAssertFalse(compare.rotated180)
        XCTAssertFalse(compare.flippedVertical)
        XCTAssertFalse(compare.flippedHorizontal)
        XCTAssertFalse(compare.mirrored)
        let tl = decoded.sample(x: 4, y: 4)
        let tr = decoded.sample(x: width - 5, y: 4)
        let bl = decoded.sample(x: 4, y: height - 5)
        let br = decoded.sample(x: width - 5, y: height - 5)
        XCTAssertGreaterThan(channelDelta(tl, tr) + channelDelta(tl, bl) + channelDelta(tl, br), 80)
    }

    private func assertZeroContribution(
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation
    ) throws {
        let compare = try geometryAfterZeroContribution(width: width, height: height, orientation: orientation)
        XCTAssertTrue(compare.widthMatch)
        XCTAssertTrue(compare.heightMatch)
        XCTAssertFalse(compare.rotated90)
        XCTAssertFalse(compare.rotated180)
        XCTAssertFalse(compare.flippedVertical)
        XCTAssertFalse(compare.flippedHorizontal)
        XCTAssertFalse(compare.mirrored)
        XCTAssertLessThanOrEqual(compare.maxDelta, 80)
        XCTAssertLessThan(compare.meanDelta, 12)
    }

    private func geometryAfterZeroContribution(
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation
    ) throws -> ProductCameraFusionPixelCompare {
        let source = try fixtureJPEG(orientation: orientation, width: width, height: height)
        let canonical = try XCTUnwrap(
            ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: max(width, height))
        )
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        XCTAssertEqual(
            ProductCameraFusionCanonicalWorking.compare(
                lhsPixels: canonical.pixels,
                lhsWidth: canonical.width,
                lhsHeight: canonical.height,
                lhsBytesPerRow: canonical.bytesPerRow,
                rhsPixels: canvas.pixels,
                rhsWidth: canvas.width,
                rhsHeight: canvas.height,
                rhsBytesPerRow: canvas.bytesPerRow
            ).maxDelta,
            0
        )
        let jpeg = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas, quality: 0.92))
        let reopened = try XCTUnwrap(
            ProductCameraFusionCanonicalWorking.reopenEncoded(from: jpeg, maxLongEdge: max(width, height))
        )
        return ProductCameraFusionCanonicalWorking.compare(lhs: canonical, rhs: reopened, exactTolerance: 80)
    }

    private func findMarker(in image: CanonicalFusionWorkingImage) -> (x: Int, y: Int)? {
        var best: (x: Int, y: Int, score: Int)?
        for y in 0..<image.height {
            for x in 0..<image.width {
                let s = image.sample(x: x, y: y)
                let score = Int(s.0) + Int(s.2) - 2 * Int(s.1)
                if s.0 > 180, s.2 > 180, s.1 < 80, best == nil || score > best!.score {
                    best = (x, y, score)
                }
            }
        }
        return best.map { ($0.x, $0.y) }
    }

    private func channelDelta(
        _ a: (UInt8, UInt8, UInt8),
        _ b: (UInt8, UInt8, UInt8)
    ) -> Int {
        abs(Int(a.0) - Int(b.0)) + abs(Int(a.1) - Int(b.1)) + abs(Int(a.2) - Int(b.2))
    }

    private func fixtureJPEG(
        orientation: CGImagePropertyOrientation,
        width: Int,
        height: Int
    ) throws -> Data {
        let visual = try XCTUnwrap(asymmetricFixture(width: width, height: height))
        return try XCTUnwrap(jpeg(from: visual, orientation: orientation))
    }

    private func asymmetricFixture(width: Int, height: Int) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 36, count: height * bytesPerRow)
        func paint(x: Int, y: Int, r: UInt8, g: UInt8, b: UInt8, size: Int = 16) {
            for dy in 0..<size {
                for dx in 0..<size {
                    let px = min(width - 1, max(0, x + dx))
                    let py = min(height - 1, max(0, y + dy))
                    let i = py * bytesPerRow + px * 4
                    pixels[i] = r
                    pixels[i + 1] = g
                    pixels[i + 2] = b
                    pixels[i + 3] = 255
                }
            }
        }
        for i in stride(from: 3, to: pixels.count, by: 4) { pixels[i] = 255 }
        paint(x: 0, y: 0, r: 255, g: 0, b: 0)
        paint(x: width - 16, y: 0, r: 0, g: 255, b: 0)
        paint(x: 0, y: height - 16, r: 0, g: 0, b: 255)
        paint(x: width - 16, y: height - 16, r: 255, g: 255, b: 0)
        paint(x: 16, y: 16, r: 255, g: 0, b: 255, size: 12)
        paint(x: width / 2 - 2, y: 4, r: 255, g: 255, b: 255, size: 4)
        paint(x: width / 2 - 1, y: 8, r: 0, g: 0, b: 0, size: 6)
        return ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    private func jpeg(from visual: CGImage, orientation: CGImagePropertyOrientation) -> Data? {
        let displayed = UIImage(cgImage: visual, scale: 1, orientation: .up)
        guard let upright = displayed.jpegData(compressionQuality: 1) else { return nil }
        guard orientation != .up else { return upright }
        guard let baked = ProductCameraFoundationImageIO.workingProxyCGImage(from: upright, maxLongEdge: 4096) else {
            return nil
        }
        let inverse: CGImagePropertyOrientation
        switch orientation {
        case .right: inverse = .left
        case .left: inverse = .right
        case .down: inverse = .down
        default: return upright
        }
        let ci = CIImage(cgImage: baked).oriented(inverse)
        let context = CIContext(options: [.useSoftwareRenderer: true])
        guard let stored = context.createCGImage(ci, from: ci.extent) else { return nil }
        return UIImage(cgImage: stored, scale: 1, orientation: uiOrientation(orientation)).jpegData(compressionQuality: 1)
    }

    private func uiOrientation(_ orientation: CGImagePropertyOrientation) -> UIImage.Orientation {
        switch orientation {
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .upMirrored: return .upMirrored
        case .downMirrored: return .downMirrored
        case .leftMirrored: return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default: return .up
        }
    }

    private func seed(best: Data, complement: Data) throws -> (id: UUID, frames: [ProductCameraBracketFrameRecord]) {
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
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
                    classificationReasons: []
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
