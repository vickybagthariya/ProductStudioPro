#if DEBUG
import CoreGraphics
import CoreVideo
import Foundation
import Vision

/// Gate 3B.2 subject isolation. Fusion must never use Gate 3A's fixed center rectangle.
struct ProductCameraSubjectMaskPolicy: Equatable, Sendable, Codable {
    var version: Int
    var proxyMaxLongEdge: Int
    var persistMaxLongEdge: Int
    var minCoveragePercent: Double
    var maxCoveragePercent: Double
    var maxBorderTouchPercent: Double
    var maxComponents: Int
    var minComponentPixels: Int
    var minLargestComponentFraction: Double
    var cellOccupancyThreshold: Double
    var tapGuidedHalfExtentX: Double
    var tapGuidedHalfExtentY: Double
    var featherRadiusProxyPx: Int
    var visionThreshold: UInt8

    static let version = 1

    static let v1 = ProductCameraSubjectMaskPolicy(
        version: 1,
        proxyMaxLongEdge: 1024,
        persistMaxLongEdge: 256,
        minCoveragePercent: 1.5,
        maxCoveragePercent: 78.0,
        maxBorderTouchPercent: 28.0,
        maxComponents: 12,
        minComponentPixels: 16,
        minLargestComponentFraction: 0.20,
        cellOccupancyThreshold: 0.35,
        tapGuidedHalfExtentX: 0.11,
        tapGuidedHalfExtentY: 0.14,
        featherRadiusProxyPx: 6,
        visionThreshold: 128
    )

    static let current = v1
}

enum ProductCameraSubjectMaskSource: String, Equatable, Sendable, Codable {
    case vision
    case tapGuided
    case unavailable
}

struct ProductCameraSubjectMask: Equatable, Sendable {
    var generation: UInt64
    var sequenceID: UUID
    var source: ProductCameraSubjectMaskSource
    var reliable: Bool
    var reason: String
    var coveragePercent: Double
    var componentCount: Int
    var borderTouchPercent: Double
    var width: Int
    var height: Int
    var binary: [Bool]
    var alpha: [UInt8]

    var hasRaster: Bool {
        width > 0 && height > 0 && binary.count == width * height
    }

    mutating func releaseBuffers() {
        binary.removeAll(keepingCapacity: false)
        alpha.removeAll(keepingCapacity: false)
        width = 0
        height = 0
    }

    func gridCells(grid: Int, occupancyThreshold: Double) -> [Bool] {
        let g = max(grid, 1)
        var cells = [Bool](repeating: false, count: g * g)
        guard hasRaster else { return cells }
        for row in 0..<g {
            for col in 0..<g {
                let x0 = col * width / g
                let y0 = row * height / g
                let x1 = max(x0 + 1, (col + 1) * width / g)
                let y1 = max(y0 + 1, (row + 1) * height / g)
                var subject = 0
                var total = 0
                for y in y0..<min(height, y1) {
                    for x in x0..<min(width, x1) {
                        total += 1
                        if binary[y * width + x] { subject += 1 }
                    }
                }
                guard total > 0 else { continue }
                cells[row * g + col] = Double(subject) / Double(total) + 1e-12 >= occupancyThreshold
            }
        }
        return cells
    }

    func sampleBinary(x: Int, y: Int, destWidth: Int, destHeight: Int) -> Bool {
        guard hasRaster, destWidth > 0, destHeight > 0 else { return false }
        let sx = min(width - 1, max(0, x * width / destWidth))
        let sy = min(height - 1, max(0, y * height / destHeight))
        return binary[sy * width + sx]
    }

    func sampleAlpha(x: Int, y: Int, destWidth: Int, destHeight: Int) -> Double {
        guard hasRaster, destWidth > 0, destHeight > 0, alpha.count == binary.count else { return 0 }
        let sx = min(width - 1, max(0, x * width / destWidth))
        let sy = min(height - 1, max(0, y * height / destHeight))
        return Double(alpha[sy * width + sx]) / 255.0
    }

    func resampleBinary(width destWidth: Int, height destHeight: Int) -> [Bool] {
        var out = [Bool](repeating: false, count: max(destWidth, 0) * max(destHeight, 0))
        guard destWidth > 0, destHeight > 0, hasRaster else { return out }
        for y in 0..<destHeight {
            for x in 0..<destWidth {
                out[y * destWidth + x] = sampleBinary(x: x, y: y, destWidth: destWidth, destHeight: destHeight)
            }
        }
        return out
    }
}

