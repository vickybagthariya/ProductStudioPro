import CoreImage
import UIKit
import XCTest
@testable import ProductStudioPro

/// Pass 2.1 subject-detail analyzer tests.
///
/// Physical-device false-negative fixture (classifier v2 stays uncertain):
/// capture=1BD917FF-8F5A-451E-A456-107E56A34C7D
/// full=0.619 center=1.000 tileMedian=0.239 tileMax=1.000
/// subjectInterior=1.000 classification=uncertain
///
/// The processed catalog product was visibly soft (label text / lower detail).
/// Do not broaden v2 global thresholds; this file proves why `subjectInterior`
/// saturated and that the new interior-detail metric can separate silhouette
/// contrast from fine detail.
final class CaptureSubjectDetailAnalyzerTests: XCTestCase {

    func testClassifierVersionRemainsV2() {
        XCTAssertEqual(CaptureQualityClassifier.version, 2)
    }

    func testNormalizationSaturatesOnceRawVarianceExceeds0010() {
        let image = makeCheckerboard(width: 640, height: 480, cell: 8)
        guard let raster = CaptureSharpnessKernel.rasterize(image) else {
            return XCTFail("rasterize failed")
        }
        guard let stats = CaptureSharpnessKernel.laplacianStats(raster: raster) else {
            return XCTFail("laplacian failed")
        }
        let normalized = CaptureSharpnessKernel.blurScore(raster: raster)
        XCTAssertGreaterThan(
            stats.variance,
            CaptureSharpnessKernel.laplacianVarianceScale,
            "High-contrast structure must exceed the 0.010 VoL scale"
        )
        XCTAssertEqual(normalized, 1.0, accuracy: 0.0001)
        XCTAssertEqual(CaptureSharpnessKernel.sanitize(stats.variance / 0.010), 1.0)
    }

    func testLegacyInteriorKeepsMaskBoundaryNeighborsOnAnnulus() {
        let size = 512
        let image = makeAnnulusSubject(
            width: size,
            height: size,
            outer: 210,
            inner: 90,
            fill: UIColor(white: 0.55, alpha: 1)
        )
        let mask = makeAnnulusMask(width: size, height: size, outer: 210, inner: 90)
        guard let raster = CaptureSharpnessKernel.rasterize(image, maxLongEdge: 512) else {
            return XCTFail("rasterize failed")
        }
        guard let detailed = CaptureSharpnessKernel.measureSubjectDetailed(
            raster: raster,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size)
        ) else {
            return XCTFail("legacy subject measurement failed")
        }

        XCTAssertGreaterThan(
            detailed.mask.boundaryAdjacentInteriorCount,
            50,
            "AABB inset still includes hole/silhouette edge pixels"
        )
        XCTAssertGreaterThan(detailed.rawInteriorVariance, 0)

        let neighborSafe = CaptureSharpnessKernel.laplacianStats(
            raster: raster,
            mask: detailed.mask.interior,
            requireNeighborsInMask: true
        )
        XCTAssertNotNil(neighborSafe)
        if let neighborSafe {
            XCTAssertLessThan(
                neighborSafe.variance,
                detailed.rawInteriorVariance,
                "Excluding mask-boundary neighbors must drop VoL"
            )
        }

