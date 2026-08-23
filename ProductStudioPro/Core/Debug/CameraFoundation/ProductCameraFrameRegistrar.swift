#if DEBUG
import CoreGraphics
import Foundation
import Vision

enum ProductCameraFusionRegistrationGate {
    /// Shared acceptance rule used by registrar, planner, renderer, JSON, and tests.
    /// Confidence is compared without rounding: `value >= 0.40`.
    static func evaluate(
        confidence: Double,
        displacement: Double,
        residualBefore: Double,
        residualAfter: Double,
        inliers: Double,
        localDisagreement: Double?,
        policy: ProductCameraFusionPolicy
    ) -> (accepted: Bool, reason: String?) {
        if displacement > policy.maxTranslationPx {
            return (false, "excessiveDisplacement")
        }
        if !policy.acceptsRegistrationConfidence(confidence) {
            return (false, "lowConfidence")
        }
        if inliers < policy.minInlierCoverage {
            return (false, "lowInlierCoverage")
        }
        if residualAfter > residualBefore + 1e-6, displacement > 0.5 {
            return (false, "residualWorseThanIdentity")
        }
        if residualBefore - residualAfter + 1e-12 < policy.minResidualImprovement, displacement > 0.5 {
            return (false, "residualWorseThanIdentity")
        }
        if let local = localDisagreement, local > policy.maxLocalDisagreementPx {
            return (false, "localMisalignment")
        }
        return (true, nil)
    }
}

enum ProductCameraFrameRegistrar {
    /// Translation-only registration of `candidate` onto `reference` (BEST_SINGLE).
    /// Vision's `VNTranslationalImageRegistrationRequest` does not measure rotation, scale,
    /// or quality; those fields are never stored as if measured.
    /// Confidence is residual / edge / inlier evidence after choosing transform sign.
    static func register(
        reference: CGImage,
        candidate: CGImage,
        productMask: [Bool],
        grid: Int,
        workingWidth: Int = 0,
        workingHeight: Int = 0,
        policy: ProductCameraFusionPolicy = .current
    ) -> ProductCameraFusionTransform {
        ProductCameraFoundationTelemetry.logFusion(
            "REGISTER_BEGIN",
            "ref=\(reference.width)x\(reference.height) cand=\(candidate.width)x\(candidate.height) method=visionTranslationResidual"
        )
        guard let refLuma = ProductCameraFusionLuma.extract(reference),
              let candLuma = ProductCameraFusionLuma.extract(candidate),
              refLuma.width == candLuma.width,
              refLuma.height == candLuma.height
        else {
            return rejected(
                reason: "lumaUnavailable",
                proxyWidth: reference.width,
                proxyHeight: reference.height,
                workingWidth: workingWidth,
                workingHeight: workingHeight
            )
        }

        var visionX = 0.0
        var visionY = 0.0
        let request = VNTranslationalImageRegistrationRequest(targetedCGImage: candidate)
        let handler = VNImageRequestHandler(cgImage: reference, options: [:])
        try? handler.perform([request])
        if let observation = request.results?.first as? VNImageTranslationAlignmentObservation {
            visionX = Double(observation.alignmentTransform.tx)
            visionY = Double(observation.alignmentTransform.ty)
        }

        let residualBefore = ProductCameraFusionLuma.residual(
            reference: refLuma,
            candidate: candLuma,
            translationX: 0,
            translationY: 0,
            productMask: productMask,
            grid: grid
        )
        let signCandidates: [(Double, Double)] = [
            (visionX, visionY),
            (-visionX, -visionY),
            (visionX, -visionY),
            (-visionX, visionY)
        ]
        var bestT = (0.0, 0.0)
        var bestResidual = residualBefore
        for (tx, ty) in signCandidates {
            let residual = ProductCameraFusionLuma.residual(
                reference: refLuma,
                candidate: candLuma,
                translationX: tx,
                translationY: ty,
                productMask: productMask,
                grid: grid
            )
            if residual < bestResidual {
                bestResidual = residual
                bestT = (tx, ty)
            }
        }

        let edge = ProductCameraFusionLuma.edgeAgreement(
            reference: refLuma,
            candidate: candLuma,
            translationX: bestT.0,
            translationY: bestT.1,
            productMask: productMask,
            grid: grid
        )
        let inliers = ProductCameraFusionLuma.inlierCoverage(
            reference: refLuma,
            candidate: candLuma,
            translationX: bestT.0,
            translationY: bestT.1,
            productMask: productMask,
            grid: grid
        )
        let improvement = residualBefore - bestResidual
        let denom = max(residualBefore, 0.001)
        let residualTerm = min(1, max(0, improvement / denom))
        let confidence = min(1, max(0, 0.45 * residualTerm + 0.35 * edge + 0.20 * inliers))

        let displacement = hypot(bestT.0, bestT.1)
        let local = ProductCameraFusionLuma.localDisagreement(
            reference: refLuma,
            candidate: candLuma,
            translationX: bestT.0,
            translationY: bestT.1,
            productMask: productMask,
            grid: grid,
            blockGrid: policy.localBlockGrid
        )
        let gate = ProductCameraFusionRegistrationGate.evaluate(
            confidence: confidence,
            displacement: displacement,
            residualBefore: residualBefore,
            residualAfter: bestResidual,
            inliers: inliers,
            localDisagreement: local,
            policy: policy
        )
        let accepted = gate.accepted
        let reason = gate.reason

        var transform = ProductCameraFusionTransform(
            method: "visionTranslationResidual",
            translationProxyX: bestT.0,
            translationProxyY: bestT.1,
            translationWorkingX: bestT.0,
            translationWorkingY: bestT.1,
            proxyWidth: refLuma.width,
            proxyHeight: refLuma.height,
            workingWidth: refLuma.width,
            workingHeight: refLuma.height,
            residualBefore: residualBefore,
            residualAfter: bestResidual,
            edgeAgreement: edge,
            inlierCoverage: inliers,
            residualImprovement: improvement,
            confidence: confidence,
            accepted: accepted,
            rejectionReason: reason
        )
        let outW = workingWidth > 0 ? workingWidth : refLuma.width
        let outH = workingHeight > 0 ? workingHeight : refLuma.height
        transform.resolveWorking(width: outW, height: outH)
        ProductCameraFoundationTelemetry.logFusion(
            "REGISTER_END",
            "translationProxy=(\(fmt(transform.translationProxyX)),\(fmt(transform.translationProxyY))) translationWorking=(\(fmt(transform.translationWorkingX)),\(fmt(transform.translationWorkingY))) proxy=\(transform.proxyWidth)x\(transform.proxyHeight) working=\(transform.workingWidth)x\(transform.workingHeight) residualBefore=\(fmt(residualBefore)) residualAfter=\(fmt(bestResidual)) confidence=\(fmt(confidence)) accepted=\(accepted) reason=\(reason ?? "ok")"
        )
        return transform
    }

