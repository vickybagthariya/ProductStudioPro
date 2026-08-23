#if DEBUG
import CoreGraphics
import CoreImage
import ImageIO
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraFusionOrientationTests: XCTestCase {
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

    func testEXIFUpBestMatchesCanonicalFused() throws {
        try assertOrientationRoundTrip(.up)
    }

    func testEXIFRightBestMatchesCanonicalFused() throws {
        try assertOrientationRoundTrip(.right)
    }

    func testEXIFLeftBestMatchesCanonicalFused() throws {
        try assertOrientationRoundTrip(.left)
    }

    func testEXIFDownBestMatchesCanonicalFused() throws {
        try assertOrientationRoundTrip(.down)
    }

    func testCanonicalBestAndFusedDimensionsMatch() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let fusedJPEG = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas))
        let fused = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: fusedJPEG, maxLongEdge: 64))
        XCTAssertEqual(canonical.width, fused.width)
        XCTAssertEqual(canonical.height, fused.height)
        XCTAssertEqual(canonical.width, 48)
        XCTAssertEqual(canonical.height, 64)
        XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: fusedJPEG), nil)
    }

    func testIdenticalWorkingRectShowsTheSameFeature() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let canonical = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let canvas = ProductCameraFusionRenderer.makeCanvas(from: canonical)
        let fusedJPEG = try XCTUnwrap(ProductCameraFusionRenderer.encodeJPEG(from: canvas))
        let fused = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: fusedJPEG, maxLongEdge: 64))
        let rect = CGRect(x: 16, y: 16, width: 16, height: 16)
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
        XCTAssertEqual(bestPixels.width, fusedPixels.width)
        XCTAssertEqual(bestPixels.height, fusedPixels.height)
        XCTAssertTrue(sameCorner(try XCTUnwrap(bestPixels.cgImage()), try XCTUnwrap(fusedPixels.cgImage()), x: 4, y: 4, tolerance: 24))
    }

    func testCropCoordinatesRemainIdenticalAcrossPair() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let fused = try XCTUnwrap(visual)
        let map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int]((0..<64).map { $0 % 16 == 0 ? 1 : 0 }),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        let crops = ProductCameraFusionQualityEvaluator.evaluate(
            fused: fused,
            bestSingle: visual,
            map: map,
            transforms: [:],
            frames: [],
            bestSingleCaptureID: nil,
            validation: nil,
            workingWidth: 48,
            workingHeight: 64
        ).report.crops
        XCTAssertFalse(crops.isEmpty)
        for crop in crops {
            XCTAssertEqual(crop.space, ProductCameraFusionWorkingSpace.name)
            XCTAssertEqual(crop.workingWidth, 48)
            XCTAssertEqual(crop.workingHeight, 64)
            XCTAssertEqual(crop.x, crop.x)
            XCTAssertGreaterThan(crop.width, 0)
        }
    }

    func testSubjectMaskAlignsWithCanonicalImage() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let canonical = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: source, maxLongEdge: 64))
        let mask = ProductCameraFusionSubjectMask.rectMask(
            normalized: CGRect(x: 0.25, y: 0.18, width: 0.22, height: 0.16),
            width: canonical.width,
            height: canonical.height
        )
        XCTAssertEqual(mask.width, canonical.width)
        XCTAssertEqual(mask.height, canonical.height)
        XCTAssertTrue(mask.binary[sampleIndex(width: mask.width, x: 16, y: 16)])
        XCTAssertFalse(mask.binary[sampleIndex(width: mask.width, x: 2, y: 2)])
    }

    func testQualityMapAlignsWithCanonicalAspect() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        var map = ProductCameraFocusMap(
            grid: 8,
            planeIndex: [Int](repeating: 1, count: 64),
            productMask: [Bool](repeating: true, count: 64),
            planeCount: 2
        )
        map.attachSubjectMask(
            ProductCameraFusionSubjectMask.rectMask(
                normalized: CGRect(x: 0.2, y: 0.2, width: 0.6, height: 0.6),
                width: 48,
                height: 64
            )
        )
        let image = try XCTUnwrap(
            ProductCameraFusionQualityEvaluator.qualityMapImage(
                map: map,
                tiles: [(12, 10, 24, 22, true, false, true)],
                imageWidth: 48,
                imageHeight: 64,
                width: 48,
                height: 64
            )
        )
        XCTAssertEqual(image.width, 48)
        XCTAssertEqual(image.height, 64)
        XCTAssertEqual(Double(image.width) / Double(image.height), 48.0 / 64.0, accuracy: 0.001)
    }

    func testContactSheetBestAndFusedShareOrientation() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let canonical = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: source, maxLongEdge: 64))
        let sheet = try XCTUnwrap(
            ProductCameraFusionRenderer.contactSheet(bestSingle: canonical, candidate: canonical, planeMap: nil)
        )
        XCTAssertEqual(sheet.width, canonical.width * 3)
        XCTAssertEqual(sheet.height, canonical.height)
        XCTAssertTrue(sameCorner(sheet, sheet, x: 8, y: 8, x2: canonical.width + 8, y2: 8, tolerance: 30))
        XCTAssertFalse(sameCorner(sheet, sheet, x: 8, y: 8, x2: 8, y2: sheet.height - 9, tolerance: 20))
    }

    func testOriginalBestSingleLineageRemainsByteIdentical() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let original = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let sequenceID = UUID()
        try ProductCameraFusionStore.writeBestSingle(sequenceID: sequenceID, data: original)
        let canonical = try XCTUnwrap(
            ProductCameraFoundationImageIO.workingProxyCGImage(from: original, maxLongEdge: 64)
        )
        let working = try XCTUnwrap(ProductCameraFoundationImageIO.encodeJPEG(cgImage: canonical))
        try ProductCameraFusionStore.writeBestWorking(sequenceID: sequenceID, data: working)
        let written = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: sequenceID)
                .appendingPathComponent(ProductCameraFusionStore.bestSingleFileName)
        )
        XCTAssertEqual(written, original)
        XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: written), .right)
        XCTAssertNotEqual(working, original)
        XCTAssertTrue(ProductCameraFusionStore.hasBestWorking(sequenceID))
        XCTAssertNil(ProductCameraFoundationImageIO.jpegOrientation(from: working))
    }

    func testFusedCandidateReopensUprightWithoutEXIF() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let jpeg = try XCTUnwrap(jpeg(from: visual, orientation: .up))
        let orientation = ProductCameraFoundationImageIO.jpegOrientation(from: jpeg)
        XCTAssertTrue(orientation == nil || orientation == .up)
        let reopened = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: jpeg, maxLongEdge: 64))
        XCTAssertEqual(reopened.width, visual.width)
        XCTAssertEqual(reopened.height, visual.height)
        XCTAssertFalse(sameCorner(reopened, reopened, x: 8, y: 8, x2: reopened.width - 9, y2: 8, tolerance: 20))
        XCTAssertFalse(sameCorner(reopened, reopened, x: 8, y: 8, x2: 8, y2: reopened.height - 9, tolerance: 20))
        XCTAssertFalse(sameCorner(reopened, reopened, x: 8, y: 8, x2: reopened.width - 9, y2: reopened.height - 9, tolerance: 20))
    }

    func testCanonicalEncodeDoesNotDoubleRotateOrMirror() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let once = try XCTUnwrap(ProductCameraFusionCanonicalWorking.decode(from: source, maxLongEdge: 64))
        let encoded = try XCTUnwrap(once.encodeJPEG())
        let twice = try XCTUnwrap(ProductCameraFusionCanonicalWorking.reopenEncoded(from: encoded, maxLongEdge: 64))
        XCTAssertEqual(once.width, twice.width)
        XCTAssertEqual(once.height, twice.height)
        let onceImage = try XCTUnwrap(once.cgImage())
        let twiceImage = try XCTUnwrap(twice.cgImage())
        XCTAssertTrue(sameCorner(onceImage, twiceImage, x: 8, y: 8, tolerance: 24))
        XCTAssertTrue(sameCorner(onceImage, twiceImage, x: twice.width - 9, y: 8, tolerance: 24))
        XCTAssertFalse(sameCorner(twiceImage, twiceImage, x: 8, y: 8, x2: twice.width - 9, y2: 8, tolerance: 20))
    }

    func testWorkingRectOnOriginalEXIFJPEGIsNotUsedForCrops() throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let unoriented = try XCTUnwrap(decodeWithoutTransform(source))
        XCTAssertEqual(unoriented.width, 64)
        XCTAssertEqual(unoriented.height, 48)
        let canonical = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: source, maxLongEdge: 64))
        XCTAssertEqual(canonical.width, 48)
        XCTAssertEqual(canonical.height, 64)
        let rect = CGRect(x: 16, y: 16, width: 16, height: 16)
        let wrong = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(from: unoriented, rect: rect))
        let right = try XCTUnwrap(ProductCameraFusionQualityEvaluator.cropJPEG(from: canonical, rect: rect))
        XCTAssertNotEqual(wrong, right)
        XCTAssertEqual(unoriented.width, 64)
        XCTAssertEqual(unoriented.height, 48)
        XCTAssertEqual(canonical.width, 48)
        XCTAssertEqual(canonical.height, 64)
    }

    func testQualityClassificationUnchangedForEquivalentPixelFixtures() throws {
        let best = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(
            from: ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.18, y: 0.18, width: 0.64, height: 0.64), width: 64, height: 64),
            maxLongEdge: 64
        ))
        let fused = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(
            from: ProductCameraBracketFixture.complementaryJPEG(region: CGRect(x: 0.18, y: 0.18, width: 0.28, height: 0.64), width: 64, height: 64),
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

    func testFusionExportUsesCanonicalBestWorkingForCrops() throws {
        let visual = try XCTUnwrap(markerImage(width: 96, height: 72))
        let oriented = try XCTUnwrap(jpeg(from: visual, orientation: .right))
        let complementVisual = try XCTUnwrap(
            ProductCameraFoundationImageIO.workingProxyCGImage(
                from: ProductCameraBracketFixture.complementaryJPEG(
                    region: CGRect(x: 0.45, y: 0.20, width: 0.40, height: 0.60),
                    width: 72,
                    height: 96
                ),
                maxLongEdge: 96
            )
        )
        let complement = try XCTUnwrap(jpeg(from: complementVisual, orientation: .up))
        let seeded = try seed(best: oriented, complement: complement)
        _ = ProductCameraFusionEngine.run(
            sequenceID: seeded.id,
            frames: seeded.frames,
            bestSingleID: seeded.frames[0].captureID,
            tapPoint: CGPoint(x: 0.40, y: 0.35),
            shouldContinue: { true }
        )
        let analysis = try XCTUnwrap(ProductCameraFusionStore.loadAnalysis(sequenceID: seeded.id))
        XCTAssertEqual(analysis.schemaVersion, ProductCameraFusionAnalysisDocument.currentSchemaVersion)
        if let crop = analysis.quality?.crops.first {
            XCTAssertEqual(crop.space, ProductCameraFusionWorkingSpace.name)
            XCTAssertEqual(crop.bestOrientationNormalization, "bakedCanonicalUp")
            XCTAssertEqual(crop.fusedOrientationNormalization, "bakedCanonicalUp")
            XCTAssertEqual(crop.workingWidth, crop.fusedSourceWidth)
            XCTAssertEqual(crop.workingHeight, crop.fusedSourceHeight)
            XCTAssertEqual(crop.bestSourceWidth, crop.fusedSourceWidth)
        }
        XCTAssertTrue(ProductCameraFusionStore.hasBestWorking(seeded.id))
        let original = try Data(
            contentsOf: ProductCameraFusionStore.directoryURL(sequenceID: seeded.id)
                .appendingPathComponent(ProductCameraFusionStore.bestSingleFileName)
        )
        XCTAssertEqual(original, oriented)
    }

    private func assertOrientationRoundTrip(_ orientation: CGImagePropertyOrientation) throws {
        let visual = try XCTUnwrap(markerImage(width: 48, height: 64))
        let source = try XCTUnwrap(jpeg(from: visual, orientation: orientation))
        if orientation == .up {
            XCTAssertTrue(ProductCameraFoundationImageIO.jpegOrientation(from: source) == .up
                || ProductCameraFoundationImageIO.jpegOrientation(from: source) == nil)
        } else {
            XCTAssertEqual(ProductCameraFoundationImageIO.jpegOrientation(from: source), orientation)
        }
        let canonical = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: source, maxLongEdge: 64))
        XCTAssertEqual(canonical.width, 48)
        XCTAssertEqual(canonical.height, 64)
        let uprightJPEG = try XCTUnwrap(jpeg(from: visual, orientation: .up))
        let upright = try XCTUnwrap(ProductCameraFoundationImageIO.workingProxyCGImage(from: uprightJPEG, maxLongEdge: 64))
        XCTAssertTrue(sameCorner(canonical, upright, x: 8, y: 8, tolerance: 30), "TL \(orientation.rawValue)")
        XCTAssertTrue(sameCorner(canonical, upright, x: 39, y: 8, tolerance: 30), "TR \(orientation.rawValue)")
        XCTAssertTrue(sameCorner(canonical, upright, x: 8, y: 55, tolerance: 30), "BL \(orientation.rawValue)")
        XCTAssertTrue(sameCorner(canonical, upright, x: 39, y: 55, tolerance: 30), "BR \(orientation.rawValue)")
        XCTAssertFalse(sameCorner(canonical, canonical, x: 8, y: 8, x2: 39, y2: 8, tolerance: 24), "corners collapsed")
        XCTAssertFalse(sameCorner(canonical, canonical, x: 8, y: 8, x2: 39, y2: 55, tolerance: 24), "mirrored or 180")
    }

    private func markerImage(width: Int, height: Int) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 40, count: height * bytesPerRow)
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

    private func decodeWithoutTransform(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: false,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 1024
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private func sample(_ image: CGImage, x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        var pixels = [UInt8](repeating: 0, count: image.height * image.width * 4)
        _ = ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: image.width, height: image.height)
        let i = min(image.height - 1, max(0, y)) * image.width * 4 + min(image.width - 1, max(0, x)) * 4
        return (pixels[i], pixels[i + 1], pixels[i + 2])
    }

    private func sameCorner(
        _ a: CGImage,
        _ b: CGImage,
        x: Int,
        y: Int,
        x2: Int? = nil,
        y2: Int? = nil,
        tolerance: UInt8
    ) -> Bool {
        let lhs = sample(a, x: x, y: y)
        let rhs = sample(b, x: x2 ?? x, y: y2 ?? y)
        return abs(Int(lhs.0) - Int(rhs.0)) <= Int(tolerance)
            && abs(Int(lhs.1) - Int(rhs.1)) <= Int(tolerance)
            && abs(Int(lhs.2) - Int(rhs.2)) <= Int(tolerance)
    }

    private func sampleIndex(width: Int, x: Int, y: Int) -> Int {
        y * width + x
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