enum ProductCameraFusionSubjectMask {
    nonisolated(unsafe) static var testingGenerateCount = 0

    static func resetTestingHooks() {
        testingGenerateCount = 0
    }

    /// Gate 3A auto inset on a 32×32 fusion grid is always 20×20 = 400/1024 = 39.0625%.
    /// Fusion must never return this as a silent fallback.
    static let forbiddenFixedCenterCoveragePercent: Double = {
        let grid = 32
        let inset = Int((Double(grid) * ProductCameraBracketAnalysisPolicy.v1.productRegionInset).rounded())
        let inner = grid - 2 * min(max(inset, 0), grid / 2)
        return Double(inner * inner) / Double(grid * grid) * 100
    }()

    static func validTap(_ tapPoint: CGPoint?) -> CGPoint? {
        guard let tap = tapPoint, tap.x.isFinite, tap.y.isFinite,
              tap.x >= 0, tap.x <= 1, tap.y >= 0, tap.y <= 1 else {
            return nil
        }
        return tap
    }

    static func generate(
        encodedBestSingle: Data,
        tapPoint: CGPoint?,
        generation: UInt64,
        sequenceID: UUID,
        policy: ProductCameraSubjectMaskPolicy = .current,
        forceVisionFailure: Bool = false
    ) -> ProductCameraSubjectMask {
        testingGenerateCount += 1
        ProductCameraFoundationTelemetry.logFusion(
            "SUBJECT_MASK_BEGIN",
            "sequence=\(sequenceID.uuidString) generation=\(generation)"
        )

        guard let proxy = ProductCameraFoundationImageIO.workingProxyCGImage(
            from: encodedBestSingle,
            maxLongEdge: policy.proxyMaxLongEdge
        ) else {
            return finish(
                unavailable(
                    generation: generation,
                    sequenceID: sequenceID,
                    reason: "decodeFailed",
                    tapPoint: tapPoint,
                    policy: policy
                )
            )
        }

        var source = ProductCameraSubjectMaskSource.unavailable
        var binary: [Bool]?
        if !forceVisionFailure {
            binary = visionBinary(from: proxy, policy: policy)
            if binary != nil { source = .vision }
        }

        if let vision = binary {
            let evaluated = evaluate(
                binary: vision,
                width: proxy.width,
                height: proxy.height,
                source: .vision,
                tapPoint: tapPoint,
                generation: generation,
                sequenceID: sequenceID,
                policy: policy
            )
            if evaluated.reliable {
                return finish(evaluated)
            }
            source = .unavailable
        }

        if let tap = validTap(tapPoint) {
            let guided = tapGuidedBinary(
                width: proxy.width,
                height: proxy.height,
                tap: tap,
                policy: policy
            )
            return finish(
                evaluate(
                    binary: guided,
                    width: proxy.width,
                    height: proxy.height,
                    source: .tapGuided,
                    tapPoint: tapPoint,
                    generation: generation,
                    sequenceID: sequenceID,
                    policy: policy
                )
            )
        }

        return finish(
            unavailable(
                generation: generation,
                sequenceID: sequenceID,
                reason: source == .vision ? "visionUnreliable" : "visionUnavailable",
                tapPoint: nil,
                policy: policy
            )
        )
    }

