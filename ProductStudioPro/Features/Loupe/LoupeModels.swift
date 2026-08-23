import CoreGraphics
import Foundation
import UIKit

// MARK: - Shape

enum ProductLoupeShape: String, Codable, CaseIterable, Equatable, Hashable {
    case circle
    case roundedRectangle
    case capsule

    var title: String {
        switch self {
        case .circle: return "Circle"
        case .roundedRectangle: return "Rounded"
        case .capsule: return "Capsule"
        }
    }

    var systemImage: String {
        switch self {
        case .circle: return "circle"
        case .roundedRectangle: return "rectangle"
        case .capsule: return "capsule"
        }
    }
}

// MARK: - Model

/// Magnification callout on a product image.
/// `source*` = detail being magnified; `center*` = where the callout is drawn.
/// Dimensions are fractions of `min(imageWidth, imageHeight)`.
struct ProductLoupe: Identifiable, Equatable, Hashable {
    var id: UUID
    var centerX: Double
    var centerY: Double
    var sourceX: Double
    var sourceY: Double
    /// Display width as a fraction of image min-edge.
    var widthNorm: Double
    /// Display height as a fraction of image min-edge.
    var heightNorm: Double
    var magnification: Double
    /// Loupe presentation rotation in degrees (−180…180). Independent per loupe.
    var rotationDegrees: Double
    var sourceLocked: Bool
    var connectorVisible: Bool
    var shape: ProductLoupeShape

    static let defaultWidthNorm: Double = 0.28
    static let defaultHeightNorm: Double = 0.28
    static let minNorm: Double = 0.10
    static let maxNorm: Double = 0.70
    static let minMagnification: Double = 1.25
    static let maxMagnification: Double = 4.0
    static let defaultMagnification: Double = 2.0
    static let minRotationDegrees: Double = -180
    static let maxRotationDegrees: Double = 180
    static let maxCountPerImage: Int = 6
    static let connectorMinSeparationNorm: Double = 0.08

    /// Legacy alias — circle diameter / min dimension.
    var diameterNorm: Double {
        get { min(widthNorm, heightNorm) }
        set {
            widthNorm = newValue
            heightNorm = newValue
        }
    }

    init(
        id: UUID = UUID(),
        centerX: Double,
        centerY: Double,
        sourceX: Double? = nil,
        sourceY: Double? = nil,
        widthNorm: Double = Self.defaultWidthNorm,
        heightNorm: Double = Self.defaultHeightNorm,
        diameterNorm: Double? = nil,
        magnification: Double = Self.defaultMagnification,
        rotationDegrees: Double = 0,
        sourceLocked: Bool = false,
        connectorVisible: Bool = true,
        shape: ProductLoupeShape = .circle
    ) {
        self.id = id
        self.centerX = centerX
        self.centerY = centerY
        self.sourceX = sourceX ?? centerX
        self.sourceY = sourceY ?? centerY
        if let diameterNorm {
            self.widthNorm = diameterNorm
            self.heightNorm = diameterNorm
        } else {
            self.widthNorm = widthNorm
            self.heightNorm = heightNorm
        }
        self.magnification = magnification
        self.rotationDegrees = rotationDegrees
        self.sourceLocked = sourceLocked
        self.connectorVisible = connectorVisible
        self.shape = shape
        clamp()
    }

    /// Normalize to (−180, 180].
    static func normalizedRotation(_ degrees: Double) -> Double {
        var d = degrees.truncatingRemainder(dividingBy: 360)
        if d > 180 { d -= 360 }
        if d <= -180 { d += 360 }
        return d
    }

    mutating func clamp() {
        centerX = min(1, max(0, centerX))
        centerY = min(1, max(0, centerY))
        sourceX = min(1, max(0, sourceX))
        sourceY = min(1, max(0, sourceY))
        widthNorm = min(Self.maxNorm, max(Self.minNorm, widthNorm))
        heightNorm = min(Self.maxNorm, max(Self.minNorm, heightNorm))
        magnification = min(Self.maxMagnification, max(Self.minMagnification, magnification))
        rotationDegrees = Self.normalizedRotation(rotationDegrees)
        if shape == .circle {
            // Keep circle square — only when shape is already circle (never forces shape changes).
            let side = (widthNorm + heightNorm) / 2
            widthNorm = side
            heightNorm = side
        }
        #if DEBUG
        assertInvariants()
        #endif
    }