        // Exact legacy crop/erosion for this 512 analysis of a 512 source.
        XCTAssertEqual(raster.width, 512)
        XCTAssertEqual(raster.height, 512)
        XCTAssertGreaterThan(detailed.mask.insetX, 0)
        XCTAssertGreaterThan(detailed.mask.insetY, 0)
    }

    func testMorphologicalInteriorDropsSilhouetteAndDoesNotSaturateSmoothFill() {
        let size = 640
        let image = makeAnnulusSubject(
            width: size,
            height: size,
            outer: 260,
            inner: 70,
            fill: UIColor(white: 0.5, alpha: 1)
        )
        let mask = makeAnnulusMask(width: size, height: size, outer: 260, inner: 70)
        let result = CaptureSubjectDetailAnalyzer.analyze(
            image: image,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: 1.0
        )
        XCTAssertGreaterThan(result.validInteriorPixels, 0)
        XCTAssertGreaterThan(result.erosionRadiusPx, 0)
        XCTAssertLessThan(
            result.rawLaplacian,
            CaptureSharpnessKernel.laplacianVarianceScale,
            "Uniform eroded interior must not saturate on silhouette contrast"
        )
        XCTAssertEqual(result.normalizedLegacySubject, 1.0)
        XCTAssertNotEqual(result.detailClassification, .sharp)
    }

    func testFineCheckerboardSeparatesFromBlurredInterior() {
        let size = 768
        let rect = CGRect(x: 90, y: 90, width: 588, height: 588)
        let sharpImage = makeInteriorCheckerboard(width: size, height: size, subject: rect, cell: 6)
        let softImage = gaussianBlur(sharpImage, radius: 12)
        let mask = makeRectMask(width: size, height: size, rect: rect)

        let sharp = CaptureSubjectDetailAnalyzer.analyze(
            image: sharpImage,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: 1.0
        )
        let soft = CaptureSubjectDetailAnalyzer.analyze(
            image: softImage,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: 1.0
        )

        XCTAssertGreaterThan(sharp.validInteriorPixels, CaptureSubjectDetailAnalyzer.minValidInteriorPixels)
        XCTAssertGreaterThan(soft.validInteriorPixels, CaptureSubjectDetailAnalyzer.minValidInteriorPixels)
        XCTAssertGreaterThan(
            sharp.rawTenengrad,
            soft.rawTenengrad * 1.8,
            "Sharp fine detail must outscore blurred interior on Tenengrad"
        )
        XCTAssertGreaterThan(
            sharp.highFrequencyRetention,
            soft.highFrequencyRetention,
            "High-frequency retention must drop when interior detail is blurred"
        )
        XCTAssertEqual(
            sharp.detailClassification,
            .sharp,
            "sharp ten=\(sharp.rawTenengrad) ret=\(sharp.highFrequencyRetention) lap=\(sharp.rawLaplacian)"
        )
        XCTAssertNotEqual(soft.detailClassification, .sharp)
        XCTAssertTrue(
            soft.detailClassification == .soft || soft.detailClassification == .uncertain,
            "soft ten=\(soft.rawTenengrad) ret=\(soft.highFrequencyRetention) lap=\(soft.rawLaplacian) class=\(soft.detailClassification.rawValue)"
        )

        // Legacy VoL on the 512 path can saturate both because of remaining contrast.
        if let sharpRaster = CaptureSharpnessKernel.rasterize(sharpImage),
           let softRaster = CaptureSharpnessKernel.rasterize(softImage),
           let sharpLegacy = CaptureSharpnessKernel.measureSubject(
            raster: sharpRaster, mask: mask, maskSourcePixelSize: CGSize(width: size, height: size)
           ),
           let softLegacy = CaptureSharpnessKernel.measureSubject(
            raster: softRaster, mask: mask, maskSourcePixelSize: CGSize(width: size, height: size)
           ) {
            XCTAssertGreaterThanOrEqual(sharpLegacy.subjectInterior, 0.99)
            XCTAssertGreaterThan(
                sharp.rawTenengrad / max(soft.rawTenengrad, 1e-9),
                sharpLegacy.subjectInterior / max(softLegacy.subjectInterior, 1e-9),
                "New metric must separate the pair more than saturated legacy subjectInterior"
            )
        }
    }

    func testInsufficientInteriorReturnsUnavailable() {
        let size = 256
        let image = makeSolid(width: size, height: size, color: .gray)
        let mask = makeRectMask(width: size, height: size, rect: CGRect(x: 120, y: 120, width: 14, height: 14))
        let result = CaptureSubjectDetailAnalyzer.analyze(
            image: image,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: 1.0
        )
        XCTAssertEqual(result.detailClassification, .unavailable)
        XCTAssertFalse(result.available)
        XCTAssertEqual(result.rawTenengrad, 0)
    }

    func testAnalyzerDoesNotRetainFullResolutionImageAndStaysDeterministic() {
        let size = 512
        let rect = CGRect(x: 60, y: 60, width: 392, height: 392)
        let image = makeInteriorCheckerboard(width: size, height: size, subject: rect, cell: 5)
        let mask = makeRectMask(width: size, height: size, rect: rect)
        let a = CaptureSubjectDetailAnalyzer.analyze(
            image: image,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: nil
        )
        let b = CaptureSubjectDetailAnalyzer.analyze(
            image: image,
            mask: mask,
            maskSourcePixelSize: CGSize(width: size, height: size),
            legacyNormalizedSubjectInterior: nil
        )
        XCTAssertEqual(a.rawTenengrad, b.rawTenengrad, accuracy: 1e-12)
        XCTAssertEqual(a.rawLaplacian, b.rawLaplacian, accuracy: 1e-12)
        XCTAssertEqual(a.highFrequencyRetention, b.highFrequencyRetention, accuracy: 1e-12)
        XCTAssertLessThanOrEqual(a.analyzedWidth, 1024)
        XCTAssertLessThanOrEqual(a.analyzedHeight, 1024)
    }

    func testMediumInterpolationCanInflateEdgeContrastVersusAreaAverage() {
        let image = makeCheckerboard(width: 1600, height: 1200, cell: 5)
        guard let medium = CaptureSharpnessKernel.rasterize(image, maxLongEdge: 512, interpolation: .medium),
              let low = CaptureSharpnessKernel.rasterize(image, maxLongEdge: 512, interpolation: .low)
        else {
            return XCTFail("rasterize failed")
        }
        let mediumVar = CaptureSharpnessKernel.laplacianStats(raster: medium)?.variance ?? 0
        let lowVar = CaptureSharpnessKernel.laplacianStats(raster: low)?.variance ?? 0
        XCTAssertGreaterThan(mediumVar, CaptureSharpnessKernel.laplacianVarianceScale)
        XCTAssertGreaterThan(lowVar, CaptureSharpnessKernel.laplacianVarianceScale)
        XCTAssertEqual(CaptureSharpnessKernel.blurScore(raster: medium), 1.0, accuracy: 0.0001)
        XCTAssertEqual(CaptureSharpnessKernel.blurScore(raster: low), 1.0, accuracy: 0.0001)
    }
}

