#if DEBUG
import CoreGraphics
import Foundation
import ImageIO

/// Oriented working raster used by Best Working diagnostics and the renderer baseline.
///
/// Geometry is baked: top-left origin, +x right, +y down, `.up` pixel order.
/// Remaining JPEG orientation metadata is not consulted after decode.
struct CanonicalFusionWorkingImage: Equatable, Sendable {
    var width: Int
    var height: Int
    var bytesPerRow: Int
    var pixels: [UInt8]
    var sourceEXIFOrientation: CGImagePropertyOrientation?
    var sourceEncodedWidth: Int
    var sourceEncodedHeight: Int

    var pixelHash: String {
        ProductCameraFusionCanonicalWorking.pixelHash(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    func cgImage() -> CGImage? {
        ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: bytesPerRow
        )
    }

    func encodeJPEG(quality: Double = 0.92) -> Data? {
        guard let image = cgImage() else { return nil }
        return ProductCameraFoundationImageIO.encodeJPEG(cgImage: image, quality: quality)
    }

    func sample(x: Int, y: Int) -> (UInt8, UInt8, UInt8) {
        let px = min(width - 1, max(0, x))
        let py = min(height - 1, max(0, y))
        let i = py * bytesPerRow + px * 4
        guard i + 2 < pixels.count else { return (0, 0, 0) }
        return (pixels[i], pixels[i + 1], pixels[i + 2])
    }
}

struct ProductCameraFusionPixelCompare: Equatable, Sendable {
    var widthMatch: Bool
    var heightMatch: Bool
    var maxDelta: Int
    var meanDelta: Double
    var equal: Bool
    var rotated90: Bool
    var rotated180: Bool
    var flippedVertical: Bool
    var flippedHorizontal: Bool
    var mirrored: Bool
}

enum ProductCameraFusionCanonicalWorking {
    /// Single captured-JPEG → canonical working path.
    /// ImageIO applies `CreateThumbnailWithTransform`, then pixels are materialized
    /// with the same `drawTopLeft` transform the renderer already uses for its canvas.
    static func decode(from data: Data, maxLongEdge: Int) -> CanonicalFusionWorkingImage? {
        let encoded = ProductCameraFoundationImageIO.encodedInfo(from: data)
        let orientation = ProductCameraFoundationImageIO.jpegOrientation(from: data)
        guard let image = ProductCameraFoundationImageIO.workingProxyCGImage(
            from: data,
            maxLongEdge: maxLongEdge
        ) else { return nil }
        return materialize(
            image,
            sourceEXIFOrientation: orientation,
            sourceEncodedWidth: encoded?.pixelWidth ?? image.width,
            sourceEncodedHeight: encoded?.pixelHeight ?? image.height
        )
    }

    /// Inverse of `encodeJPEG` / `makeTopLeftImage` + `CGImageDestination`.
    ///
    /// Captured JPEGs must keep `decode` (`drawTopLeft`) because that is the
    /// renderer / validation canvas. Our own canonical JPEGs already store that
    /// canvas as top-left scanlines; running `drawTopLeft` again rotates them 180°.
    static func reopenEncoded(from data: Data, maxLongEdge: Int) -> CanonicalFusionWorkingImage? {
        let encoded = ProductCameraFoundationImageIO.encodedInfo(from: data)
        guard let image = ProductCameraFoundationImageIO.workingProxyCGImage(
            from: data,
            maxLongEdge: maxLongEdge
        ),
              let drawn = materialize(
                image,
                sourceEXIFOrientation: ProductCameraFoundationImageIO.jpegOrientation(from: data),
                sourceEncodedWidth: encoded?.pixelWidth ?? image.width,
                sourceEncodedHeight: encoded?.pixelHeight ?? image.height
              )
        else { return nil }
        // `CGImageDestination` + `drawTopLeft` Y-flips a `makeTopLeftImage` JPEG.
        // Undo that extra flip so reopened pixels match the renderer canvas.
        return verticallyFlipped(drawn)
    }

    /// Copies a `makeTopLeftImage` CGImage without an extra Core Graphics flip.
    static func fromTopLeftImage(_ image: CGImage) -> CanonicalFusionWorkingImage? {
        copyProviderScanlines(image) ?? rasterizePreservingScanlines(image)
    }