    static func evaluate(
        binary: [Bool],
        width: Int,
        height: Int,
        source: ProductCameraSubjectMaskSource,
        tapPoint: CGPoint?,
        generation: UInt64,
        sequenceID: UUID,
        policy: ProductCameraSubjectMaskPolicy = .current
    ) -> ProductCameraSubjectMask {
        let metrics = metrics(binary: binary, width: width, height: height)
        var reliable = true
        var reason = "ok"
        if width <= 0 || height <= 0 || binary.count != width * height || metrics.count == 0 {
            reliable = false
            reason = "empty"
        } else if metrics.coveragePercent + 1e-12 < policy.minCoveragePercent {
            reliable = false
            reason = "coverageTooSmall"
        } else if metrics.coveragePercent > policy.maxCoveragePercent {
            reliable = false
            reason = "coverageTooLarge"
        } else if metrics.borderTouchPercent > policy.maxBorderTouchPercent {
            reliable = false
            reason = "excessiveBorderTouch"
        } else if metrics.componentCount <= 0 {
            reliable = false
            reason = "empty"
        } else if metrics.componentCount > policy.maxComponents {
            reliable = false
            reason = "fragmented"
        } else if metrics.largestComponentPixels < policy.minComponentPixels {
            reliable = false
            reason = "fragmented"
        } else if Double(metrics.largestComponentPixels) / Double(max(metrics.count, 1))
                    < policy.minLargestComponentFraction {
            reliable = false
            reason = "fragmented"
        } else if let tap = validTap(tapPoint) {
            let tx = min(width - 1, max(0, Int((tap.x * CGFloat(width)).rounded(.down))))
            let ty = min(height - 1, max(0, Int((tap.y * CGFloat(height)).rounded(.down))))
            if !binary[ty * width + tx] {
                reliable = false
                reason = "tapOutsideMask"
            }
        }

        let alpha = reliable
            ? featherAlpha(binary: binary, width: width, height: height, radius: policy.featherRadiusProxyPx)
            : [UInt8](repeating: 0, count: binary.count)

        return ProductCameraSubjectMask(
            generation: generation,
            sequenceID: sequenceID,
            source: reliable ? source : (source == .tapGuided ? .tapGuided : .unavailable),
            reliable: reliable,
            reason: reason,
            coveragePercent: metrics.coveragePercent,
            componentCount: metrics.componentCount,
            borderTouchPercent: metrics.borderTouchPercent,
            width: width,
            height: height,
            binary: binary,
            alpha: alpha
        )
    }

    static func rectMask(
        normalized: CGRect,
        width: Int,
        height: Int,
        generation: UInt64 = 0,
        sequenceID: UUID = UUID(),
        source: ProductCameraSubjectMaskSource = .vision,
        policy: ProductCameraSubjectMaskPolicy = .current
    ) -> ProductCameraSubjectMask {
        let w = max(width, 1)
        let h = max(height, 1)
        var binary = [Bool](repeating: false, count: w * h)
        let x0 = min(w - 1, max(0, Int((normalized.minX * CGFloat(w)).rounded(.down))))
        let y0 = min(h - 1, max(0, Int((normalized.minY * CGFloat(h)).rounded(.down))))
        let x1 = min(w, max(x0 + 1, Int((normalized.maxX * CGFloat(w)).rounded(.up))))
        let y1 = min(h, max(y0 + 1, Int((normalized.maxY * CGFloat(h)).rounded(.up))))
        for y in y0..<y1 {
            for x in x0..<x1 {
                binary[y * w + x] = true
            }
        }
        return evaluate(
            binary: binary,
            width: w,
            height: h,
            source: source,
            tapPoint: nil,
            generation: generation,
            sequenceID: sequenceID,
            policy: policy
        )
    }