    func clamped() -> ProductLoupe {
        var copy = self
        copy.clamp()
        return copy
    }

    /// Cache key for live callout tiles (excludes display center + rotation — rotation is a view transform).
    var liveContentCacheKey: String {
        String(
            format: "%@|%@|%.5f|%.5f|%.5f|%.5f|%.4f",
            id.uuidString,
            shape.rawValue,
            widthNorm,
            heightNorm,
            sourceX,
            sourceY,
            magnification
        )
    }

    #if DEBUG
    func assertInvariants() {
        assert((0...1).contains(centerX) && (0...1).contains(centerY))
        assert((0...1).contains(sourceX) && (0...1).contains(sourceY))
        assert(widthNorm >= Self.minNorm - 0.0001 && widthNorm <= Self.maxNorm + 0.0001)
        assert(heightNorm >= Self.minNorm - 0.0001 && heightNorm <= Self.maxNorm + 0.0001)
        assert(magnification >= Self.minMagnification - 0.0001 && magnification <= Self.maxMagnification + 0.0001)
        assert(rotationDegrees > -180.0001 && rotationDegrees <= 180.0001)
        if shape == .circle {
            assert(abs(widthNorm - heightNorm) < 0.0001)
        }
    }
    #endif

    /// Change shape, preserving source/display/mag/rotation/lock/connector; retarget footprint once.
    mutating func applyShape(_ newShape: ProductLoupeShape) {
        guard newShape != shape else { return }
        let area = max(widthNorm * heightNorm, Self.minNorm * Self.minNorm)
        shape = newShape
        switch newShape {
        case .circle:
            let side = sqrt(area)
            widthNorm = side
            heightNorm = side
        case .roundedRectangle:
            let aspect = 1.25
            heightNorm = sqrt(area / aspect)
            widthNorm = heightNorm * aspect
        case .capsule:
            let aspect = 2.0
            heightNorm = sqrt(area / aspect)
            widthNorm = heightNorm * aspect
        }
        clamp()
    }

    mutating func rotateClockwise90() {
        rotationDegrees = Self.normalizedRotation(rotationDegrees + 90)
    }

    mutating func resetRotation() {
        rotationDegrees = 0
    }

    var sourceDisplaySeparationNorm: Double {
        let dx = centerX - sourceX
        let dy = centerY - sourceY
        return (dx * dx + dy * dy).squareRoot()
    }

    var shouldDrawConnector: Bool {
        connectorVisible
            && sourceLocked
            && sourceDisplaySeparationNorm >= Self.connectorMinSeparationNorm
    }
}

// MARK: - Codable (backward compatible)

extension ProductLoupe: Codable {
    private enum CodingKeys: String, CodingKey {
        case id, centerX, centerY, sourceX, sourceY
        case widthNorm, heightNorm, diameterNorm
        case magnification, rotationDegrees, sourceLocked, connectorVisible, shape
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        centerX = try c.decode(Double.self, forKey: .centerX)
        centerY = try c.decode(Double.self, forKey: .centerY)
        sourceX = try c.decodeIfPresent(Double.self, forKey: .sourceX) ?? centerX
        sourceY = try c.decodeIfPresent(Double.self, forKey: .sourceY) ?? centerY

        let legacyDiameter = try c.decodeIfPresent(Double.self, forKey: .diameterNorm)
        if let w = try c.decodeIfPresent(Double.self, forKey: .widthNorm),
           let h = try c.decodeIfPresent(Double.self, forKey: .heightNorm) {
            widthNorm = w
            heightNorm = h
        } else if let d = legacyDiameter {
            widthNorm = d
            heightNorm = d
        } else {
            widthNorm = Self.defaultWidthNorm
            heightNorm = Self.defaultHeightNorm
        }

