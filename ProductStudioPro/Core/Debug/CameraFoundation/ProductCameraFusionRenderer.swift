#if DEBUG
import CoreGraphics
import Foundation
import UIKit

enum ProductCameraFusionRenderer {
    static func workingSize(width: Int, height: Int, maxLongEdge: Int) -> (Int, Int) {
        let longest = max(width, height, 1)
        if longest <= maxLongEdge { return (max(1, width), max(1, height)) }
        let scale = Double(maxLongEdge) / Double(longest)
        return (max(1, Int((Double(width) * scale).rounded())), max(1, Int((Double(height) * scale).rounded())))
    }

    /// Render size for a registration proxy. Uses oriented encoded pixels when available
    /// so a 384×512 proxy maps to 2304×3072, not to the proxy itself.
    static func plannedWorkingSize(
        proxyWidth: Int,
        proxyHeight: Int,
        encodedWidth: Int,
        encodedHeight: Int,
        maxLongEdge: Int
    ) -> (Int, Int) {
        let orientedWidth: Int
        let orientedHeight: Int
        if encodedWidth > 0, encodedHeight > 0 {
            if proxyWidth >= proxyHeight {
                orientedWidth = max(encodedWidth, encodedHeight)
                orientedHeight = min(encodedWidth, encodedHeight)
            } else {
                orientedWidth = min(encodedWidth, encodedHeight)
                orientedHeight = max(encodedWidth, encodedHeight)
            }
            return workingSize(width: orientedWidth, height: orientedHeight, maxLongEdge: maxLongEdge)
        }
        let longest = max(proxyWidth, proxyHeight, 1)
        let scale = Double(max(maxLongEdge, 1)) / Double(longest)
        return (
            max(1, Int((Double(proxyWidth) * scale).rounded())),
            max(1, Int((Double(proxyHeight) * scale).rounded()))
        )
    }

    final class Canvas {
        var pixels: [UInt8]
        var width: Int
        var height: Int
        var bytesPerRow: Int

        init(pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int) {
            self.pixels = pixels
            self.width = width
            self.height = height
            self.bytesPerRow = bytesPerRow
        }

        func releasePixels() {
            pixels.removeAll(keepingCapacity: false)
        }
    }

    static func makeCanvas(from working: CanonicalFusionWorkingImage) -> Canvas {
        Canvas(
            pixels: working.pixels,
            width: working.width,
            height: working.height,
            bytesPerRow: working.bytesPerRow
        )
    }

    static func makeCanvas(bestSingle: CGImage) -> Canvas? {
        guard let working = ProductCameraFusionCanonicalWorking.materialize(bestSingle) else { return nil }
        return makeCanvas(from: working)
    }

    /// Blends one contributing plane using continuous bilinear weights. Skips empty planes.
    /// Transform is applied once globally: candidatePx = referencePx - translationWorking.
    @discardableResult
    static func blendPlane(
        canvas: Canvas,
        source: CGImage,
        planeIndex: Int,
        transform: ProductCameraFusionTransform,
        map: ProductCameraFocusMap,
        shouldContinue: () -> Bool
    ) -> Bool {
        guard planeIndex != 0 else { return true }
        guard ProductCameraFusionPlanner.acceptsRegisteredTransform(transform) else { return true }
        guard ProductCameraFocusMapBuilder.contributionBounds(
            plane: planeIndex,
            map: map,
            width: canvas.width,
            height: canvas.height
        ) != nil else { return true }
        guard let working = ProductCameraFusionCanonicalWorking.materialize(source) else { return false }
        return blendPlane(
            canvas: canvas,
            source: working,
            planeIndex: planeIndex,
            transform: transform,
            map: map,
            shouldContinue: shouldContinue
        )
    }