    static func diagnosticPNG(
        _ mask: ProductCameraSubjectMask,
        maxLongEdge: Int = ProductCameraSubjectMaskPolicy.current.persistMaxLongEdge
    ) -> Data? {
        guard mask.hasRaster else { return nil }
        let scaled = ProductCameraFusionRenderer.workingSize(
            width: mask.width,
            height: mask.height,
            maxLongEdge: maxLongEdge
        )
        let width = scaled.0
        let height = scaled.1
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let on = mask.sampleBinary(x: x, y: y, destWidth: width, destHeight: height)
                let i = y * width * 4 + x * 4
                let v: UInt8 = on ? 255 : 0
                pixels[i] = v
                pixels[i + 1] = v
                pixels[i + 2] = v
                pixels[i + 3] = 255
            }
        }
        guard let image = ProductCameraFusionBitmap.makeTopLeftImage(
            pixels: pixels,
            width: width,
            height: height,
            bytesPerRow: width * 4
        ) else { return nil }
        return ProductCameraFoundationImageIO.encodePNG(cgImage: image)
    }

    private static func finish(_ mask: ProductCameraSubjectMask) -> ProductCameraSubjectMask {
        ProductCameraFoundationTelemetry.logFusion(
            "SUBJECT_MASK_END",
            "source=\(mask.source.rawValue) coveragePercent=\(String(format: "%.4f", mask.coveragePercent)) componentCount=\(mask.componentCount) borderTouchPercent=\(String(format: "%.4f", mask.borderTouchPercent)) reliable=\(mask.reliable) reason=\(mask.reason)"
        )
        return mask
    }

    private static func unavailable(
        generation: UInt64,
        sequenceID: UUID,
        reason: String,
        tapPoint: CGPoint?,
        policy: ProductCameraSubjectMaskPolicy
    ) -> ProductCameraSubjectMask {
        if let tap = validTap(tapPoint) {
            let guided = tapGuidedBinary(width: 64, height: 64, tap: tap, policy: policy)
            return evaluate(
                binary: guided,
                width: 64,
                height: 64,
                source: .tapGuided,
                tapPoint: tapPoint,
                generation: generation,
                sequenceID: sequenceID,
                policy: policy
            )
        }
        return ProductCameraSubjectMask(
            generation: generation,
            sequenceID: sequenceID,
            source: .unavailable,
            reliable: false,
            reason: reason,
            coveragePercent: 0,
            componentCount: 0,
            borderTouchPercent: 0,
            width: 0,
            height: 0,
            binary: [],
            alpha: []
        )
    }

    private static func tapGuidedBinary(
        width: Int,
        height: Int,
        tap: CGPoint,
        policy: ProductCameraSubjectMaskPolicy
    ) -> [Bool] {
        var binary = [Bool](repeating: false, count: width * height)
        let cx = Double(ProductCameraFocusMath.clamp01(tap.x))
        let cy = Double(ProductCameraFocusMath.clamp01(tap.y))
        let x0 = max(0, cx - policy.tapGuidedHalfExtentX)
        let x1 = min(1, cx + policy.tapGuidedHalfExtentX)
        let y0 = max(0, cy - policy.tapGuidedHalfExtentY)
        let y1 = min(1, cy + policy.tapGuidedHalfExtentY)
        for row in 0..<height {
            let y = (Double(row) + 0.5) / Double(height)
            guard y >= y0, y < y1 else { continue }
            for col in 0..<width {
                let x = (Double(col) + 0.5) / Double(width)
                if x >= x0, x < x1 {
                    binary[row * width + col] = true
                }
            }
        }
        let tx = min(width - 1, max(0, Int((cx * Double(width)).rounded(.down))))
        let ty = min(height - 1, max(0, Int((cy * Double(height)).rounded(.down))))
        binary[ty * width + tx] = true
        return binary
    }

    private static func visionBinary(
        from image: CGImage,
        policy: ProductCameraSubjectMaskPolicy
    ) -> [Bool]? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
            guard let observation = request.results?.first else { return nil }
            let buffer = try observation.generateScaledMaskForImage(
                forInstances: observation.allInstances,
                from: handler
            )
            return rasterizePixelBuffer(
                buffer,
                expectedWidth: image.width,
                expectedHeight: image.height,
                threshold: policy.visionThreshold
            )
        } catch {
            return nil
        }
    }

    private static func rasterizePixelBuffer(
        _ buffer: CVPixelBuffer,
        expectedWidth: Int,
        expectedHeight: Int,
        threshold: UInt8
    ) -> [Bool]? {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0, let base = CVPixelBufferGetBaseAddress(buffer) else { return nil }
        let bytesPerRow = CVPixelBufferGetBytesPerRow(buffer)
        let format = CVPixelBufferGetPixelFormatType(buffer)
        var source = [Bool](repeating: false, count: width * height)
        if format == kCVPixelFormatType_OneComponent8 {
            let ptr = base.assumingMemoryBound(to: UInt8.self)
            for y in 0..<height {
                let row = y * bytesPerRow
                for x in 0..<width {
                    source[y * width + x] = ptr[row + x] > threshold
                }
            }
        } else if format == kCVPixelFormatType_OneComponent32Float {
            let ptr = base.assumingMemoryBound(to: Float32.self)
            let stride = max(bytesPerRow / MemoryLayout<Float32>.size, width)
            let cutoff = Float(threshold) / 255
            for y in 0..<height {
                for x in 0..<width {
                    source[y * width + x] = ptr[y * stride + x] > cutoff
                }
            }
        } else {
            return nil
        }
        if width == expectedWidth, height == expectedHeight {
            return source
        }
        var dest = [Bool](repeating: false, count: expectedWidth * expectedHeight)
        for y in 0..<expectedHeight {
            let sy = min(height - 1, y * height / max(expectedHeight, 1))
            for x in 0..<expectedWidth {
                let sx = min(width - 1, x * width / max(expectedWidth, 1))
                dest[y * expectedWidth + x] = source[sy * width + sx]
            }
        }
        return dest
    }

    private struct Metrics {
        var count: Int
        var coveragePercent: Double
        var componentCount: Int
        var largestComponentPixels: Int
        var borderTouchPercent: Double
    }

    private static func metrics(binary: [Bool], width: Int, height: Int) -> Metrics {
        guard width > 0, height > 0, binary.count == width * height else {
            return Metrics(count: 0, coveragePercent: 0, componentCount: 0, largestComponentPixels: 0, borderTouchPercent: 0)
        }
        var count = 0
        for bit in binary where bit { count += 1 }
        let coverage = Double(count) / Double(width * height) * 100
        var seen = [Bool](repeating: false, count: binary.count)
        var components = 0
        var largest = 0
        for start in 0..<binary.count where binary[start] && !seen[start] {
            components += 1
            var stack = [start]
            seen[start] = true
            var size = 0
            while let current = stack.popLast() {
                size += 1
                let row = current / width
                let col = current % width
                for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                    guard nr >= 0, nr < height, nc >= 0, nc < width else { continue }
                    let next = nr * width + nc
                    guard binary[next], !seen[next] else { continue }
                    seen[next] = true
                    stack.append(next)
                }
            }
            largest = max(largest, size)
        }
        var perimeter = 0
        var touched = 0
        for x in 0..<width {
            perimeter += 2
            if binary[x] { touched += 1 }
            if binary[(height - 1) * width + x] { touched += 1 }
        }
        if height > 2 {
            for y in 1..<(height - 1) {
                perimeter += 2
                if binary[y * width] { touched += 1 }
                if binary[y * width + (width - 1)] { touched += 1 }
            }
        }
        let border = perimeter > 0 ? Double(touched) / Double(perimeter) * 100 : 0
        return Metrics(
            count: count,
            coveragePercent: coverage,
            componentCount: components,
            largestComponentPixels: largest,
            borderTouchPercent: border
        )
    }

    static func featherAlpha(binary: [Bool], width: Int, height: Int, radius: Int) -> [UInt8] {
        let count = width * height
        var alpha = [UInt8](repeating: 0, count: count)
        guard radius > 0, width > 0, height > 0, binary.count == count else {
            for i in 0..<min(count, binary.count) where binary[i] { alpha[i] = 255 }
            return alpha
        }
        var dist = [Int](repeating: Int.max / 4, count: count)
        var queue: [Int] = []
        for i in 0..<count where !binary[i] {
            dist[i] = 0
            queue.append(i)
        }
        if queue.isEmpty {
            return [UInt8](repeating: 255, count: count)
        }
        var head = 0
        while head < queue.count {
            let current = queue[head]
            head += 1
            let d = dist[current]
            if d >= radius { continue }
            let row = current / width
            let col = current % width
            for (nr, nc) in [(row, col - 1), (row, col + 1), (row - 1, col), (row + 1, col)] {
                guard nr >= 0, nr < height, nc >= 0, nc < width else { continue }
                let next = nr * width + nc
                if dist[next] > d + 1 {
                    dist[next] = d + 1
                    queue.append(next)
                }
            }
        }
        for i in 0..<count where binary[i] {
            let d = min(dist[i], radius)
            alpha[i] = UInt8(min(255, (d * 255) / max(radius, 1)))
        }
        return alpha
    }

    static func dilate(_ binary: [Bool], width: Int, height: Int, radius: Int) -> [Bool] {
        guard radius > 0, width > 0, height > 0, binary.count == width * height else { return binary }
        var out = binary
        for y in 0..<height {
            for x in 0..<width where binary[y * width + x] {
                let y0 = max(0, y - radius)
                let y1 = min(height - 1, y + radius)
                let x0 = max(0, x - radius)
                let x1 = min(width - 1, x + radius)
                for ny in y0...y1 {
                    for nx in x0...x1 {
                        out[ny * width + nx] = true
                    }
                }
            }
        }
        return out
    }
}
#endif