    /// Same rasterization the renderer uses to seed its baseline canvas.
    static func materialize(
        _ image: CGImage,
        sourceEXIFOrientation: CGImagePropertyOrientation? = nil,
        sourceEncodedWidth: Int? = nil,
        sourceEncodedHeight: Int? = nil
    ) -> CanonicalFusionWorkingImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        return CanonicalFusionWorkingImage(
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            pixels: pixels,
            sourceEXIFOrientation: sourceEXIFOrientation,
            sourceEncodedWidth: sourceEncodedWidth ?? width,
            sourceEncodedHeight: sourceEncodedHeight ?? height
        )
    }

    static func copyProviderScanlines(
        _ image: CGImage,
        sourceEXIFOrientation: CGImagePropertyOrientation? = nil,
        sourceEncodedWidth: Int? = nil,
        sourceEncodedHeight: Int? = nil
    ) -> CanonicalFusionWorkingImage? {
        guard let data = image.dataProvider?.data, let src = CFDataGetBytePtr(data) else { return nil }
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let srcBPR = image.bytesPerRow
        let bpp = max(image.bitsPerPixel / 8, 1)
        let needed = srcBPR * (height - 1) + width * bpp
        guard CFDataGetLength(data) >= needed, bpp >= 3 else { return nil }
        let destBPR = width * 4
        var pixels = [UInt8](repeating: 255, count: height * destBPR)
        let alphaInfo = CGImageAlphaInfo(rawValue: image.bitmapInfo.rawValue & CGBitmapInfo.alphaInfoMask.rawValue)
        let order = CGBitmapInfo(rawValue: image.bitmapInfo.rawValue & CGBitmapInfo.byteOrderMask.rawValue)
        let isBGR: Bool
        if order.contains(.byteOrder32Big) || order.contains(.byteOrder16Big) {
            isBGR = false
        } else {
            // Host-order / little-endian 32-bit bitmaps are BGRA in memory.
            isBGR = bpp >= 4
        }
        for y in 0..<height {
            for x in 0..<width {
                let si = y * srcBPR + x * bpp
                let di = y * destBPR + x * 4
                let c0 = src[si]
                let c1 = src[si + 1]
                let c2 = src[si + 2]
                if isBGR && bpp >= 4 {
                    pixels[di] = c2
                    pixels[di + 1] = c1
                    pixels[di + 2] = c0
                } else {
                    pixels[di] = c0
                    pixels[di + 1] = c1
                    pixels[di + 2] = c2
                }
                if bpp > 3,
                   let alphaInfo,
                   alphaInfo != CGImageAlphaInfo.none,
                   alphaInfo != .noneSkipLast,
                   alphaInfo != .noneSkipFirst {
                    pixels[di + 3] = src[si + 3]
                } else {
                    pixels[di + 3] = 255
                }
            }
        }
        return CanonicalFusionWorkingImage(
            width: width,
            height: height,
            bytesPerRow: destBPR,
            pixels: pixels,
            sourceEXIFOrientation: sourceEXIFOrientation,
            sourceEncodedWidth: sourceEncodedWidth ?? width,
            sourceEncodedHeight: sourceEncodedHeight ?? height
        )
    }

    /// Draw with Core Graphics' bottom-left origin, then reverse rows so y=0 is top.
    /// This preserves JPEG / `makeTopLeftImage` scanline order and does not apply
    /// the extra 180° that `drawTopLeft` adds on those CGImages.
    static func rasterizePreservingScanlines(
        _ image: CGImage,
        sourceEXIFOrientation: CGImagePropertyOrientation? = nil,
        sourceEncodedWidth: Int? = nil,
        sourceEncodedHeight: Int? = nil
    ) -> CanonicalFusionWorkingImage? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0 else { return nil }
        let bytesPerRow = width * 4
        var raw = [UInt8](repeating: 0, count: height * bytesPerRow)
        let ok = raw.withUnsafeMutableBytes { buffer -> Bool in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard ok else { return nil }
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        for y in 0..<height {
            let source = (height - 1 - y) * bytesPerRow
            let dest = y * bytesPerRow
            pixels.replaceSubrange(dest..<(dest + bytesPerRow), with: raw[source..<(source + bytesPerRow)])
        }
        return CanonicalFusionWorkingImage(
            width: width,
            height: height,
            bytesPerRow: bytesPerRow,
            pixels: pixels,
            sourceEXIFOrientation: sourceEXIFOrientation,
            sourceEncodedWidth: sourceEncodedWidth ?? width,
            sourceEncodedHeight: sourceEncodedHeight ?? height
        )
    }