        magnification = try c.decodeIfPresent(Double.self, forKey: .magnification) ?? Self.defaultMagnification
        rotationDegrees = try c.decodeIfPresent(Double.self, forKey: .rotationDegrees) ?? 0
        sourceLocked = try c.decodeIfPresent(Bool.self, forKey: .sourceLocked) ?? false
        connectorVisible = try c.decodeIfPresent(Bool.self, forKey: .connectorVisible) ?? true
        shape = try c.decodeIfPresent(ProductLoupeShape.self, forKey: .shape) ?? .circle
        clamp()
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(centerX, forKey: .centerX)
        try c.encode(centerY, forKey: .centerY)
        try c.encode(sourceX, forKey: .sourceX)
        try c.encode(sourceY, forKey: .sourceY)
        try c.encode(widthNorm, forKey: .widthNorm)
        try c.encode(heightNorm, forKey: .heightNorm)
        // Keep diameterNorm for any older readers / fingerprints.
        try c.encode(diameterNorm, forKey: .diameterNorm)
        try c.encode(magnification, forKey: .magnification)
        try c.encode(rotationDegrees, forKey: .rotationDegrees)
        try c.encode(sourceLocked, forKey: .sourceLocked)
        try c.encode(connectorVisible, forKey: .connectorVisible)
        try c.encode(shape, forKey: .shape)
    }
}

/// Persistable loupe collection for one queue item.
struct ProductLoupeLayout: Codable, Equatable, Hashable {
    var loupes: [ProductLoupe]

    static let empty = ProductLoupeLayout(loupes: [])

    var isEmpty: Bool { loupes.isEmpty }

    var canAddMore: Bool { loupes.count < ProductLoupe.maxCountPerImage }

    func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    static func decoded(from data: Data?) -> ProductLoupeLayout? {
        guard let data else { return nil }
        return try? JSONDecoder().decode(ProductLoupeLayout.self, from: data)
    }

    var cacheFingerprint: String {
        guard !loupes.isEmpty else { return "0" }
        return loupes.map { loupe in
            String(
                format: "%@:%@:%.4f:%.4f:%.4f:%.4f:%.4f:%.4f:%.3f:%.2f:%d:%d",
                loupe.id.uuidString,
                loupe.shape.rawValue,
                loupe.centerX,
                loupe.centerY,
                loupe.sourceX,
                loupe.sourceY,
                loupe.widthNorm,
                loupe.heightNorm,
                loupe.magnification,
                loupe.rotationDegrees,
                loupe.sourceLocked ? 1 : 0,
                loupe.connectorVisible ? 1 : 0
            )
        }.joined(separator: "|")
    }
}

// MARK: - Onboarding preference (UI-only)

enum LoupeOnboardingPreference {
    private static let key = "hasSeenLoupeLockHint"

    static var hasSeenLockHint: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key) }
    }
}

// MARK: - Geometry

enum LoupeGeometry {
    static func imagePoint(normalizedX: Double, normalizedY: Double, in fit: CGRect) -> CGPoint {
        CGPoint(
            x: fit.minX + CGFloat(normalizedX) * fit.width,
            y: fit.minY + CGFloat(normalizedY) * fit.height
        )
    }

    /// Display size in the same coordinate space as `fit` (aspect-fit image rect).
    static func displaySize(for loupe: ProductLoupe, in fit: CGRect) -> CGSize {
        let minEdge = min(fit.width, fit.height)
        return CGSize(
            width: CGFloat(loupe.widthNorm) * minEdge,
            height: CGFloat(loupe.heightNorm) * minEdge
        )
    }