    @discardableResult
    static func blendPlane(
        canvas: Canvas,
        source: CanonicalFusionWorkingImage,
        planeIndex: Int,
        transform: ProductCameraFusionTransform,
        map: ProductCameraFocusMap,
        shouldContinue: () -> Bool
    ) -> Bool {
        guard planeIndex != 0 else { return true }
        guard ProductCameraFusionPlanner.acceptsRegisteredTransform(transform) else { return true }
        guard let bounds = ProductCameraFocusMapBuilder.contributionBounds(
            plane: planeIndex,
            map: map,
            width: canvas.width,
            height: canvas.height
        ) else { return true }
        let sw = source.width
        let sh = source.height
        let sRow = source.bytesPerRow
        var sourcePixels = source.pixels
        let working = transform.resolved(toWidth: canvas.width, height: canvas.height)
        let width = canvas.width
        let height = canvas.height
        for y in bounds.y0..<bounds.y1 {
            guard shouldContinue() else {
                sourcePixels.removeAll(keepingCapacity: false)
                return false
            }
            for x in bounds.x0..<bounds.x1 {
                let weight = ProductCameraFocusMapBuilder.weight(
                    plane: planeIndex,
                    x: x,
                    y: y,
                    width: width,
                    height: height,
                    map: map
                )
                guard weight > 0.02 else { continue }
                let mapped = working.candidatePixel(referenceX: Double(x), referenceY: Double(y))
                let sx = Int(mapped.0.rounded())
                let sy = Int(mapped.1.rounded())
                guard sx >= 0, sx < sw, sy >= 0, sy < sh else { continue }
                let si = sy * sRow + sx * 4
                let di = y * canvas.bytesPerRow + x * 4
                let keep = 1 - weight
                for c in 0..<3 {
                    let src = Double(sourcePixels[si + c])
                    let dst = Double(canvas.pixels[di + c])
                    canvas.pixels[di + c] = UInt8(min(255, (src * weight + dst * keep).rounded()))
                }
                canvas.pixels[di + 3] = 255
            }
        }
        sourcePixels.removeAll(keepingCapacity: false)
        return true
    }

    static func encodeJPEG(from canvas: Canvas, quality: Double = 0.9) -> Data? {
        guard let image = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: canvas.pixels,
            width: canvas.width,
            height: canvas.height,
            bytesPerRow: canvas.bytesPerRow
        ) else { return nil }
        return ProductCameraFoundationImageIO.encodeJPEG(cgImage: image, quality: quality)
    }

    static func validationProxy(from canvas: Canvas, maxLongEdge: Int, shouldContinue: () -> Bool = { true }) -> CGImage? {
        ProductCameraFusionBitmap.validationProxyNearestNeighbor(
            pixels: canvas.pixels,
            width: canvas.width,
            height: canvas.height,
            maxLongEdge: maxLongEdge,
            shouldContinue: shouldContinue
        )
    }

    static func planeMapImage(map: ProductCameraFocusMap, width: Int, height: Int) -> CGImage? {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colors: [(UInt8, UInt8, UInt8)] = [
            (80, 160, 255),
            (80, 220, 140),
            (255, 190, 70),
            (230, 90, 160),
            (180, 180, 180)
        ]
        for y in 0..<height {
            for x in 0..<width {
                var winner = 0
                var best = -1.0
                for plane in 0..<max(map.planeCount, 1) {
                    let w = ProductCameraFocusMapBuilder.weight(
                        plane: plane, x: x, y: y, width: width, height: height, map: map
                    )
                    if w > best {
                        best = w
                        winner = plane
                    }
                }
                let color = colors[min(winner, colors.count - 1)]
                let i = y * bytesPerRow + x * 4
                pixels[i] = color.0
                pixels[i + 1] = color.1
                pixels[i + 2] = color.2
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

    static func contactSheet(bestSingle: CGImage, candidate: CGImage?, planeMap: CGImage?) -> CGImage? {
        let tile = workingSize(
            width: bestSingle.width,
            height: bestSingle.height,
            maxLongEdge: ProductCameraFusionPolicy.current.contactSheetMaxLongEdge
        )
        let tileW = tile.0
        let tileH = tile.1
        let count = candidate == nil ? 2 : 3
        let width = tileW * count
        let height = tileH
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        ctx.translateBy(x: 0, y: CGFloat(height))
        ctx.scaleBy(x: 1, y: -1)
        ctx.interpolationQuality = .medium
        ctx.draw(bestSingle, in: CGRect(x: 0, y: 0, width: tileW, height: tileH))
        if let candidate {
            ctx.draw(candidate, in: CGRect(x: tileW, y: 0, width: tileW, height: tileH))
            if let planeMap {
                ctx.draw(planeMap, in: CGRect(x: tileW * 2, y: 0, width: tileW, height: tileH))
            }
        } else if let planeMap {
            ctx.draw(planeMap, in: CGRect(x: tileW, y: 0, width: tileW, height: tileH))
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