    static func rejected(
        reason: String,
        proxyWidth: Int,
        proxyHeight: Int,
        workingWidth: Int = 0,
        workingHeight: Int = 0
    ) -> ProductCameraFusionTransform {
        var transform = ProductCameraFusionTransform(
            method: "visionTranslationResidual",
            translationProxyX: 0,
            translationProxyY: 0,
            translationWorkingX: 0,
            translationWorkingY: 0,
            proxyWidth: proxyWidth,
            proxyHeight: proxyHeight,
            workingWidth: proxyWidth,
            workingHeight: proxyHeight,
            residualBefore: 1,
            residualAfter: 1,
            edgeAgreement: 0,
            inlierCoverage: 0,
            residualImprovement: 0,
            confidence: 0,
            accepted: false,
            rejectionReason: reason
        )
        transform.resolveWorking(
            width: workingWidth > 0 ? workingWidth : max(proxyWidth, 1),
            height: workingHeight > 0 ? workingHeight : max(proxyHeight, 1)
        )
        return transform
    }

    private static func fmt(_ value: Double) -> String {
        String(format: "%.4f", value)
    }
}

enum ProductCameraFusionLuma {
    struct Buffer {
        var width: Int
        var height: Int
        var values: [Double]
    }

    static func extract(_ image: CGImage) -> Buffer? {
        let width = image.width
        let height = image.height
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard ProductCameraFusionBitmap.drawTopLeft(image, into: &pixels, width: width, height: height) else {
            return nil
        }
        var values = [Double](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let i = y * bytesPerRow + x * 4
                let r = Double(pixels[i]) / 255
                let g = Double(pixels[i + 1]) / 255
                let b = Double(pixels[i + 2]) / 255
                values[y * width + x] = 0.2126 * r + 0.7152 * g + 0.0722 * b
            }
        }
        pixels.removeAll()
        return Buffer(width: width, height: height, values: values)
    }

    static func residual(
        reference: Buffer,
        candidate: Buffer,
        translationX: Double,
        translationY: Double,
        productMask: [Bool],
        grid: Int
    ) -> Double {
        var sum = 0.0
        var count = 0
        visitProduct(reference: reference, mask: productMask, grid: grid, step: 2) { x, y in
            let sx = Int((Double(x) - translationX).rounded())
            let sy = Int((Double(y) - translationY).rounded())
            guard sx >= 0, sx < candidate.width, sy >= 0, sy < candidate.height else { return }
            sum += abs(reference.values[y * reference.width + x] - candidate.values[sy * candidate.width + sx])
            count += 1
        }
        guard count > 0 else { return 1 }
        return sum / Double(count)
    }

    static func edgeAgreement(
        reference: Buffer,
        candidate: Buffer,
        translationX: Double,
        translationY: Double,
        productMask: [Bool],
        grid: Int
    ) -> Double {
        var agree = 0.0
        var count = 0
        visitProduct(reference: reference, mask: productMask, grid: grid, step: 3) { x, y in
            guard x > 0, y > 0, x < reference.width - 1, y < reference.height - 1 else { return }
            let sx = Int((Double(x) - translationX).rounded())
            let sy = Int((Double(y) - translationY).rounded())
            guard sx > 0, sy > 0, sx < candidate.width - 1, sy < candidate.height - 1 else { return }
            let rgx = reference.values[y * reference.width + x + 1] - reference.values[y * reference.width + x - 1]
            let rgy = reference.values[(y + 1) * reference.width + x] - reference.values[(y - 1) * reference.width + x]
            let cgx = candidate.values[sy * candidate.width + sx + 1] - candidate.values[sy * candidate.width + sx - 1]
            let cgy = candidate.values[(sy + 1) * candidate.width + sx] - candidate.values[(sy - 1) * candidate.width + sx]
            let rn = hypot(rgx, rgy)
            let cn = hypot(cgx, cgy)
            if rn < 0.04, cn < 0.04 {
                agree += 1
            } else if rn > 0.04, cn > 0.04 {
                let dot = (rgx * cgx + rgy * cgy) / max(rn * cn, 1e-6)
                agree += max(0, dot)
            }
            count += 1
        }
        guard count > 0 else { return 0 }
        return agree / Double(count)
    }

    static func inlierCoverage(
        reference: Buffer,
        candidate: Buffer,
        translationX: Double,
        translationY: Double,
        productMask: [Bool],
        grid: Int
    ) -> Double {
        var inliers = 0
        var count = 0
        visitProduct(reference: reference, mask: productMask, grid: grid, step: 2) { x, y in
            let sx = Int((Double(x) - translationX).rounded())
            let sy = Int((Double(y) - translationY).rounded())
            count += 1
            guard sx >= 0, sx < candidate.width, sy >= 0, sy < candidate.height else { return }
            if abs(reference.values[y * reference.width + x] - candidate.values[sy * candidate.width + sx]) < 0.08 {
                inliers += 1
            }
        }
        guard count > 0 else { return 0 }
        return Double(inliers) / Double(count)
    }

    /// Max local translation disagreement in proxy pixels after applying the global translation.
    static func localDisagreement(
        reference: Buffer,
        candidate: Buffer,
        translationX: Double,
        translationY: Double,
        productMask: [Bool],
        grid: Int,
        blockGrid: Int
    ) -> Double? {
        let blocks = max(blockGrid, 2)
        var offsets: [(Double, Double)] = []
        for by in 0..<blocks {
            for bx in 0..<blocks {
                let x0 = Int(Double(bx) / Double(blocks) * Double(reference.width))
                let y0 = Int(Double(by) / Double(blocks) * Double(reference.height))
                let x1 = Int(Double(bx + 1) / Double(blocks) * Double(reference.width))
                let y1 = Int(Double(by + 1) / Double(blocks) * Double(reference.height))
                guard blockIntersectsProduct(
                    x0: x0, y0: y0, x1: x1, y1: y1,
                    width: reference.width, height: reference.height,
                    mask: productMask, grid: grid
                ) else { continue }
                var best = (0, 0)
                var bestSad = Double.greatestFiniteMagnitude
                for dy in -3...3 {
                    for dx in -3...3 {
                        var sad = 0.0
                        var n = 0
                        var y = y0 + 2
                        while y < y1 - 2 {
                            var x = x0 + 2
                            while x < x1 - 2 {
                                let sx = Int((Double(x) - translationX).rounded()) + dx
                                let sy = Int((Double(y) - translationY).rounded()) + dy
                                if sx >= 0, sy >= 0, sx < candidate.width, sy < candidate.height {
                                    sad += abs(
                                        reference.values[y * reference.width + x]
                                            - candidate.values[sy * candidate.width + sx]
                                    )
                                    n += 1
                                }
                                x += 3
                            }
                            y += 3
                        }
                        guard n > 8 else { continue }
                        let mean = sad / Double(n)
                        if mean < bestSad {
                            bestSad = mean
                            best = (dx, dy)
                        }
                    }
                }
                if bestSad < Double.greatestFiniteMagnitude {
                    offsets.append((Double(best.0), Double(best.1)))
                }
            }
        }
        guard offsets.count >= 2 else { return 0 }
        let maxOff = offsets.map { hypot($0.0, $0.1) }.max() ?? 0
        return maxOff
    }

    private static func visitProduct(
        reference: Buffer,
        mask: [Bool],
        grid: Int,
        step: Int,
        body: (Int, Int) -> Void
    ) {
        let g = max(grid, 1)
        let cellW = Double(reference.width) / Double(g)
        let cellH = Double(reference.height) / Double(g)
        let stride = max(step, 1)
        for cell in 0..<min(mask.count, g * g) where mask[cell] {
            let row = cell / g
            let col = cell % g
            let x0 = Int(Double(col) * cellW)
            let y0 = Int(Double(row) * cellH)
            let x1 = Int(Double(col + 1) * cellW)
            let y1 = Int(Double(row + 1) * cellH)
            var y = y0
            while y < y1 {
                var x = x0
                while x < x1 {
                    if x >= 0, y >= 0, x < reference.width, y < reference.height {
                        body(x, y)
                    }
                    x += stride
                }
                y += stride
            }
        }
    }

    private static func blockIntersectsProduct(
        x0: Int, y0: Int, x1: Int, y1: Int,
        width: Int, height: Int,
        mask: [Bool], grid: Int
    ) -> Bool {
        let g = max(grid, 1)
        let cx = ((x0 + x1) / 2) * g / max(width, 1)
        let cy = ((y0 + y1) / 2) * g / max(height, 1)
        let cell = min(g - 1, max(0, cy)) * g + min(g - 1, max(0, cx))
        return mask.indices.contains(cell) && mask[cell]
    }
}