    static func displayRect(for loupe: ProductLoupe, in fit: CGRect) -> CGRect {
        let size = displaySize(for: loupe, in: fit)
        let center = imagePoint(normalizedX: loupe.centerX, normalizedY: loupe.centerY, in: fit)
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func pixelSize(for loupe: ProductLoupe, imageSize: CGSize) -> CGSize {
        let minEdge = min(imageSize.width, imageSize.height)
        return CGSize(
            width: CGFloat(loupe.widthNorm) * minEdge,
            height: CGFloat(loupe.heightNorm) * minEdge
        )
    }

    static func displayRect(for loupe: ProductLoupe, imageSize: CGSize) -> CGRect {
        let size = pixelSize(for: loupe, imageSize: imageSize)
        let center = CGPoint(
            x: CGFloat(loupe.centerX) * imageSize.width,
            y: CGFloat(loupe.centerY) * imageSize.height
        )
        return CGRect(
            x: center.x - size.width / 2,
            y: center.y - size.height / 2,
            width: size.width,
            height: size.height
        )
    }

    static func cornerRadius(for loupe: ProductLoupe, size: CGSize) -> CGFloat {
        switch loupe.shape {
        case .circle:
            return min(size.width, size.height) / 2
        case .capsule:
            return min(size.width, size.height) / 2
        case .roundedRectangle:
            return min(size.width, size.height) * 0.18
        }
    }

    static func shapePath(for loupe: ProductLoupe, in rect: CGRect) -> CGPath {
        let radius = cornerRadius(for: loupe, size: rect.size)
        switch loupe.shape {
        case .circle:
            return CGPath(ellipseIn: rect, transform: nil)
        case .capsule:
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .roundedRectangle:
            return CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
        }
    }

    static func rotationRadians(for loupe: ProductLoupe) -> CGFloat {
        CGFloat(loupe.rotationDegrees * .pi / 180)
    }

    /// Axis-aligned bounds of the loupe after rotation (for chrome placement / hit testing).
    static func axisAlignedBounds(for loupe: ProductLoupe, displayRect rect: CGRect) -> CGRect {
        let radians = rotationRadians(for: loupe)
        guard abs(radians) > 0.0001 else { return rect }
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let corners = [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.maxX, y: rect.maxY)
        ]
        let rotated = corners.map { rotatePoint($0, around: c, by: radians) }
        let xs = rotated.map(\.x)
        let ys = rotated.map(\.y)
        let minX = xs.min() ?? rect.minX
        let maxX = xs.max() ?? rect.maxX
        let minY = ys.min() ?? rect.minY
        let maxY = ys.max() ?? rect.maxY
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func rotatePoint(_ point: CGPoint, around center: CGPoint, by radians: CGFloat) -> CGPoint {
        let cosA = cos(radians)
        let sinA = sin(radians)
        let dx = point.x - center.x
        let dy = point.y - center.y
        return CGPoint(
            x: center.x + dx * cosA - dy * sinA,
            y: center.y + dx * sinA + dy * cosA
        )
    }

    /// Perimeter attachment for connector against the *rotated* loupe perimeter.
    static func edgePoint(for loupe: ProductLoupe, displayRect rect: CGRect, toward from: CGPoint) -> CGPoint {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let dx = from.x - center.x
        let dy = from.y - center.y
        let len = hypot(dx, dy)
        guard len > 0.5 else { return center }

        let radians = rotationRadians(for: loupe)
        if loupe.shape == .circle {
            // Circle outline is rotation-invariant.
            let r = min(rect.width, rect.height) / 2 - 1.5
            return CGPoint(x: center.x + dx / len * max(0, r), y: center.y + dy / len * max(0, r))
        }

        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
            .insetBy(dx: 1.0, dy: 1.0)
        let localPath = shapePath(for: loupe, in: local)
        var transform = CGAffineTransform(translationX: center.x, y: center.y)
            .rotated(by: radians)
        guard let path = localPath.copy(using: &transform) else {
            return CGPoint(x: center.x + dx / len * (rect.width / 2), y: center.y + dy / len * (rect.height / 2))
        }

        let dir = CGPoint(x: dx / len, y: dy / len)
        var lo: CGFloat = 0
        var hi: CGFloat = len + max(rect.width, rect.height)
        for _ in 0..<28 {
            let mid = (lo + hi) / 2
            let p = CGPoint(x: center.x + dir.x * mid, y: center.y + dir.y * mid)
            if path.contains(p, using: .winding, transform: .identity) {
                lo = mid
            } else {
                hi = mid
            }
        }
        return CGPoint(x: center.x + dir.x * lo, y: center.y + dir.y * lo)
    }
}

// MARK: - Working image (editor)

enum LoupeEditorWorkingImage {
    /// Longest edge for live Loupe editing — keeps gesture redraws off full export resolution.
    static let maxLongEdge: CGFloat = 1536

