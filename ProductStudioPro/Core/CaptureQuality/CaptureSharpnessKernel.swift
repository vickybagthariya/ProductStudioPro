import CoreImage
import UIKit

/// Shared Variance-of-Laplacian kernel used by production capture quality and DEBUG calibration.
/// Does not apply the adaptive-profile 0.70 failure fallback.
enum CaptureSharpnessKernel {
    static let analysisMaxLongEdge: CGFloat = 512
    static let laplacianVarianceScale: Double = 0.010
    static let subjectMaskThreshold: UInt8 = 18
    static let subjectErosionFraction: Double = 0.12
    static let centerRegionFraction: Double = 0.40
    static let tileGrid = 3

    struct Raster: Equatable {
        let originalPixelWidth: Int
        let originalPixelHeight: Int
        let width: Int
        let height: Int
        let luminance: [Double]
    }

    struct FrameScores: Equatable {
        var fullFrame: Double
        var center: Double
        var tileMin: Double
        var tileMedian: Double
        var tileMax: Double
        var analyzedWidth: Int
        var analyzedHeight: Int
        var originalWidth: Int
        var originalHeight: Int
        var analysisMs: Int
    }

    struct SubjectScores: Equatable {
        var subject: Double
        var subjectInterior: Double
    }

    struct LaplacianStats: Equatable {
        var variance: Double
        var mean: Double
        var sampleCount: Int
    }

    struct TenengradStats: Equatable {
        var meanEnergy: Double
        var sampleCount: Int
    }

    /// Legacy AABB-inset mask used by classifier v2 `subjectInterior`.
    /// Not morphological erosion — silhouette pixels inside the inset box remain.
    struct MaskSamples: Equatable {
        let full: [Bool]
        let interior: [Bool]
        let width: Int
        let height: Int
        let bboxMinX: Int
        let bboxMinY: Int
        let bboxMaxX: Int
        let bboxMaxY: Int
        let insetX: Int
        let insetY: Int
        let fullPixelCount: Int
        let interiorPixelCount: Int
        let boundaryAdjacentInteriorCount: Int

        var cropWidth: Int { max(0, bboxMaxX - bboxMinX + 1) }
        var cropHeight: Int { max(0, bboxMaxY - bboxMinY + 1) }
        var occupancy: Double {
            let total = max(1, width * height)
            return Double(fullPixelCount) / Double(total)
        }
    }

    struct SubjectMeasurement: Equatable {
        var scores: SubjectScores
        var rawSubjectVariance: Double
        var rawInteriorVariance: Double
        var interiorSampleCount: Int
        var mask: MaskSamples
    }

    static func sanitize(_ value: Double) -> Double? {
        guard value.isFinite else { return nil }
        return min(1, max(0, value))
    }

    static func rasterize(
        _ image: UIImage,
        maxLongEdge: CGFloat = analysisMaxLongEdge,
        interpolation: CGInterpolationQuality = .medium
    ) -> Raster? {
        guard let cg = ImageProcessor.normalizedCGImage(image) else { return nil }
        return rasterize(cgImage: cg, maxLongEdge: maxLongEdge, interpolation: interpolation)
    }