enum ProductCameraFusionBitmap {
    @discardableResult
    static func drawTopLeft(_ image: CGImage, into pixels: inout [UInt8], width: Int, height: Int) -> Bool {
        pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .none
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
    }

    static func makeTopLeftImage(pixels: [UInt8], width: Int, height: Int, bytesPerRow: Int) -> CGImage? {
        let data = Data(pixels)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    static func downscale(_ pixels: [UInt8], width: Int, height: Int, maxLongEdge: Int) -> (CGImage, Int, Int)? {
        let longest = max(width, height, 1)
        let scale = longest > maxLongEdge ? Double(maxLongEdge) / Double(longest) : 1
        let outW = max(1, Int((Double(width) * scale).rounded()))
        let outH = max(1, Int((Double(height) * scale).rounded()))
        guard let source = makeTopLeftImage(pixels: pixels, width: width, height: height, bytesPerRow: width * 4) else {
            return nil
        }
        let bytesPerRow = outW * 4
        var out = [UInt8](repeating: 0, count: outH * bytesPerRow)
        let ok = out.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(
                data: raw.baseAddress,
                width: outW,
                height: outH,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return false }
            ctx.translateBy(x: 0, y: CGFloat(outH))
            ctx.scaleBy(x: 1, y: -1)
            ctx.interpolationQuality = .medium
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: outW, height: outH))
            return true
        }
        guard ok, let image = makeTopLeftImage(pixels: out, width: outW, height: outH, bytesPerRow: bytesPerRow) else {
            return nil
        }
        return (image, outW, outH)
    }

    /// Nearest-neighbor proxy. Samples `pixels` directly so validation never copies a full working canvas.
    static func validationProxyNearestNeighbor(
        pixels: [UInt8],
        width: Int,
        height: Int,
        maxLongEdge: Int,
        shouldContinue: () -> Bool = { true }
    ) -> CGImage? {
        guard width > 0, height > 0, pixels.count >= width * height * 4 else { return nil }
        let longest = max(width, height, 1)
        let scale = longest > maxLongEdge ? Double(maxLongEdge) / Double(longest) : 1
        let outW = max(1, Int((Double(width) * scale).rounded()))
        let outH = max(1, Int((Double(height) * scale).rounded()))
        var out = [UInt8](repeating: 0, count: outH * outW * 4)
        for y in 0..<outH {
            if y & 31 == 0, !shouldContinue() { return nil }
            let srcY = min(height - 1, (y * height) / outH)
            for x in 0..<outW {
                let srcX = min(width - 1, (x * width) / outW)
                let si = (srcY * width + srcX) * 4
                let di = (y * outW + x) * 4
                out[di] = pixels[si]
                out[di + 1] = pixels[si + 1]
                out[di + 2] = pixels[si + 2]
                out[di + 3] = pixels[si + 3]
            }
        }
        return makeTopLeftImage(pixels: out, width: outW, height: outH, bytesPerRow: outW * 4)
    }
}
#endif