    static func prepare(from source: UIImage) -> UIImage {
        guard let cg = source.cgImage else { return source }
        let pixelW = CGFloat(cg.width)
        let pixelH = CGFloat(cg.height)
        let longest = max(pixelW, pixelH)
        guard longest > maxLongEdge, pixelW > 1, pixelH > 1 else {
            // Normalize to scale=1 pixel-aligned bitmap so editor/preview share the same math basis.
            return normalizeToPixelBitmap(source)
        }

        let scale = maxLongEdge / longest
        let target = CGSize(
            width: max(1, (pixelW * scale).rounded(.down)),
            height: max(1, (pixelH * scale).rounded(.down))
        )
        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: target, format: format)
            return renderer.image { _ in
                UIImage(cgImage: cg, scale: 1, orientation: .up)
                    .draw(in: CGRect(origin: .zero, size: target))
            }
        }
    }

    /// Ensures `UIImage.size` matches `cgImage` pixel size at scale 1 (fixes WYSIWYG scale drift).
    static func normalizeToPixelBitmap(_ source: UIImage) -> UIImage {
        guard let cg = source.cgImage else { return source }
        let pixelSize = CGSize(width: cg.width, height: cg.height)
        if source.scale == 1,
           abs(source.size.width - pixelSize.width) < 0.5,
           abs(source.size.height - pixelSize.height) < 0.5,
           source.imageOrientation == .up {
            return source
        }
        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
            return renderer.image { _ in
                UIImage(cgImage: cg, scale: 1, orientation: .up)
                    .draw(in: CGRect(origin: .zero, size: pixelSize))
            }
        }
    }
}

// MARK: - Composite cache

enum LoupeCompositeCache {
    private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 6
        c.totalCostLimit = 48 * 1024 * 1024
        return c
    }()

    private static func cacheKey(productID: UUID, base: UIImage, layout: ProductLoupeLayout) -> NSString {
        let imageKey = base.cgImage.map { Unmanaged.passUnretained($0).toOpaque() }
            ?? Unmanaged.passUnretained(base).toOpaque()
        let w = base.cgImage?.width ?? Int(base.size.width * base.scale)
        let h = base.cgImage?.height ?? Int(base.size.height * base.scale)
        return "\(productID.uuidString)-\(imageKey)-\(w)x\(h)-\(layout.cacheFingerprint)" as NSString
    }

    static func composited(base: UIImage, productID: UUID, layout: ProductLoupeLayout) -> UIImage {
        guard !layout.isEmpty else { return base }
        let key = cacheKey(productID: productID, base: base, layout: layout)
        if let hit = cache.object(forKey: key) { return hit }
        let result = LoupeRenderer.composite(base: base, layout: layout)
        let cost = result.cgImage.map { $0.bytesPerRow * $0.height } ?? (Int(result.size.width * result.size.height) * 4)
        cache.setObject(result, forKey: key, cost: max(1, cost))
        return result
    }

    static func invalidate(productID: UUID) {
        _ = productID
        removeAll()
    }

    static func removeAll() {
        cache.removeAllObjects()
    }
}

// MARK: - Canonical renderer (Editor + Preview + Export)