// MARK: - Synthetics

private func makeSolid(width: Int, height: Int, color: UIColor) -> UIImage {
    makeImage(width: width, height: height) { _, _ in color }
}

private func makeCheckerboard(width: Int, height: Int, cell: Int) -> UIImage {
    makeImage(width: width, height: height) { x, y in
        ((x / cell) + (y / cell)) % 2 == 0 ? .white : .black
    }
}

private func makeInteriorCheckerboard(width: Int, height: Int, subject: CGRect, cell: Int) -> UIImage {
    makeImage(width: width, height: height) { x, y in
        let point = CGPoint(x: x, y: y)
        guard subject.contains(point) else { return UIColor(white: 0.12, alpha: 1) }
        return ((x / cell) + (y / cell)) % 2 == 0 ? .white : UIColor(white: 0.08, alpha: 1)
    }
}

private func makeAnnulusSubject(width: Int, height: Int, outer: CGFloat, inner: CGFloat, fill: UIColor) -> UIImage {
    let cx = CGFloat(width) / 2
    let cy = CGFloat(height) / 2
    return makeImage(width: width, height: height) { x, y in
        let dx = CGFloat(x) - cx
        let dy = CGFloat(y) - cy
        let d = sqrt(dx * dx + dy * dy)
        if d <= outer && d >= inner { return fill }
        return .black
    }
}

private func makeAnnulusMask(width: Int, height: Int, outer: CGFloat, inner: CGFloat) -> CIImage {
    makeMask(width: width, height: height) { x, y in
        let dx = CGFloat(x) - CGFloat(width) / 2
        let dy = CGFloat(y) - CGFloat(height) / 2
        let d = sqrt(dx * dx + dy * dy)
        return d <= outer && d >= inner
    }
}

private func makeRectMask(width: Int, height: Int, rect: CGRect) -> CIImage {
    makeMask(width: width, height: height) { x, y in
        rect.contains(CGPoint(x: x, y: y))
    }
}

private func makeImage(width: Int, height: Int, colorAt: (Int, Int) -> UIColor) -> UIImage {
    let bytesPerPixel = 4
    let bytesPerRow = width * bytesPerPixel
    var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
    for y in 0..<height {
        for x in 0..<width {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
            colorAt(x, y).getRed(&r, green: &g, blue: &b, alpha: &a)
            let i = y * bytesPerRow + x * bytesPerPixel
            pixels[i] = UInt8((r * 255).rounded())
            pixels[i + 1] = UInt8((g * 255).rounded())
            pixels[i + 2] = UInt8((b * 255).rounded())
            pixels[i + 3] = 255
        }
    }
    guard let ctx = CGContext(
        data: &pixels,
        width: width,
        height: height,
        bitsPerComponent: 8,
        bytesPerRow: bytesPerRow,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ), let cg = ctx.makeImage() else {
        return UIImage()
    }
    return UIImage(cgImage: cg, scale: 1, orientation: .up)
}

private func makeMask(width: Int, height: Int, isOn: (Int, Int) -> Bool) -> CIImage {
    var pixels = [UInt8](repeating: 0, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            pixels[y * width + x] = isOn(x, y) ? 255 : 0
        }
    }
    let data = Data(pixels)
    let provider = CGDataProvider(data: data as CFData)!
    let cg = CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 8,
        bytesPerRow: width,
        space: CGColorSpaceCreateDeviceGray(),
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
    )!
    return CIImage(cgImage: cg)
}

private func gaussianBlur(_ image: UIImage, radius: CGFloat) -> UIImage {
    guard let cg = image.cgImage else { return image }
    let ci = CIImage(cgImage: cg)
    let filter = CIFilter(name: "CIGaussianBlur")
    filter?.setValue(ci, forKey: kCIInputImageKey)
    filter?.setValue(radius, forKey: kCIInputRadiusKey)
    guard let output = filter?.outputImage?.cropped(to: ci.extent) else { return image }
    let context = CIContext(options: [.useSoftwareRenderer: true])
    guard let outCG = context.createCGImage(output, from: ci.extent) else { return image }
    return UIImage(cgImage: outCG, scale: 1, orientation: .up)
}