    static func rasterize(
        cgImage: CGImage,
        maxLongEdge: CGFloat = analysisMaxLongEdge,
        interpolation: CGInterpolationQuality = .medium
    ) -> Raster? {
        let ow = CGFloat(cgImage.width)
        let oh = CGFloat(cgImage.height)
        let longest = max(ow, oh, 1)
        let scale = longest > maxLongEdge ? maxLongEdge / longest : 1
        let width = max(3, Int((ow * scale).rounded()))
        let height = max(3, Int((oh * scale).rounded()))
        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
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
        ctx.interpolationQuality = interpolation
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var luminance = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * bytesPerPixel
                let r = Double(pixels[i]) / 255.0
                let g = Double(pixels[i + 1]) / 255.0
                let b = Double(pixels[i + 2]) / 255.0
                luminance[y * width + x] = 0.2126 * r + 0.7152 * g + 0.0722 * b
            }
        }
        return Raster(
            originalPixelWidth: cgImage.width,
            originalPixelHeight: cgImage.height,
            width: width,
            height: height,
            luminance: luminance
        )
    }

    static func measureFrame(image: UIImage) -> FrameScores? {
        let started = CFAbsoluteTimeGetCurrent()
        guard let raster = rasterize(image) else { return nil }
        var scores = measureFrame(raster: raster)
        scores.analysisMs = Int(((CFAbsoluteTimeGetCurrent() - started) * 1000).rounded())
        return scores
    }

    static func measureFrame(raster: Raster) -> FrameScores {
        let full = blurScore(raster: raster)
        let center = blurScore(
            raster: raster,
            region: centerRegion(width: raster.width, height: raster.height, fraction: centerRegionFraction)
        )
        let tiles = tileBlurScores(raster: raster, grid: tileGrid)
        return FrameScores(
            fullFrame: full,
            center: center,
            tileMin: tiles.min,
            tileMedian: tiles.median,
            tileMax: tiles.max,
            analyzedWidth: raster.width,
            analyzedHeight: raster.height,
            originalWidth: raster.originalPixelWidth,
            originalHeight: raster.originalPixelHeight,
            analysisMs: 0
        )
    }

    static func measureSubject(
        raster: Raster,
        mask: CIImage,
        maskSourcePixelSize: CGSize
    ) -> SubjectScores? {
        measureSubjectDetailed(
            raster: raster,
            mask: mask,
            maskSourcePixelSize: maskSourcePixelSize
        )?.scores
    }

    static func measureSubjectDetailed(
        raster: Raster,
        mask: CIImage,
        maskSourcePixelSize: CGSize
    ) -> SubjectMeasurement? {
        guard let samples = maskCoverageSamples(
            mask: mask,
            maskSourcePixelSize: maskSourcePixelSize,
            analysisWidth: raster.width,
            analysisHeight: raster.height,
            erosionFraction: subjectErosionFraction
        ) else { return nil }

        let subjectStats = laplacianStats(raster: raster, mask: samples.full)
        let interiorStats = laplacianStats(raster: raster, mask: samples.interior)
        let subjectVariance = subjectStats?.variance ?? 0
        let interiorVariance = interiorStats?.variance ?? 0
        return SubjectMeasurement(
            scores: SubjectScores(
                subject: sanitize(subjectVariance / laplacianVarianceScale) ?? 0,
                subjectInterior: sanitize(interiorVariance / laplacianVarianceScale) ?? 0
            ),
            rawSubjectVariance: subjectVariance,
            rawInteriorVariance: interiorVariance,
            interiorSampleCount: interiorStats?.sampleCount ?? 0,
            mask: samples
        )
    }

    static func combinedTileScore(tileMin: Double, median: Double, tileMax: Double) -> Double {
        let spread = max(0, tileMax - median)
        let penalty = spread * 0.45
        return max(0, min(1, median * 0.55 + tileMin * 0.45 - penalty))
    }

    // MARK: - VoL

    static func blurScore(
        raster: Raster,
        region: CGRect? = nil,
        mask: [Bool]? = nil
    ) -> Double {
        blurScore(
            luminance: raster.luminance,
            width: raster.width,
            height: raster.height,
            region: region,
            mask: mask
        )
    }

    static func blurScore(
        luminance: [Double],
        width: Int,
        height: Int,
        region: CGRect? = nil,
        mask: [Bool]? = nil
    ) -> Double {
        guard let stats = laplacianStats(
            luminance: luminance,
            width: width,
            height: height,
            region: region,
            mask: mask,
            requireNeighborsInMask: false
        ) else { return 0 }
        return sanitize(stats.variance / laplacianVarianceScale) ?? 0
    }

    static func laplacianStats(
        raster: Raster,
        region: CGRect? = nil,
        mask: [Bool]? = nil,
        requireNeighborsInMask: Bool = false
    ) -> LaplacianStats? {
        laplacianStats(
            luminance: raster.luminance,
            width: raster.width,
            height: raster.height,
            region: region,
            mask: mask,
            requireNeighborsInMask: requireNeighborsInMask
        )
    }

    /// Unclamped Variance of Laplacian. Classifier v2 still uses `blurScore` (`variance / 0.010`, clamp 0...1).
    static func laplacianStats(
        luminance: [Double],
        width: Int,
        height: Int,
        region: CGRect? = nil,
        mask: [Bool]? = nil,
        requireNeighborsInMask: Bool = false
    ) -> LaplacianStats? {
        guard width > 2, height > 2 else { return nil }
        let rect = region ?? CGRect(x: 0, y: 0, width: width, height: height)
        let x0 = max(1, Int(rect.minX.rounded()))
        let y0 = max(1, Int(rect.minY.rounded()))
        let x1 = min(width - 1, Int(rect.maxX.rounded()))
        let y1 = min(height - 1, Int(rect.maxY.rounded()))
        guard x0 < x1, y0 < y1 else { return nil }

        var lapValues: [Double] = []
        lapValues.reserveCapacity(max(1, (x1 - x0) * (y1 - y0)))

        for y in y0..<y1 {
            for x in x0..<x1 {
                let idx = y * width + x
                if let mask, idx < mask.count, !mask[idx] { continue }
                if requireNeighborsInMask, let mask {
                    let left = idx - 1
                    let right = idx + 1
                    let up = idx - width
                    let down = idx + width
                    if left < 0 || right >= mask.count || up < 0 || down >= mask.count { continue }
                    if !mask[left] || !mask[right] || !mask[up] || !mask[down] { continue }
                }
                let c = luminance[idx] * 4
                let lap = c
                    - luminance[y * width + (x - 1)]
                    - luminance[y * width + (x + 1)]
                    - luminance[(y - 1) * width + x]
                    - luminance[(y + 1) * width + x]
                lapValues.append(lap)
            }
        }

        guard !lapValues.isEmpty else { return nil }
        let mean = lapValues.reduce(0, +) / Double(lapValues.count)
        let variance = lapValues.reduce(0) { $0 + pow($1 - mean, 2) } / Double(lapValues.count)
        return LaplacianStats(variance: variance, mean: mean, sampleCount: lapValues.count)
    }

    /// Mean Sobel gradient energy (Tenengrad) over valid pixels. Deterministic, no Vision.
    static func tenengradStats(
        raster: Raster,
        region: CGRect? = nil,
        mask: [Bool]? = nil,
        requireNeighborhoodInMask: Bool = true
    ) -> TenengradStats? {
        tenengradStats(
            luminance: raster.luminance,
            width: raster.width,
            height: raster.height,
            region: region,
            mask: mask,
            requireNeighborhoodInMask: requireNeighborhoodInMask
        )
    }

    static func tenengradStats(
        luminance: [Double],
        width: Int,
        height: Int,
        region: CGRect? = nil,
        mask: [Bool]? = nil,
        requireNeighborhoodInMask: Bool = true
    ) -> TenengradStats? {
        guard width > 2, height > 2 else { return nil }
        let rect = region ?? CGRect(x: 0, y: 0, width: width, height: height)
        let x0 = max(1, Int(rect.minX.rounded()))
        let y0 = max(1, Int(rect.minY.rounded()))
        let x1 = min(width - 1, Int(rect.maxX.rounded()))
        let y1 = min(height - 1, Int(rect.maxY.rounded()))
        guard x0 < x1, y0 < y1 else { return nil }

        var sum = 0.0
        var count = 0
        for y in y0..<y1 {
            for x in x0..<x1 {
                let idx = y * width + x
                if let mask {
                    if idx >= mask.count || !mask[idx] { continue }
                    if requireNeighborhoodInMask {
                        var neighborhoodOK = true
                        outer: for dy in -1...1 {
                            for dx in -1...1 {
                                let nidx = (y + dy) * width + (x + dx)
                                if nidx < 0 || nidx >= mask.count || !mask[nidx] {
                                    neighborhoodOK = false
                                    break outer
                                }
                            }
                        }
                        if !neighborhoodOK { continue }
                    }
                }
                let gx =
                    -luminance[(y - 1) * width + (x - 1)]
                    + luminance[(y - 1) * width + (x + 1)]
                    - 2 * luminance[y * width + (x - 1)]
                    + 2 * luminance[y * width + (x + 1)]
                    - luminance[(y + 1) * width + (x - 1)]
                    + luminance[(y + 1) * width + (x + 1)]
                let gy =
                    -luminance[(y - 1) * width + (x - 1)]
                    - 2 * luminance[(y - 1) * width + x]
                    - luminance[(y - 1) * width + (x + 1)]
                    + luminance[(y + 1) * width + (x - 1)]
                    + 2 * luminance[(y + 1) * width + x]
                    + luminance[(y + 1) * width + (x + 1)]
                sum += gx * gx + gy * gy
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return TenengradStats(meanEnergy: sum / Double(count), sampleCount: count)
    }

    private static func centerRegion(width: Int, height: Int, fraction: Double) -> CGRect {
        let f = min(1, max(0.15, fraction))
        let cw = CGFloat(width) * f
        let ch = CGFloat(height) * f
        return CGRect(
            x: (CGFloat(width) - cw) * 0.5,
            y: (CGFloat(height) - ch) * 0.5,
            width: cw,
            height: ch
        )
    }

    private static func tileBlurScores(
        raster: Raster,
        grid: Int
    ) -> (min: Double, median: Double, max: Double) {
        let cols = max(1, grid)
        let rows = max(1, grid)
        var scores: [Double] = []
        scores.reserveCapacity(cols * rows)

        let tileW = CGFloat(raster.width) / CGFloat(cols)
        let tileH = CGFloat(raster.height) / CGFloat(rows)
        for row in 0..<rows {
            for col in 0..<cols {
                let rect = CGRect(
                    x: CGFloat(col) * tileW,
                    y: CGFloat(row) * tileH,
                    width: tileW,
                    height: tileH
                )
                scores.append(blurScore(raster: raster, region: rect))
            }
        }

        let sorted = scores.sorted()
        let median = sorted[sorted.count / 2]
        return (sorted.first ?? 0, median, sorted.last ?? 0)
    }

    static func maskCoverageSamples(
        mask: CIImage,
        maskSourcePixelSize: CGSize,
        analysisWidth: Int,
        analysisHeight: Int,
        erosionFraction: Double
    ) -> MaskSamples? {
        guard let coverage = rasterizeMaskCoverage(
            mask: mask,
            maskSourcePixelSize: maskSourcePixelSize,
            analysisWidth: analysisWidth,
            analysisHeight: analysisHeight
        ) else { return nil }

        var minX = analysisWidth
        var minY = analysisHeight
        var maxX = 0
        var maxY = 0
        var fullPixelCount = 0
        for y in 0..<analysisHeight {
            for x in 0..<analysisWidth {
                let idx = y * analysisWidth + x
                if coverage[idx] {
                    fullPixelCount += 1
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }
        guard minX <= maxX, minY <= maxY else { return nil }

        let insetX = Int((Double(maxX - minX + 1) * erosionFraction).rounded())
        let insetY = Int((Double(maxY - minY + 1) * erosionFraction).rounded())
        let innerMinX = minX + insetX
        let innerMinY = minY + insetY
        let innerMaxX = maxX - insetX
        let innerMaxY = maxY - insetY

        var interior = [Bool](repeating: false, count: analysisWidth * analysisHeight)
        var interiorPixelCount = 0
        if innerMinX < innerMaxX, innerMinY < innerMaxY {
            for y in innerMinY...innerMaxY {
                for x in innerMinX...innerMaxX {
                    let idx = y * analysisWidth + x
                    if coverage[idx] {
                        interior[idx] = true
                        interiorPixelCount += 1
                    }
                }
            }
        }

        var boundaryAdjacent = 0
        for y in 0..<analysisHeight {
            for x in 0..<analysisWidth {
                let idx = y * analysisWidth + x
                guard interior[idx] else { continue }
                let left = x > 0 ? coverage[idx - 1] : false
                let right = x + 1 < analysisWidth ? coverage[idx + 1] : false
                let up = y > 0 ? coverage[idx - analysisWidth] : false
                let down = y + 1 < analysisHeight ? coverage[idx + analysisWidth] : false
                if !left || !right || !up || !down {
                    boundaryAdjacent += 1
                }
            }
        }

        return MaskSamples(
            full: coverage,
            interior: interior,
            width: analysisWidth,
            height: analysisHeight,
            bboxMinX: minX,
            bboxMinY: minY,
            bboxMaxX: maxX,
            bboxMaxY: maxY,
            insetX: insetX,
            insetY: insetY,
            fullPixelCount: fullPixelCount,
            interiorPixelCount: interiorPixelCount,
            boundaryAdjacentInteriorCount: boundaryAdjacent
        )
    }

    static func rasterizeMaskCoverage(
        mask: CIImage,
        maskSourcePixelSize: CGSize,
        analysisWidth: Int,
        analysisHeight: Int
    ) -> [Bool]? {
        let extent = mask.extent
        guard extent.width > 1, extent.height > 1, analysisWidth > 1, analysisHeight > 1 else { return nil }

        let srcW = max(maskSourcePixelSize.width, 1)
        let srcH = max(maskSourcePixelSize.height, 1)
        let scaleX = CGFloat(analysisWidth) / srcW
        let scaleY = CGFloat(analysisHeight) / srcH
        let scaled = mask
            .transformed(by: CGAffineTransform(scaleX: scaleX, y: scaleY))
            .cropped(to: CGRect(x: 0, y: 0, width: analysisWidth, height: analysisHeight))

        let context = CIContext(options: [.useSoftwareRenderer: false])
        var gray = [UInt8](repeating: 0, count: analysisWidth * analysisHeight)
        context.render(
            scaled,
            toBitmap: &gray,
            rowBytes: analysisWidth,
            bounds: CGRect(x: 0, y: 0, width: analysisWidth, height: analysisHeight),
            format: .L8,
            colorSpace: CGColorSpaceCreateDeviceGray()
        )

        var coverage = [Bool](repeating: false, count: analysisWidth * analysisHeight)
        for i in 0..<coverage.count {
            coverage[i] = gray[i] > subjectMaskThreshold
        }
        return coverage
    }

    /// Square morphological erosion via separable prefix sums. Radius is in analysis pixels.
    static func erodeCoverage(_ coverage: [Bool], width: Int, height: Int, radius: Int) -> [Bool] {
        guard radius > 0, width > 0, height > 0, coverage.count == width * height else {
            return coverage
        }
        let window = radius * 2 + 1
        var horiz = [Bool](repeating: false, count: coverage.count)
        if width > 2 * radius {
            for y in 0..<height {
                var prefix = [Int](repeating: 0, count: width + 1)
                for x in 0..<width {
                    prefix[x + 1] = prefix[x] + (coverage[y * width + x] ? 1 : 0)
                }
                for x in radius..<(width - radius) {
                    let sum = prefix[x + radius + 1] - prefix[x - radius]
                    horiz[y * width + x] = sum == window
                }
            }
        }
        var out = [Bool](repeating: false, count: coverage.count)
        if height > 2 * radius {
            for x in 0..<width {
                var prefix = [Int](repeating: 0, count: height + 1)
                for y in 0..<height {
                    prefix[y + 1] = prefix[y] + (horiz[y * width + x] ? 1 : 0)
                }
                for y in radius..<(height - radius) {
                    let sum = prefix[y + radius + 1] - prefix[y - radius]
                    out[y * width + x] = sum == window
                }
            }
        }
        return out
    }

    static func boundingBox(of coverage: [Bool], width: Int, height: Int) -> (minX: Int, minY: Int, maxX: Int, maxY: Int, count: Int)? {
        var minX = width
        var minY = height
        var maxX = 0
        var maxY = 0
        var count = 0
        for y in 0..<height {
            for x in 0..<width {
                if coverage[y * width + x] {
                    count += 1
                    minX = min(minX, x)
                    minY = min(minY, y)
                    maxX = max(maxX, x)
                    maxY = max(maxY, y)
                }
            }
        }
        guard count > 0, minX <= maxX, minY <= maxY else { return nil }
        return (minX, minY, maxX, maxY, count)
    }

    /// Area-average downsample. Avoids CG interpolation ringing used by the 512px v2 path.
    static func downsampleRaster(_ raster: Raster, factor: Int) -> Raster {
        let f = max(2, factor)
        let width = max(3, raster.width / f)
        let height = max(3, raster.height / f)
        var luminance = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let x0 = x * f
                let y0 = y * f
                let x1 = min(raster.width, x0 + f)
                let y1 = min(raster.height, y0 + f)
                var sum = 0.0
                var n = 0
                for yy in y0..<y1 {
                    for xx in x0..<x1 {
                        sum += raster.luminance[yy * raster.width + xx]
                        n += 1
                    }
                }
                luminance[y * width + x] = n > 0 ? sum / Double(n) : 0
            }
        }
        return Raster(
            originalPixelWidth: raster.originalPixelWidth,
            originalPixelHeight: raster.originalPixelHeight,
            width: width,
            height: height,
            luminance: luminance
        )
    }

    /// Conservative mask downsample: a coarse pixel is interior only if every contributing fine pixel is interior.
    static func downsampleMask(_ coverage: [Bool], width: Int, height: Int, factor: Int) -> (mask: [Bool], width: Int, height: Int) {
        let f = max(2, factor)
        let outW = max(3, width / f)
        let outH = max(3, height / f)
        var out = [Bool](repeating: false, count: outW * outH)
        for y in 0..<outH {
            for x in 0..<outW {
                let x0 = x * f
                let y0 = y * f
                let x1 = min(width, x0 + f)
                let y1 = min(height, y0 + f)
                var allOn = true
                var any = false
                for yy in y0..<y1 {
                    for xx in x0..<x1 {
                        any = true
                        if !coverage[yy * width + xx] {
                            allOn = false
                            break
                        }
                    }
                    if !allOn { break }
                }
                out[y * outW + x] = any && allOn
            }
        }
        return (out, outW, outH)
    }

    static func centerRegionRect(width: Int, height: Int, fraction: Double = centerRegionFraction) -> CGRect {
        centerRegion(width: width, height: height, fraction: fraction)
    }
}