enum LoupeRenderer {
    /// Live-editor callout tile cache — keyed without display center so moves stay cheap.
    private static let liveTileCache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 24
        c.totalCostLimit = 32 * 1024 * 1024
        return c
    }()

    static func clearLiveTileCache() {
        liveTileCache.removeAllObjects()
    }

    static func cachedCallout(base: UIImage, loupe: ProductLoupe, displaySize: CGSize) -> UIImage {
        let baseKey = base.cgImage.map { Unmanaged.passUnretained($0).toOpaque() }
            ?? Unmanaged.passUnretained(base).toOpaque()
        let key = "\(loupe.liveContentCacheKey)|\(baseKey)|\(Int(displaySize.width))x\(Int(displaySize.height))" as NSString
        if let hit = liveTileCache.object(forKey: key) { return hit }
        let image = renderCallout(base: base, loupe: loupe, displaySize: displaySize)
        let cost = image.cgImage.map { $0.bytesPerRow * $0.height } ?? 1
        liveTileCache.setObject(image, forKey: key, cost: max(1, cost))
        return image
    }

    /// Full-image composite for Preview / export.
    static func composite(base: UIImage, layout: ProductLoupeLayout) -> UIImage {
        guard !layout.isEmpty, let cg = base.cgImage else { return base }
        let pixelSize = CGSize(width: cg.width, height: cg.height)
        guard pixelSize.width > 2, pixelSize.height > 2 else { return base }
        let drawBase = UIImage(cgImage: cg, scale: 1, orientation: .up)

        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: pixelSize, format: format)
            return renderer.image { ctx in
                let bounds = CGRect(origin: .zero, size: pixelSize)
                drawBase.draw(in: bounds)
                let cgCtx = ctx.cgContext
                for loupe in layout.loupes.prefix(ProductLoupe.maxCountPerImage) where loupe.shouldDrawConnector {
                    drawConnector(loupe, in: cgCtx, imageSize: pixelSize)
                }
                for loupe in layout.loupes.prefix(ProductLoupe.maxCountPerImage) {
                    drawLoupe(loupe, base: drawBase, in: cgCtx, imageSize: pixelSize)
                }
            }
        }
    }

    /// Isolated callout tile for the Loupe editor — **same math** as `drawLoupe`.
    static func renderCallout(base: UIImage, loupe: ProductLoupe, displaySize: CGSize, screenScale: CGFloat = UIScreen.main.scale) -> UIImage {
        guard let cg = base.cgImage else {
            return UIImage()
        }
        let imageSize = CGSize(width: cg.width, height: cg.height)
        let modelSize = LoupeGeometry.pixelSize(for: loupe, imageSize: imageSize)
        guard modelSize.width > 2, modelSize.height > 2,
              displaySize.width > 2, displaySize.height > 2 else {
            return UIImage()
        }

        let outW = max(2, (displaySize.width * screenScale).rounded())
        let outH = max(2, (displaySize.height * screenScale).rounded())
        let outSize = CGSize(width: outW, height: outH)
        let drawBase = UIImage(cgImage: cg, scale: 1, orientation: .up)

        return autoreleasepool {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            format.opaque = false
            let renderer = UIGraphicsImageRenderer(size: outSize, format: format)
            let image = renderer.image { ctx in
                let localRect = CGRect(origin: .zero, size: outSize)
                // Editor applies `.rotationEffect` for live slider performance — keep tile unrotated.
                drawMagnifiedContent(
                    loupe: loupe,
                    base: drawBase,
                    imageSize: imageSize,
                    displayRect: localRect,
                    modelSize: modelSize,
                    in: ctx.cgContext,
                    stroke: true,
                    lineScale: outW / max(modelSize.width, 1),
                    applyLoupeRotation: false
                )
            }
            return UIImage(cgImage: image.cgImage ?? cg, scale: screenScale, orientation: .up)
        }
    }

    private static func drawLoupe(
        _ loupe: ProductLoupe,
        base: UIImage,
        in cg: CGContext,
        imageSize: CGSize
    ) {
        let rect = LoupeGeometry.displayRect(for: loupe, imageSize: imageSize)
        let modelSize = rect.size
        guard modelSize.width > 4, modelSize.height > 4 else { return }
        drawMagnifiedContent(
            loupe: loupe,
            base: base,
            imageSize: imageSize,
            displayRect: rect,
            modelSize: modelSize,
            in: cg,
            stroke: true,
            lineScale: 1
        )
    }

    /// Canonical magnification draw.
    /// Rotates shape + magnified content as one object around `displayRect` center.
    /// Visible source region = `(modelWidth/mag) × (modelHeight/mag)` centered on source.
    private static func drawMagnifiedContent(
        loupe: ProductLoupe,
        base: UIImage,
        imageSize: CGSize,
        displayRect: CGRect,
        modelSize: CGSize,
        in cg: CGContext,
        stroke: Bool,
        lineScale: CGFloat,
        applyLoupeRotation: Bool = true
    ) {
        let mag = CGFloat(loupe.magnification)
        guard mag > 0.01, modelSize.width > 0.5, modelSize.height > 0.5 else { return }

        let source = CGPoint(
            x: CGFloat(loupe.sourceX) * imageSize.width,
            y: CGFloat(loupe.sourceY) * imageSize.height
        )

        // Uniform scale so content is never stretched. Aspects of displayRect and modelSize match by construction.
        let scale = mag * (displayRect.width / modelSize.width)
        let radians = applyLoupeRotation ? LoupeGeometry.rotationRadians(for: loupe) : 0
        let localRect = CGRect(
            x: -displayRect.width / 2,
            y: -displayRect.height / 2,
            width: displayRect.width,
            height: displayRect.height
        )

        cg.saveGState()
        cg.translateBy(x: displayRect.midX, y: displayRect.midY)
        if abs(radians) > 0.0001 {
            cg.rotate(by: radians)
        }
        cg.addPath(LoupeGeometry.shapePath(for: loupe, in: localRect))
        cg.clip()
        cg.interpolationQuality = .high
        cg.scaleBy(x: scale, y: scale)
        cg.translateBy(x: -source.x, y: -source.y)
        base.draw(in: CGRect(origin: .zero, size: imageSize))
        cg.restoreGState()

        guard stroke else { return }
        let minEdge = min(imageSize.width, imageSize.height)
        let whiteW = max(1.5, minEdge * 0.006) * lineScale
        let blackW = max(0.75, minEdge * 0.003) * lineScale
        cg.saveGState()
        cg.translateBy(x: displayRect.midX, y: displayRect.midY)
        if abs(radians) > 0.0001 {
            cg.rotate(by: radians)
        }
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.92).cgColor)
        cg.setLineWidth(whiteW)
        cg.addPath(LoupeGeometry.shapePath(for: loupe, in: localRect.insetBy(dx: whiteW * 0.25, dy: whiteW * 0.25)))
        cg.strokePath()
        cg.setStrokeColor(UIColor.black.withAlphaComponent(0.28).cgColor)
        cg.setLineWidth(blackW)
        cg.addPath(LoupeGeometry.shapePath(for: loupe, in: localRect.insetBy(dx: -blackW * 0.5, dy: -blackW * 0.5)))
        cg.strokePath()
        cg.restoreGState()
    }

    private static func drawConnector(
        _ loupe: ProductLoupe,
        in cg: CGContext,
        imageSize: CGSize
    ) {
        let rect = LoupeGeometry.displayRect(for: loupe, imageSize: imageSize)
        guard rect.width > 4, rect.height > 4 else { return }
        let source = CGPoint(
            x: CGFloat(loupe.sourceX) * imageSize.width,
            y: CGFloat(loupe.sourceY) * imageSize.height
        )
        let edge = LoupeGeometry.edgePoint(for: loupe, displayRect: rect, toward: source)
        let minEdge = min(imageSize.width, imageSize.height)

        cg.saveGState()
        cg.setStrokeColor(UIColor.white.withAlphaComponent(0.55).cgColor)
        cg.setLineWidth(max(1, minEdge * 0.0022))
        cg.setLineCap(.round)
        cg.move(to: source)
        cg.addLine(to: edge)
        cg.strokePath()
        cg.setStrokeColor(UIColor.black.withAlphaComponent(0.22).cgColor)
        cg.setLineWidth(max(0.5, minEdge * 0.0012))
        cg.move(to: source)
        cg.addLine(to: edge)
        cg.strokePath()
        cg.restoreGState()
    }
}