    static func verticallyFlipped(_ image: CanonicalFusionWorkingImage) -> CanonicalFusionWorkingImage {
        var pixels = [UInt8](repeating: 0, count: image.pixels.count)
        let row = image.bytesPerRow
        for y in 0..<image.height {
            let source = (image.height - 1 - y) * row
            let dest = y * row
            guard source + row <= image.pixels.count, dest + row <= pixels.count else { continue }
            pixels.replaceSubrange(dest..<(dest + row), with: image.pixels[source..<(source + row)])
        }
        return CanonicalFusionWorkingImage(
            width: image.width,
            height: image.height,
            bytesPerRow: image.bytesPerRow,
            pixels: pixels,
            sourceEXIFOrientation: image.sourceEXIFOrientation,
            sourceEncodedWidth: image.sourceEncodedWidth,
            sourceEncodedHeight: image.sourceEncodedHeight
        )
    }

    static func pixelHash(
        pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int
    ) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        let prime: UInt64 = 1_099_511_628_211
        hash = (hash ^ UInt64(width)) &* prime
        hash = (hash ^ UInt64(height)) &* prime
        guard width > 0, height > 0 else {
            return String(format: "%016llx", hash)
        }
        for y in 0..<height {
            let row = y * bytesPerRow
            for x in 0..<width {
                let i = row + x * 4
                guard i + 2 < pixels.count else { continue }
                hash = (hash ^ UInt64(pixels[i])) &* prime
                hash = (hash ^ UInt64(pixels[i + 1])) &* prime
                hash = (hash ^ UInt64(pixels[i + 2])) &* prime
            }
        }
        return String(format: "%016llx", hash)
    }

    static func compare(
        lhs: CanonicalFusionWorkingImage,
        rhs: CanonicalFusionWorkingImage,
        exactTolerance: Int = 0
    ) -> ProductCameraFusionPixelCompare {
        compare(
            lhsPixels: lhs.pixels,
            lhsWidth: lhs.width,
            lhsHeight: lhs.height,
            lhsBytesPerRow: lhs.bytesPerRow,
            rhsPixels: rhs.pixels,
            rhsWidth: rhs.width,
            rhsHeight: rhs.height,
            rhsBytesPerRow: rhs.bytesPerRow,
            exactTolerance: exactTolerance
        )
    }

    static func compare(
        lhsPixels: [UInt8],
        lhsWidth: Int,
        lhsHeight: Int,
        lhsBytesPerRow: Int,
        rhsPixels: [UInt8],
        rhsWidth: Int,
        rhsHeight: Int,
        rhsBytesPerRow: Int,
        exactTolerance: Int = 0
    ) -> ProductCameraFusionPixelCompare {
        let widthMatch = lhsWidth == rhsWidth
        let heightMatch = lhsHeight == rhsHeight
        var maxDelta = 0
        var sum = 0.0
        var count = 0
        if widthMatch, heightMatch, lhsWidth > 0, lhsHeight > 0 {
            for y in 0..<lhsHeight {
                for x in 0..<lhsWidth {
                    let li = y * lhsBytesPerRow + x * 4
                    let ri = y * rhsBytesPerRow + x * 4
                    guard li + 2 < lhsPixels.count, ri + 2 < rhsPixels.count else { continue }
                    for c in 0..<3 {
                        let delta = abs(Int(lhsPixels[li + c]) - Int(rhsPixels[ri + c]))
                        if delta > maxDelta { maxDelta = delta }
                        sum += Double(delta)
                        count += 1
                    }
                }
            }
        } else {
            maxDelta = 255
        }
        let mean = count > 0 ? sum / Double(count) : 255
        let geometry = geometryMismatch(
            lhsPixels: lhsPixels,
            lhsWidth: lhsWidth,
            lhsHeight: lhsHeight,
            lhsBytesPerRow: lhsBytesPerRow,
            rhsPixels: rhsPixels,
            rhsWidth: rhsWidth,
            rhsHeight: rhsHeight,
            rhsBytesPerRow: rhsBytesPerRow
        )
        return ProductCameraFusionPixelCompare(
            widthMatch: widthMatch,
            heightMatch: heightMatch,
            maxDelta: maxDelta,
            meanDelta: mean,
            equal: widthMatch && heightMatch && maxDelta <= exactTolerance,
            rotated90: geometry.rotated90,
            rotated180: geometry.rotated180,
            flippedVertical: geometry.flippedVertical,
            flippedHorizontal: geometry.flippedHorizontal,
            mirrored: geometry.mirrored
        )
    }

    private static func sample(
        pixels: [UInt8],
        width: Int,
        height: Int,
        bytesPerRow: Int,
        x: Int,
        y: Int
    ) -> (Int, Int, Int) {
        let px = min(width - 1, max(0, x))
        let py = min(height - 1, max(0, y))
        let i = py * bytesPerRow + px * 4
        guard i + 2 < pixels.count else { return (0, 0, 0) }
        return (Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2]))
    }

    private static func close(
        _ a: (Int, Int, Int),
        _ b: (Int, Int, Int),
        tolerance: Int = 28
    ) -> Bool {
        abs(a.0 - b.0) <= tolerance && abs(a.1 - b.1) <= tolerance && abs(a.2 - b.2) <= tolerance
    }

    private static func geometryMismatch(
        lhsPixels: [UInt8],
        lhsWidth: Int,
        lhsHeight: Int,
        lhsBytesPerRow: Int,
        rhsPixels: [UInt8],
        rhsWidth: Int,
        rhsHeight: Int,
        rhsBytesPerRow: Int
    ) -> (rotated90: Bool, rotated180: Bool, flippedVertical: Bool, flippedHorizontal: Bool, mirrored: Bool) {
        guard lhsWidth > 8, lhsHeight > 8, rhsWidth > 8, rhsHeight > 8 else {
            return (false, false, false, false, false)
        }
        let inset = 4
        func lhs(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            sample(pixels: lhsPixels, width: lhsWidth, height: lhsHeight, bytesPerRow: lhsBytesPerRow, x: x, y: y)
        }
        func rhs(_ x: Int, _ y: Int) -> (Int, Int, Int) {
            sample(pixels: rhsPixels, width: rhsWidth, height: rhsHeight, bytesPerRow: rhsBytesPerRow, x: x, y: y)
        }
        let lTL = lhs(inset, inset)
        let lTR = lhs(lhsWidth - 1 - inset, inset)
        let lBL = lhs(inset, lhsHeight - 1 - inset)
        let lBR = lhs(lhsWidth - 1 - inset, lhsHeight - 1 - inset)
        let rTL = rhs(inset, inset)
        let rTR = rhs(rhsWidth - 1 - inset, inset)
        let rBL = rhs(inset, rhsHeight - 1 - inset)
        let rBR = rhs(rhsWidth - 1 - inset, rhsHeight - 1 - inset)
        let same = close(lTL, rTL) && close(lTR, rTR) && close(lBL, rBL) && close(lBR, rBR)
        if same {
            return (false, false, false, false, false)
        }
        let rotated180 = close(lTL, rBR) && close(lTR, rBL) && close(lBL, rTR) && close(lBR, rTL)
        let flippedV = close(lTL, rBL) && close(lTR, rBR) && close(lBL, rTL) && close(lBR, rTR)
        let flippedH = close(lTL, rTR) && close(lTR, rTL) && close(lBL, rBR) && close(lBR, rBL)
        let swapped = lhsWidth == rhsHeight && lhsHeight == rhsWidth
        let rotated90 = swapped && (
            (close(lTL, rTR) && close(lTR, rBR) && close(lBL, rTL) && close(lBR, rBL))
            || (close(lTL, rBL) && close(lTR, rTL) && close(lBL, rBR) && close(lBR, rTR))
        )
        let mirrored = flippedH && !rotated180
        return (rotated90, rotated180, flippedV, flippedH, mirrored)
    }
}

struct ProductCameraFusionCanonicalGeometry: Equatable, Sendable, Codable {
    var workingWidth: Int
    var workingHeight: Int
    var space: String
    var bestWorkingPixelHash: String?
    var rendererBaselinePixelHash: String?
    var fusedPixelHash: String?
    var baselineEqual: Bool?
    var baselineMaxDelta: Int?
    var baselineMeanDelta: Double?
    var cropSpace: String?
}
#endif
