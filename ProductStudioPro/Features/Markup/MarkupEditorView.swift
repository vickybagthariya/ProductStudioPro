import SwiftUI
import UIKit
import PencilKit

/// PencilKit markup with system tool picker. Saving uses SwiftUI `dismiss` only.
struct MarkupEditorSheet: View {
    let baseImage: UIImage
    var onSave: (UIImage) -> Void
    var onDiscard: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        MarkupEditorBridge(
            baseImage: baseImage,
            onSave: { merged in
                onSave(merged)
                dismiss()
            },
            onDiscard: {
                onDiscard()
                dismiss()
            }
        )
        .ignoresSafeArea()
    }
}

struct MarkupEditorBridge: UIViewControllerRepresentable {
    let baseImage: UIImage
    let onSave: (UIImage) -> Void
    let onDiscard: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSave: onSave, onDiscard: onDiscard)
    }

    func makeUIViewController(context: Context) -> UINavigationController {
        let root = MarkupViewController()
        root.coordinator = context.coordinator
        root.baseImage = baseImage
        let nav = UINavigationController(rootViewController: root)
        nav.modalPresentationStyle = .fullScreen
        return nav
    }

    func updateUIViewController(_ uiViewController: UINavigationController, context: Context) {}

    final class Coordinator {
        let onSave: (UIImage) -> Void
        let onDiscard: () -> Void
        init(onSave: @escaping (UIImage) -> Void, onDiscard: @escaping () -> Void) {
            self.onSave = onSave
            self.onDiscard = onDiscard
        }
    }
}

// MARK: - Geometry helpers

private func aspectFitRect(imageSize: CGSize, in rect: CGRect) -> CGRect {
    guard imageSize.width > 1, imageSize.height > 1 else { return rect }
    let ws = rect.width / imageSize.width
    let hs = rect.height / imageSize.height
    let s = min(ws, hs)
    let w = imageSize.width * s
    let h = imageSize.height * s
    return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
}

private func flipImageHorizontally(_ image: UIImage) -> UIImage {
    let format = UIGraphicsImageRendererFormat.default()
    format.scale = image.scale
    format.opaque = false
    let r = UIGraphicsImageRenderer(size: image.size, format: format)
    return r.image { ctx in
        let c = ctx.cgContext
        c.translateBy(x: image.size.width, y: 0)
        c.scaleBy(x: -1, y: 1)
        image.draw(in: CGRect(origin: .zero, size: image.size))
    }
}

private final class MarkupPassthroughOverlay: UIView {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha >= 0.01 else { return nil }
        guard bounds.contains(point) else { return nil }
        for subview in subviews.reversed() {
            let sp = subview.convert(point, from: self)
            if let hit = subview.hitTest(sp, with: event) { return hit }
        }
        return nil
    }
}

// MARK: - Text color / box fill presets (Canva-style)

private enum MarkupColorPickTarget {
    case text
    case textGradientEnd
    case textOutline
    case boxPrimary
    case boxSecondary
}

enum MarkupTextColorPresets {
    static let textGradients: [(String, UIColor, UIColor)] = [
        ("Sunset", UIColor(hexString: "#FF6B6B") ?? .orange, UIColor(hexString: "#FFE66D") ?? .yellow),
        ("Ocean", UIColor(hexString: "#2193B0") ?? .cyan, UIColor(hexString: "#6DD5ED") ?? .systemTeal),
        ("Berry", UIColor(hexString: "#8E2DE2") ?? .purple, UIColor(hexString: "#FF6FD8") ?? .systemPink),
        ("Forest", UIColor(hexString: "#11998E") ?? .green, UIColor(hexString: "#38EF7D") ?? .systemGreen),
        ("Fire", UIColor(hexString: "#FF512F") ?? .orange, UIColor(hexString: "#F09819") ?? .yellow),
        ("Aurora", UIColor(hexString: "#00C9FF") ?? .cyan, UIColor(hexString: "#92FE9D") ?? .green),
        ("Royal", UIColor(hexString: "#141E30") ?? .black, UIColor(hexString: "#243B55") ?? .darkGray),
        ("Rose Gold", UIColor(hexString: "#B76E79") ?? .systemPink, UIColor(hexString: "#FFD1DC") ?? .systemPink),
        ("Mono", .white, UIColor(white: 0.72, alpha: 1)),
        ("Ink", UIColor(hexString: "#0F2027") ?? .black, UIColor(hexString: "#2C5364") ?? .gray),
        ("Coral", UIColor(hexString: "#FF9B85") ?? .systemPink, UIColor(hexString: "#FF6B6B") ?? .red),
        ("Lavender", UIColor(hexString: "#CE93D8") ?? .systemPurple, UIColor(hexString: "#6A1B9A") ?? .purple),
        ("Gold", UIColor(hexString: "#FFF4D6") ?? .white, UIColor(hexString: "#C9A227") ?? .yellow),
        ("Neon", UIColor(hexString: "#7026C5") ?? .purple, UIColor(hexString: "#E03BFF") ?? .magenta),
        ("Mint Fade", UIColor(hexString: "#283F3B") ?? .darkGray, UIColor(hexString: "#99DDC8") ?? .systemTeal),
        ("Peach", UIColor(hexString: "#FFF8F2") ?? .white, UIColor(hexString: "#E8A598") ?? .systemPink),
    ]

    static let boxGradients: [(String, UIColor, UIColor)] = [
        ("Dark", UIColor(hexString: "#0E111A") ?? .black, UIColor(hexString: "#2A3358") ?? .darkGray),
        ("Slate", UIColor(hexString: "#37474F") ?? .gray, UIColor(hexString: "#78909C") ?? .lightGray),
        ("Warm", UIColor(hexString: "#BF360C") ?? .brown, UIColor(hexString: "#FF8F00") ?? .orange),
        ("Cool", UIColor(hexString: "#0D47A1") ?? .blue, UIColor(hexString: "#29B6F6") ?? .cyan),
        ("Glass", UIColor(white: 1, alpha: 0.18), UIColor(white: 1, alpha: 0.06)),
        ("Mint", UIColor(hexString: "#283F3B") ?? .darkGray, UIColor(hexString: "#99DDC8") ?? .systemTeal),
        ("Night", UIColor(hexString: "#0F0C29") ?? .black, UIColor(hexString: "#302B63") ?? .purple),
        ("Sunrise", UIColor(hexString: "#FF512F") ?? .orange, UIColor(hexString: "#DD2476") ?? .systemPink),
        ("Ocean", UIColor(hexString: "#134E5E") ?? .systemTeal, UIColor(hexString: "#71B280") ?? .green),
        ("Smoke", UIColor(hexString: "#1A1A1E") ?? .black, UIColor(hexString: "#5A5A68") ?? .gray),
        ("Wine", UIColor(hexString: "#880E4F") ?? .systemPink, UIColor(hexString: "#EC407A") ?? .systemPink),
        ("Forest", UIColor(hexString: "#1B5E20") ?? .green, UIColor(hexString: "#7CB342") ?? .green),
        ("Sand", UIColor(hexString: "#FFF3E0") ?? .white, UIColor(hexString: "#E8C9A0") ?? .brown),
        ("Blush", UIColor(hexString: "#FCE4EC") ?? .white, UIColor(hexString: "#F8BBD0") ?? .systemPink),
        ("Violet", UIColor(hexString: "#2A114A") ?? .purple, UIColor(hexString: "#E03BFF") ?? .magenta),
        ("Aurora", UIColor(hexString: "#0B1026") ?? .black, UIColor(hexString: "#00C9B7") ?? .cyan),
    ]
}

private func markupGradientPatternColor(size: CGSize, start: UIColor, end: UIColor) -> UIColor {
    guard size.width > 2, size.height > 2 else { return start }
    let format = UIGraphicsImageRendererFormat()
    format.scale = UIScreen.main.scale
    format.opaque = false
    let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
        let colors = [start.cgColor, end.cgColor] as CFArray
        let space = CGColorSpaceCreateDeviceRGB()
        if let g = CGGradient(colorsSpace: space, colors: colors, locations: [0, 1]) {
            ctx.cgContext.drawLinearGradient(
                g,
                start: CGPoint(x: 0, y: size.height / 2),
                end: CGPoint(x: size.width, y: size.height / 2),
                options: []
            )
        }
    }
    return UIColor(patternImage: img)
}

// MARK: - Canva-style text toolbar UI

/// Friendly system font faces — never expose raw `.AppleSystemUIFont` to users.
enum MarkupFontPreset: String, CaseIterable {
    case system = "System"
    case rounded = "Rounded"
    case serif = "Serif"
    case monospaced = "Monospaced"

    var descriptor: UIFontDescriptor {
        let base: UIFont
        switch self {
        case .system:
            base = .systemFont(ofSize: 17, weight: .semibold)
        case .rounded:
            if let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
                .withDesign(.rounded) {
                return d
            }
            base = .systemFont(ofSize: 17, weight: .semibold)
        case .serif:
            if let d = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .body)
                .withDesign(.serif) {
                return d
            }
            base = .systemFont(ofSize: 17, weight: .semibold)
        case .monospaced:
            base = .monospacedSystemFont(ofSize: 17, weight: .semibold)
        }
        return base.fontDescriptor
    }

    static func displayName(for descriptor: UIFontDescriptor) -> String {
        let font = UIFont(descriptor: descriptor, size: 17)
        let family = font.familyName
        let lower = family.lowercased()
        if let design = descriptor.object(forKey: UIFontDescriptor.AttributeName(rawValue: "NSCTFontUIUsageAttribute")) as? String {
            let d = design.lowercased()
            if d.contains("rounded") { return "Rounded" }
            if d.contains("serif") { return "Serif" }
            if d.contains("mono") { return "Monospaced" }
        }
        // Compare against known preset descriptors.
        for preset in allCases {
            let presetFont = UIFont(descriptor: preset.descriptor, size: 17)
            if font.fontName == presetFont.fontName || family == presetFont.familyName {
                return preset.rawValue
            }
        }
        if lower.contains("rounded") { return "Rounded" }
        if lower.contains("serif") || lower.contains("new york") || lower.contains("times") { return "Serif" }
        if lower.contains("mono") || lower.contains("menlo") || lower.contains("courier") { return "Monospaced" }
        if family.hasPrefix(".") || lower.contains("system") || lower.contains("sf pro") || lower.contains("helvetica neue") {
            return "System"
        }
        return family.hasPrefix(".") ? "System" : family
    }
}

final class CanvaToolbarButton: UIButton {
    var isCanvaSelected = false {
        didSet { refreshChrome() }
    }

    private var traits = UITraitCollection.current

    init(symbol: String, accessibility: String) {
        super.init(frame: .zero)
        let img = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 14, weight: .semibold))
        setImage(img, for: .normal)
        layer.cornerRadius = DS.Radius.chip
        layer.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        accessibilityLabel = accessibility
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        widthAnchor.constraint(equalToConstant: 34).isActive = true
        refreshChrome()
        DSUIKit.installPressFeedback(on: self, scale: DS.Motion.pressScaleIcon)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func applyTraits(_ traits: UITraitCollection) {
        self.traits = traits
        refreshChrome()
    }

    private func refreshChrome() {
        tintColor = isCanvaSelected
            ? MarkupEditorChromeUIKit.accent(traits)
            : MarkupEditorChromeUIKit.primaryText(traits)
        backgroundColor = isCanvaSelected
            ? MarkupEditorChromeUIKit.chipSelected(traits)
            : .clear
        layer.borderWidth = 0
        accessibilityTraits = isCanvaSelected ? [.button, .selected] : .button
    }
}

private final class CanvaColorSwatchButton: UIControl {
    let swatch = UIView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        swatch.isUserInteractionEnabled = false
        swatch.layer.cornerRadius = 8
        swatch.layer.borderWidth = 1.5
        swatch.layer.borderColor = MarkupEditorChromeUIKit.divider(traitCollection).cgColor
        swatch.translatesAutoresizingMaskIntoConstraints = false
        addSubview(swatch)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 34),
            widthAnchor.constraint(equalToConstant: 34),
            swatch.centerXAnchor.constraint(equalTo: centerXAnchor),
            swatch.centerYAnchor.constraint(equalTo: centerYAnchor),
            swatch.widthAnchor.constraint(equalToConstant: 22),
            swatch.heightAnchor.constraint(equalToConstant: 22),
        ])
        DSUIKit.installPressFeedback(on: self, scale: DS.Motion.pressScaleCompact)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func setColor(_ color: UIColor) {
        swatch.backgroundColor = color
    }

    func applyTraits(_ traits: UITraitCollection) {
        swatch.layer.borderColor = MarkupEditorChromeUIKit.divider(traits).cgColor
    }
}

// Text inspector + group sheets live in MarkupTextChrome.swift

// MARK: - Canva-style text element (style model + display/edit split)

enum MarkupTextBackgroundStyle: String, CaseIterable {
    case transparent = "Clear"
    case solid = "Color"
    case gradient = "Gradient"
    case glass = "Glass"
}

/// Single source of truth for how a text box looks — toolbar edits this, then we rebuild the string.
struct MarkupTextElementStyle {
    static let placeholder = "Double-tap to edit"

    var plainText: String = ""
    var fontSize: CGFloat = 24
    var isBold = true
    var isItalic = false
    var isUnderline = false
    var isStrikethrough = false
    var textColor: UIColor = .white
    /// Second stop for gradient text; independent from box fill colors.
    var textGradientEndColor: UIColor = UIColor(hexString: "#99DDC8") ?? .systemTeal
    var usesTextGradient = false
    var outlineColor: UIColor = .black
    var outlineWidth: CGFloat = 0
    var alignment: NSTextAlignment = .center
    var fontDescriptor: UIFontDescriptor = UIFont.systemFont(ofSize: 17, weight: .semibold).fontDescriptor

    func copy() -> MarkupTextElementStyle {
        self
    }

    var trimmedText: String {
        plainText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func coreAttributes(usePlaceholderStyle: Bool = false, gradientPatternSize: CGSize? = nil) -> [NSAttributedString.Key: Any] {
        var fontTraits: UIFontDescriptor.SymbolicTraits = []
        if isBold { fontTraits.insert(.traitBold) }
        if isItalic { fontTraits.insert(.traitItalic) }
        let desc = fontDescriptor.withSymbolicTraits(fontTraits) ?? fontDescriptor
        let font = UIFont(descriptor: desc, size: fontSize)
        let p = NSMutableParagraphStyle()
        p.alignment = alignment
        let fg: UIColor
        if usePlaceholderStyle {
            fg = textColor.withAlphaComponent(0.55)
        } else if usesTextGradient, let sz = gradientPatternSize, sz.width > 2 {
            fg = markupGradientPatternColor(size: sz, start: textColor, end: textGradientEndColor)
        } else {
            fg = textColor
        }
        var attrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: fg,
            .paragraphStyle: p,
        ]
        if isUnderline { attrs[.underlineStyle] = NSUnderlineStyle.single.rawValue }
        if isStrikethrough { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
        if outlineWidth > 0.25 {
            attrs[.strokeColor] = outlineColor
            attrs[.strokeWidth] = -outlineWidth * 2
        }
        return attrs
    }

    func typingAttributes() -> [NSAttributedString.Key: Any] {
        coreAttributes(usePlaceholderStyle: false)
    }

    func attributedString(showPlaceholder: Bool, gradientPatternSize: CGSize? = nil) -> NSAttributedString {
        let empty = trimmedText.isEmpty
        let usePlaceholder = showPlaceholder && empty
        let string = usePlaceholder ? Self.placeholder : plainText
        return NSAttributedString(
            string: string,
            attributes: coreAttributes(usePlaceholderStyle: usePlaceholder, gradientPatternSize: gradientPatternSize)
        )
    }
}

final class MarkupTextBoxView: UIView, UITextViewDelegate {
    private enum ResizeCorner: Int {
        case topLeft, topRight, bottomLeft, bottomRight
    }

    static let minWidth: CGFloat = 80
    /// Visual handle diameter — keep small so selection chrome doesn't dominate the photo.
    private static let handleVisualSize: CGFloat = 11
    /// Invisible hit target around each handle for comfortable touch.
    private static let handleHitSize: CGFloat = 44
    private static let handleSize: CGFloat = handleHitSize
    /// iOS points (pt) — same unit as font size; ~12–16 pt is typical for caption labels.
    static let defaultContentPadding = UIEdgeInsets(top: 10, left: 16, bottom: 10, right: 16)
    static let defaultMarginHorizontal: CGFloat = 8

    static func minimumHeight(for fontSize: CGFloat, padding: UIEdgeInsets = defaultContentPadding) -> CGFloat {
        let font = UIFont.systemFont(ofSize: fontSize, weight: .semibold)
        return ceil(font.lineHeight) + padding.top + padding.bottom
    }

    let displayLabel = UILabel()
    let textView = UITextView()
    private let plateView = UIView()
    private var plateGradientLayer: CAGradientLayer?
    private var blurView: UIVisualEffectView?
    private let selectionRing = UIView()
    private var resizeHandles: [ResizeCorner: UIView] = [:]

    var boxID = UUID()
    var elementStyle = MarkupTextElementStyle()
    var contentPadding = MarkupTextBoxView.defaultContentPadding
    var marginHorizontal = MarkupTextBoxView.defaultMarginHorizontal
    var isEditingText = false
    private var resizeStartSize: CGSize = .zero
    private var resizeStartFontSize: CGFloat = 24
    private var pinchStartFontSize: CGFloat = 24
    private var plateLeading: NSLayoutConstraint!
    private var plateTrailing: NSLayoutConstraint!
    private var labelTop: NSLayoutConstraint!
    private var labelLeading: NSLayoutConstraint!
    private var labelTrailing: NSLayoutConstraint!
    private var labelBottom: NSLayoutConstraint!
    private var textViewTop: NSLayoutConstraint!
    private var textViewLeading: NSLayoutConstraint!
    private var textViewTrailing: NSLayoutConstraint!
    private var textViewBottom: NSLayoutConstraint!

    var baseFontSize: CGFloat {
        get { elementStyle.fontSize }
        set { elementStyle.fontSize = newValue }
    }

    var backgroundStyle: MarkupTextBackgroundStyle = .transparent {
        didSet { applyBackgroundStyle() }
    }
    /// Box fill — never synced with `elementStyle.textColor`.
    var fillColor: UIColor = UIColor(white: 0.08, alpha: 0.72)
    var fillSecondaryColor: UIColor = UIColor(white: 0.22, alpha: 0.88)
    var fillOpacity: CGFloat = 1.0

    weak var markupHost: MarkupViewController?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = true
        clipsToBounds = false

        plateView.translatesAutoresizingMaskIntoConstraints = false
        plateView.layer.cornerRadius = 12
        plateView.layer.cornerCurve = .continuous
        plateView.isUserInteractionEnabled = false
        addSubview(plateView)

        displayLabel.translatesAutoresizingMaskIntoConstraints = false
        displayLabel.numberOfLines = 0
        displayLabel.backgroundColor = .clear
        displayLabel.isUserInteractionEnabled = false
        addSubview(displayLabel)

        textView.translatesAutoresizingMaskIntoConstraints = false
        textView.backgroundColor = .clear
        textView.textContainerInset = contentPadding
        textView.textContainer.lineFragmentPadding = 0
        textView.delegate = self
        textView.isScrollEnabled = false
        textView.keyboardDismissMode = .interactive
        textView.allowsEditingTextAttributes = false
        textView.isHidden = true
        textView.isUserInteractionEnabled = false
        addSubview(textView)

        selectionRing.translatesAutoresizingMaskIntoConstraints = false
        selectionRing.layer.cornerRadius = 8
        selectionRing.layer.cornerCurve = .continuous
        selectionRing.layer.borderWidth = 1.25
        selectionRing.layer.borderColor = AppTheme.accentUIColor.withAlphaComponent(0.95).cgColor
        selectionRing.isUserInteractionEnabled = false
        selectionRing.isHidden = true
        addSubview(selectionRing)

        plateLeading = plateView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: marginHorizontal)
        plateTrailing = plateView.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -marginHorizontal)
        labelTop = displayLabel.topAnchor.constraint(equalTo: plateView.topAnchor, constant: contentPadding.top)
        labelLeading = displayLabel.leadingAnchor.constraint(equalTo: plateView.leadingAnchor, constant: contentPadding.left)
        labelTrailing = displayLabel.trailingAnchor.constraint(equalTo: plateView.trailingAnchor, constant: -contentPadding.right)
        labelBottom = displayLabel.bottomAnchor.constraint(equalTo: plateView.bottomAnchor, constant: -contentPadding.bottom)
        textViewTop = textView.topAnchor.constraint(equalTo: plateView.topAnchor, constant: contentPadding.top)
        textViewLeading = textView.leadingAnchor.constraint(equalTo: plateView.leadingAnchor, constant: contentPadding.left)
        textViewTrailing = textView.trailingAnchor.constraint(equalTo: plateView.trailingAnchor, constant: -contentPadding.right)
        textViewBottom = textView.bottomAnchor.constraint(equalTo: plateView.bottomAnchor, constant: -contentPadding.bottom)

        NSLayoutConstraint.activate([
            plateView.topAnchor.constraint(equalTo: topAnchor),
            plateLeading,
            plateTrailing,
            plateView.bottomAnchor.constraint(equalTo: bottomAnchor),
            labelTop, labelLeading, labelTrailing, labelBottom,
            textViewTop, textViewLeading, textViewTrailing, textViewBottom,
            selectionRing.topAnchor.constraint(equalTo: topAnchor, constant: -1),
            selectionRing.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -1),
            selectionRing.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 1),
            selectionRing.bottomAnchor.constraint(equalTo: bottomAnchor, constant: 1),
        ])
        applyContentInsetsToViews()

        let pan = UIPanGestureRecognizer(target: self, action: #selector(handlePan(_:)))
        pan.delegate = self
        addGestureRecognizer(pan)

        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap))
        tap.delegate = self
        addGestureRecognizer(tap)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)

        let longPress = UILongPressGestureRecognizer(target: self, action: #selector(handleLongPress(_:)))
        longPress.minimumPressDuration = 0.45
        addGestureRecognizer(longPress)

        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(handlePinch(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)

        installResizeHandles()
        applyBackgroundStyle()
        refreshFromStyle()
    }

    private func installResizeHandles() {
        for corner in [ResizeCorner.topLeft, .topRight, .bottomLeft, .bottomRight] {
            let handle = UIView(frame: CGRect(x: 0, y: 0, width: Self.handleHitSize, height: Self.handleHitSize))
            handle.backgroundColor = .clear
            handle.isHidden = true
            handle.tag = corner.rawValue
            handle.isUserInteractionEnabled = true
            handle.accessibilityLabel = "Resize"
            handle.isAccessibilityElement = true

            let knob = UIView()
            knob.isUserInteractionEnabled = false
            knob.backgroundColor = AppTheme.accentUIColor
            knob.layer.cornerRadius = Self.handleVisualSize / 2
            knob.layer.borderWidth = 1.5
            knob.layer.borderColor = UIColor.white.cgColor
            knob.translatesAutoresizingMaskIntoConstraints = false
            handle.addSubview(knob)
            NSLayoutConstraint.activate([
                knob.centerXAnchor.constraint(equalTo: handle.centerXAnchor),
                knob.centerYAnchor.constraint(equalTo: handle.centerYAnchor),
                knob.widthAnchor.constraint(equalToConstant: Self.handleVisualSize),
                knob.heightAnchor.constraint(equalToConstant: Self.handleVisualSize),
            ])

            let pan = UIPanGestureRecognizer(target: self, action: #selector(handleResizePan(_:)))
            pan.delegate = self
            handle.addGestureRecognizer(pan)
            addSubview(handle)
            resizeHandles[corner] = handle
        }
    }

    private func layoutResizeHandles() {
        let s = Self.handleHitSize
        let w = bounds.width
        let h = bounds.height
        resizeHandles[.topLeft]?.center = CGPoint(x: 0, y: 0)
        resizeHandles[.topRight]?.center = CGPoint(x: w, y: 0)
        resizeHandles[.bottomLeft]?.center = CGPoint(x: 0, y: h)
        resizeHandles[.bottomRight]?.center = CGPoint(x: w, y: h)
        resizeHandles.values.forEach { $0.bounds = CGRect(x: 0, y: 0, width: s, height: s) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func applyContentInsetsToViews() {
        plateLeading.constant = marginHorizontal
        plateTrailing.constant = -marginHorizontal
        labelTop.constant = contentPadding.top
        labelLeading.constant = contentPadding.left
        labelTrailing.constant = -contentPadding.right
        labelBottom.constant = -contentPadding.bottom
        textViewTop.constant = contentPadding.top
        textViewLeading.constant = contentPadding.left
        textViewTrailing.constant = -contentPadding.right
        textViewBottom.constant = -contentPadding.bottom
        textView.textContainerInset = .zero
        textView.textContainer.lineFragmentPadding = 0
    }

    func copyState(from source: MarkupTextBoxView) {
        elementStyle = source.elementStyle.copy()
        contentPadding = source.contentPadding
        marginHorizontal = source.marginHorizontal
        backgroundStyle = source.backgroundStyle
        fillColor = source.fillColor
        fillSecondaryColor = source.fillSecondaryColor
        fillOpacity = source.fillOpacity
        applyContentInsetsToViews()
        applyBackgroundStyle()
        refreshFromStyle()
    }

    func refreshFromStyle() {
        layoutIfNeeded()
        let patternSize = CGSize(width: max(40, plateView.bounds.width), height: max(20, plateView.bounds.height))
        let attr = elementStyle.attributedString(showPlaceholder: !isEditingText, gradientPatternSize: patternSize)
        displayLabel.attributedText = attr
        if isEditingText {
            applyStyleToEditorPreservingSelection()
        }
    }

    func applyStyleToEditorPreservingSelection() {
        guard isEditingText else { return }
        let selected = textView.selectedRange
        let plain = textView.text ?? ""
        elementStyle.plainText = plain
        // Solid color while typing — gradient pattern on UITextView tiles incorrectly.
        let attrs = elementStyle.coreAttributes(usePlaceholderStyle: false)
        textView.attributedText = NSAttributedString(string: plain, attributes: attrs)
        textView.typingAttributes = attrs
        textView.textAlignment = elementStyle.alignment
        textView.textColor = elementStyle.textColor
        let length = (textView.text as NSString).length
        let loc = min(selected.location, length)
        let len = min(selected.length, max(0, length - loc))
        textView.selectedRange = NSRange(location: loc, length: len)
    }

    func pullPlainTextFromEditor() {
        elementStyle.plainText = textView.text ?? ""
    }

    func beginEditing() {
        guard !isEditingText else {
            textView.becomeFirstResponder()
            return
        }
        isEditingText = true
        textView.isHidden = false
        textView.isUserInteractionEnabled = true
        textView.isScrollEnabled = true
        displayLabel.isHidden = true
        markupHost?.installTypingAccessory(on: textView)
        applyStyleToEditorPreservingSelection()
        applyBackgroundStyle()
        setSelected(true)
        // Defer first-responder so panel layout / selection chrome cannot steal focus.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isEditingText else { return }
            self.textView.becomeFirstResponder()
            let length = (self.textView.text as NSString).length
            self.textView.selectedRange = NSRange(location: length, length: 0)
        }
    }

    func endEditingText() {
        guard isEditingText else { return }
        pullPlainTextFromEditor()
        isEditingText = false
        textView.resignFirstResponder()
        textView.isHidden = true
        textView.isUserInteractionEnabled = false
        displayLabel.isHidden = false
        refreshFromStyle()
        applyBackgroundStyle()
    }

    func setSelected(_ selected: Bool) {
        selectionRing.isHidden = !selected
        let showChrome = selected && !isEditingText
        resizeHandles.values.forEach { $0.isHidden = !showChrome }
        if selected { layoutResizeHandles() }
    }

    var hasText: Bool {
        !elementStyle.trimmedText.isEmpty
    }

    var exportAttributedText: NSAttributedString {
        let sz = CGSize(width: max(40, plateView.bounds.width), height: max(20, plateView.bounds.height))
        return elementStyle.attributedString(showPlaceholder: false, gradientPatternSize: sz)
    }

    func applyBackgroundStyle() {
        blurView?.removeFromSuperview()
        blurView = nil
        plateGradientLayer?.removeFromSuperlayer()
        plateGradientLayer = nil
        plateView.backgroundColor = .clear
        plateView.layer.borderWidth = 0

        switch backgroundStyle {
        case .transparent:
            plateView.backgroundColor = .clear
            plateView.layer.borderWidth = isEditingText ? 0 : 1
            plateView.layer.borderColor = UIColor.label.withAlphaComponent(0.18).cgColor
        case .solid:
            plateView.backgroundColor = fillColor.withAlphaComponent(fillOpacity)
            plateView.layer.borderWidth = 0
            plateView.layer.borderColor = nil
        case .gradient:
            plateView.layer.borderWidth = 1
            plateView.layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
            let g = CAGradientLayer()
            g.cornerRadius = plateView.layer.cornerRadius
            g.colors = [
                fillColor.withAlphaComponent(fillOpacity).cgColor,
                fillSecondaryColor.withAlphaComponent(fillOpacity * 0.85).cgColor,
            ]
            g.startPoint = CGPoint(x: 0, y: 0)
            g.endPoint = CGPoint(x: 1, y: 1)
            plateGradientLayer = g
            plateView.layer.insertSublayer(g, at: 0)
            syncPlateGradientFrame()
        case .glass:
            let blur = UIVisualEffectView(effect: UIBlurEffect(style: .systemUltraThinMaterialDark))
            blur.translatesAutoresizingMaskIntoConstraints = false
            blur.isUserInteractionEnabled = false
            blur.layer.cornerRadius = 12
            blur.layer.cornerCurve = .continuous
            blur.clipsToBounds = true
            blur.alpha = fillOpacity
            plateView.addSubview(blur)
            NSLayoutConstraint.activate([
                blur.topAnchor.constraint(equalTo: plateView.topAnchor),
                blur.leadingAnchor.constraint(equalTo: plateView.leadingAnchor),
                blur.trailingAnchor.constraint(equalTo: plateView.trailingAnchor),
                blur.bottomAnchor.constraint(equalTo: plateView.bottomAnchor),
            ])
            blurView = blur
            plateView.layer.borderWidth = 1
            plateView.layer.borderColor = UIColor.white.withAlphaComponent(0.28).cgColor
        }
    }

    private func syncPlateGradientFrame() {
        guard let g = plateGradientLayer else { return }
        g.frame = plateView.bounds
        g.cornerRadius = plateView.layer.cornerRadius
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        syncPlateGradientFrame()
        layoutResizeHandles()
    }

    func resizeToFitText(maxWidth: CGFloat, maxHeight: CGFloat) {
        let insetW = contentPadding.left + contentPadding.right + marginHorizontal * 2
        let insetH = contentPadding.top + contentPadding.bottom
        let minH = Self.minimumHeight(for: elementStyle.fontSize, padding: contentPadding)
        let contentWidth = max(40, maxWidth - insetW)
        displayLabel.preferredMaxLayoutWidth = contentWidth
        let target = CGSize(width: contentWidth, height: .greatestFiniteMagnitude)
        let fitted = displayLabel.sizeThatFits(target)
        var f = frame
        f.size.width = min(maxWidth, max(Self.minWidth, fitted.width + insetW))
        let contentH = max(minH, fitted.height + insetH)
        f.size.height = min(maxHeight, contentH)
        frame = f
        layoutIfNeeded()
        if isEditingText {
            textView.isScrollEnabled = f.height >= maxHeight - 1
        }
    }

    @objc private func handleLongPress(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began else { return }
        markupHost?.showTextBoxActionMenu(for: self, sourceView: self)
    }

    @objc private func handleTap() {
        markupHost?.selectTextBox(self, beginEditing: false)
    }

    @objc private func handleDoubleTap() {
        // Ensure selection + keyboard even if the box was already selected.
        markupHost?.selectTextBox(self, beginEditing: true)
    }

    @objc private func handlePan(_ g: UIPanGestureRecognizer) {
        guard !isEditingText, let host = markupHost, host.isTextBoxSelected(self) else { return }
        if g.state == .began { host.selectTextBox(self, beginEditing: false) }
        let t = g.translation(in: superview)
        center = CGPoint(x: center.x + t.x, y: center.y + t.y)
        g.setTranslation(.zero, in: superview)
        host.constrainTextBox(self)
    }

    @objc private func handleResizePan(_ g: UIPanGestureRecognizer) {
        guard !isEditingText,
              let host = markupHost,
              let handle = g.view,
              let corner = ResizeCorner(rawValue: handle.tag) else { return }
        if g.state == .began {
            host.selectTextBox(self, beginEditing: false)
            resizeStartSize = frame.size
            resizeStartFontSize = elementStyle.fontSize
        }
        let t = g.translation(in: superview)
        var f = frame
        let minW = Self.minWidth
        let minH = Self.minimumHeight(for: elementStyle.fontSize, padding: contentPadding)
        switch corner {
        case .bottomRight:
            f.size.width = max(minW, f.width + t.x)
            f.size.height = max(minH, f.height + t.y)
        case .bottomLeft:
            f.origin.x += t.x
            f.size.width = max(minW, f.width - t.x)
            f.size.height = max(minH, f.height + t.y)
        case .topRight:
            f.origin.y += t.y
            f.size.width = max(minW, f.width + t.x)
            f.size.height = max(minH, f.height - t.y)
        case .topLeft:
            f.origin.x += t.x
            f.origin.y += t.y
            f.size.width = max(minW, f.width - t.x)
            f.size.height = max(minH, f.height - t.y)
        }
        frame = f
        g.setTranslation(.zero, in: superview)
        let scale = max(0.35, min(3.2, f.width / max(1, resizeStartSize.width)))
        elementStyle.fontSize = max(12, min(72, resizeStartFontSize * scale))
        refreshFromStyle()
        host.constrainTextBox(self)
        if g.state == .ended || g.state == .cancelled {
            host.resizeTextBox(self)
        }
    }

    @objc private func handlePinch(_ g: UIPinchGestureRecognizer) {
        guard !isEditingText, markupHost?.isTextBoxSelected(self) == true else { return }
        if g.state == .began { pinchStartFontSize = elementStyle.fontSize }
        if g.state == .changed {
            let factor = CGFloat(min(2.5, max(0.4, g.scale)))
            elementStyle.fontSize = max(12, min(72, pinchStartFontSize * factor))
            refreshFromStyle()
            markupHost?.resizeTextBox(self)
            markupHost?.constrainTextBox(self)
        }
    }

    func textViewDidBeginEditing(_ textView: UITextView) {
        isEditingText = true
        markupHost?.textBoxDidBeginEditing(self)
    }

    func textViewDidEndEditing(_ textView: UITextView) {
        endEditingText()
        markupHost?.textBoxDidEndEditing(self)
    }

    func textViewDidChange(_ textView: UITextView) {
        elementStyle.plainText = textView.text ?? ""
        applyStyleToEditorPreservingSelection()
        markupHost?.resizeTextBox(self)
        applyBackgroundStyle()
        markupHost?.ensureActiveTextBoxVisible(animated: false)
    }

    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        if isEditingText, gestureRecognizer is UIPanGestureRecognizer || gestureRecognizer is UIPinchGestureRecognizer {
            return false
        }
        if gestureRecognizer is UIPanGestureRecognizer || gestureRecognizer is UIPinchGestureRecognizer {
            return markupHost?.isTextBoxSelected(self) == true
        }
        return super.gestureRecognizerShouldBegin(gestureRecognizer)
    }
}

extension MarkupTextBoxView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPanGestureRecognizer || gestureRecognizer is UIPinchGestureRecognizer
    }
}

// MARK: - Markup view controller

final class MarkupViewController: UIViewController, UIColorPickerViewControllerDelegate, UIFontPickerViewControllerDelegate {
    var coordinator: MarkupEditorBridge.Coordinator!
    var baseImage: UIImage!

    fileprivate let imageView = UIImageView()
    fileprivate let canvas = PKCanvasView()
    private let overlayHost = MarkupPassthroughOverlay()
    fileprivate(set) var toolPicker: PKToolPicker?
    private var textBoxes: [MarkupTextBoxView] = []
    private weak var selectedTextBox: MarkupTextBoxView?
    private enum MarkupInteractionMode {
        case idle
        case draw
        case text
    }

    private var interactionMode: MarkupInteractionMode = .idle
    private let textModeButton = UIButton(type: .system)
    private let drawModeButton = UIButton(type: .system)
    private let modeSelector = UIStackView()
    private weak var panelTitleLabel: UILabel?
    private weak var panelDoneButton: UIButton?
    private weak var moreMenuButton: UIBarButtonItem?
    private var colorPickTarget: MarkupColorPickTarget = .text
    private let bottomDock = UIView()
    private let bottomToolBar = UIStackView()
    private var bottomDockHeight: NSLayoutConstraint!
    private var bottomDockBottomConstraint: NSLayoutConstraint!
    private let textCustomizePanel = UIView()
    private let textCustomizeScroll = UIScrollView()
    private let subsheetHost = UIView()
    private var isTextSubsheetOpen = false
    lazy var canvaTextToolbar = MarkupCanvaTextToolbar()
    private var imageBottomToToolbar: NSLayoutConstraint!
    private var imageBottomToCustomize: NSLayoutConstraint!
    private var customizePanelHeight: NSLayoutConstraint!
    private var keyboardOverlap: CGFloat = 0
    private var isEditingText = false
    private var isTextCustomizePanelVisible = false

    var currentMaxTextWidth: CGFloat { imageRectInOverlay().width - 16 }
    var currentMaxTextHeight: CGFloat { imageRectInOverlay().height * 0.88 }

    private let bottomToolbarHeight: CGFloat = 48
    /// Main Text inspector — tall enough for header + rows + actions without clipping.
    private let textCustomizeCompactHeight: CGFloat = 352
    private let textCustomizeExpandedHeight: CGFloat = 352
    private let textCustomizeSubsheetHeight: CGFloat = 352
    /// Lifts the Text / Draw dock above the floating PencilKit tool palette.
    private let pencilToolbarClearance: CGFloat = 84
    private var dockSheetSurface: DSOperationalSheetSurfaceView?
    private var textPanelSheetSurface: DSOperationalSheetSurfaceView?
    private weak var panelHeaderDivider: UIView?
    private weak var panelGrabber: UIView?

    override func viewDidLoad() {
        super.viewDidLoad()
        applyMarkupChrome()
        imageView.image = baseImage
        imageView.contentMode = .scaleAspectFit
        imageView.translatesAutoresizingMaskIntoConstraints = false
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.drawingPolicy = .anyInput
        canvas.tool = PKInkingTool(.pen, color: .label, width: 4)
        let canvasTap = UITapGestureRecognizer(target: self, action: #selector(canvasBackgroundTapped(_:)))
        canvasTap.cancelsTouchesInView = false
        canvasTap.delegate = self
        canvas.addGestureRecognizer(canvasTap)
        overlayHost.translatesAutoresizingMaskIntoConstraints = false
        overlayHost.backgroundColor = .clear

        navigationItem.title = "Markup"
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Cancel",
            style: .plain,
            target: self,
            action: #selector(cancelTapped)
        )
        navigationItem.leftBarButtonItem?.accessibilityLabel = "Cancel"

        let undoBtn = UIBarButtonItem(
            image: UIImage(systemName: "arrow.uturn.backward"),
            style: .plain,
            target: self,
            action: #selector(undoDrawingTapped)
        )
        undoBtn.accessibilityLabel = "Undo"
        let redoBtn = UIBarButtonItem(
            image: UIImage(systemName: "arrow.uturn.forward"),
            style: .plain,
            target: self,
            action: #selector(redoDrawingTapped)
        )
        redoBtn.accessibilityLabel = "Redo"

        let moreBtn = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: makeMoreMenu())
        moreBtn.accessibilityLabel = "More"
        moreMenuButton = moreBtn
        let doneBtn = UIBarButtonItem(
            image: UIImage(systemName: "checkmark"),
            style: .done,
            target: self,
            action: #selector(saveTapped)
        )
        doneBtn.accessibilityLabel = "Done"

        navigationItem.rightBarButtonItems = [doneBtn, moreBtn]
        // Place Undo/Redo beside the title area on the leading side of the trailing group via left items stack.
        navigationItem.leftBarButtonItems = [
            navigationItem.leftBarButtonItem!,
            undoBtn,
            redoBtn,
        ]

        setupBottomChrome()
        canvaTextToolbar.configure(host: self)
        canvaTextToolbar.updateAppearance(for: traitCollection)
        registerKeyboardObservers()
        updateModeButtonChrome()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (self: MarkupViewController, _) in
            self.applyMarkupChrome()
        }
    }

    @objc private func undoDrawingTapped() {
        canvas.undoManager?.undo()
        refreshMoreMenu()
    }

    @objc private func redoDrawingTapped() {
        canvas.undoManager?.redo()
        refreshMoreMenu()
    }

    private func makeMoreMenu() -> UIMenu {
        var children: [UIMenuElement] = [
            UIAction(title: "Flip image", image: UIImage(systemName: "arrow.left.and.right")) { [weak self] _ in
                self?.flipImageTapped()
            },
        ]
        if !canvas.drawing.strokes.isEmpty {
            children.append(
                UIAction(title: "Clear drawing", image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    self?.canvas.drawing = PKDrawing()
                    self?.refreshMoreMenu()
                }
            )
        }
        if selectedTextBox != nil {
            children.append(
                UIAction(title: "Delete selected text", image: UIImage(systemName: "text.badge.minus"), attributes: .destructive) { [weak self] _ in
                    self?.deleteSelectedTextBox()
                    self?.refreshMoreMenu()
                }
            )
        }
        return UIMenu(children: children)
    }

    private func refreshMoreMenu() {
        moreMenuButton?.menu = makeMoreMenu()
    }

    /// Stable panel height for the calm group inspector.
    private var textInspectorPanelHeight: CGFloat { textCustomizeCompactHeight }

    func textInspectorDisclosureChanged(expanded: Bool) {
        // Kept for compatibility — grouped sheets no longer expand the dock tray.
        _ = expanded
    }

    func textGroupSheetDidDismiss() {
        canvaTextToolbar.refreshFor(activeBox())
        refreshMoreMenu()
    }

    func presentTextGroupSheet(_ group: MarkupTextGroup) {
        guard activeBox() != nil else { return }
        commitActiveTextEditing()
        let sheet = MarkupTextGroupSheetController(group: group)
        sheet.host = self
        let nav = UINavigationController(rootViewController: sheet)
        nav.modalPresentationStyle = .pageSheet
        MarkupSheetChrome.applySheetPresentation(nav, detent: group.detent)
        let presenter = navigationController ?? self
        let presentBlock = {
            presenter.present(nav, animated: true)
        }
        if presenter.presentedViewController != nil {
            presenter.dismiss(animated: true, completion: presentBlock)
        } else {
            presentBlock()
        }
    }

    func activeBoxForInspector() -> MarkupTextBoxView? { activeBox() }

    func markupStyleDidChangeFromInspector() {
        markupStyleDidChange()
        canvaTextToolbar.refreshFor(activeBox())
        refreshMoreMenu()
    }

    func applyFontPreset(_ preset: MarkupFontPreset) {
        guard let box = activeBox() else { return }
        box.elementStyle.fontDescriptor = preset.descriptor
        markupStyleDidChange()
    }

    func applyTextGradientPresetIndex(_ index: Int) {
        let presets = MarkupTextColorPresets.textGradients
        guard index >= 0, index < presets.count, let box = activeBox() else { return }
        let p = presets[index]
        box.elementStyle.textColor = p.1
        box.elementStyle.textGradientEndColor = p.2
        box.elementStyle.usesTextGradient = true
        markupStyleDidChange()
    }

    func applyBoxGradientPresetIndex(_ index: Int) {
        let presets = MarkupTextColorPresets.boxGradients
        guard index >= 0, index < presets.count, let box = activeBox() else { return }
        let p = presets[index]
        box.fillColor = p.1
        box.fillSecondaryColor = p.2
        box.backgroundStyle = .gradient
        markupStyleDidChange()
    }

    func nudgeInspectorPadding(_ delta: CGFloat) {
        adjustPadding(horizontal: delta, vertical: delta)
        canvaTextToolbar.refreshFor(activeBox())
    }

    func nudgeInspectorMargin(_ delta: CGFloat) {
        adjustMargin(delta)
        canvaTextToolbar.refreshFor(activeBox())
    }

    private func applyMarkupChrome() {
        let traits = traitCollection
        view.backgroundColor = MarkupEditorChromeUIKit.pageBackground(traits)
        bottomDock.backgroundColor = MarkupEditorChromeUIKit.dockBackground(traits)
        textCustomizePanel.backgroundColor = MarkupEditorChromeUIKit.panelBackground(traits)
        panelTitleLabel?.textColor = MarkupEditorChromeUIKit.primaryText(traits)
        panelDoneButton?.setTitleColor(MarkupEditorChromeUIKit.headerActionText(traits), for: .normal)
        canvaTextToolbar.updateAppearance(for: traits)
        updateModeButtonChrome()
    }

    private func updateModeButtonChrome() {
        let traits = traitCollection
        let accent = MarkupEditorChromeUIKit.accent(traits)
        let idle = MarkupEditorChromeUIKit.secondaryText(traits)
        let textSelected = interactionMode == .text
        let drawSelected = interactionMode == .draw
        styleModeButton(textModeButton, selected: textSelected, accent: accent, idle: idle)
        styleModeButton(drawModeButton, selected: drawSelected, accent: accent, idle: idle)
        textModeButton.accessibilityValue = textSelected ? "Selected" : "Not selected"
        drawModeButton.accessibilityValue = drawSelected ? "Selected" : "Not selected"
    }

    private func styleModeButton(_ button: UIButton, selected: Bool, accent: UIColor, idle: UIColor) {
        var config = button.configuration ?? .plain()
        config.baseForegroundColor = selected ? accent : idle
        config.background.backgroundColor = selected ? accent.withAlphaComponent(0.14) : .clear
        button.configuration = config
    }

    private func syncDrawingToolsVisibility() {
        let showPencil = interactionMode == .draw && !isTextCustomizePanelVisible && !isEditingText
        setDrawingToolsVisible(showPencil)
        canvas.isUserInteractionEnabled = interactionMode == .draw && !isTextCustomizePanelVisible
        updatePencilDockInset(showPencil: showPencil)
        if showPencil {
            view.bringSubviewToFront(textCustomizePanel)
            view.bringSubviewToFront(bottomDock)
        }
    }

    private func updatePencilDockInset(showPencil: Bool) {
        bottomDockBottomConstraint?.constant = showPencil ? -pencilToolbarClearance : 0
        bottomDock.layer.zPosition = showPencil ? 100 : 20
        DSUIKit.animateOperationalSheet { self.view.layoutIfNeeded() }
    }

    private func elevateMarkupChrome() {
        view.bringSubviewToFront(textCustomizePanel)
        view.bringSubviewToFront(bottomDock)
    }

    func installTypingAccessory(on textView: UITextView) {
        let bar = UIToolbar()
        bar.barStyle = traitCollection.userInterfaceStyle == .dark ? .black : .default
        bar.isTranslucent = true
        bar.sizeToFit()
        let flex = UIBarButtonItem(barButtonSystemItem: .flexibleSpace, target: nil, action: nil)
        let done = UIBarButtonItem(
            title: "Done",
            style: .done,
            target: self,
            action: #selector(finishTypingTapped)
        )
        done.tintColor = MarkupEditorChromeUIKit.headerActionText(traitCollection)
        bar.items = [flex, done]
        textView.inputAccessoryView = bar
    }

    @objc func finishTypingTapped() {
        commitActiveTextEditing()
    }

    @objc func panelHeaderTapped() {
        // Main Text inspector Done: finish keyboard editing, keep selection, close inspector.
        if isTextSubsheetOpen {
            closeTextSubsheet()
        }
        commitActiveTextEditing()
        if let box = selectedTextBox {
            box.setSelected(true)
        }
        setTextCustomizePanelVisible(false)
        interactionMode = .text
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        refreshMoreMenu()
    }

    private func commitActiveTextEditing() {
        view.endEditing(true)
        for box in textBoxes where box.isEditingText || box.textView.isFirstResponder {
            box.pullPlainTextFromEditor()
            box.isEditingText = false
            box.textView.resignFirstResponder()
            box.textView.isHidden = true
            box.textView.isUserInteractionEnabled = false
            box.displayLabel.isHidden = false
            box.refreshFromStyle()
            box.applyBackgroundStyle()
            resizeTextBox(box)
        }
        isEditingText = false
        syncDrawingToolsVisibility()
        if let box = selectedTextBox ?? activeBox() {
            box.setSelected(true)
            canvaTextToolbar.refreshFor(box)
        }
    }

    @objc func enterTextMode() {
        let alreadyInText = interactionMode == .text
        interactionMode = .text
        updateModeButtonChrome()
        syncDrawingToolsVisibility()

        if alreadyInText, selectedTextBox == nil {
            // Reselecting Text must never be a dead tap.
            if textBoxes.isEmpty {
                addTextBox(focus: true)
            } else {
                setTextCustomizePanelVisible(true)
                canvaTextToolbar.refreshFor(nil)
            }
            return
        }

        if textBoxes.isEmpty {
            addTextBox(focus: true)
        } else if let box = selectedTextBox ?? textBoxes.last {
            selectTextBox(box, beginEditing: false)
        } else {
            setTextCustomizePanelVisible(true)
        }
    }

    private func setupBottomChrome() {
        bottomToolBar.axis = .horizontal
        bottomToolBar.spacing = DS.Space.stack
        bottomToolBar.distribution = .fill
        bottomToolBar.alignment = .center
        bottomToolBar.translatesAutoresizingMaskIntoConstraints = false
        bottomDock.translatesAutoresizingMaskIntoConstraints = false
        bottomDock.backgroundColor = .clear

        let dockSurface = DSOperationalSheetSurfaceView()
        dockSurface.translatesAutoresizingMaskIntoConstraints = false
        dockSheetSurface = dockSurface
        bottomDock.insertSubview(dockSurface, at: 0)
        NSLayoutConstraint.activate([
            dockSurface.topAnchor.constraint(equalTo: bottomDock.topAnchor),
            dockSurface.leadingAnchor.constraint(equalTo: bottomDock.leadingAnchor),
            dockSurface.trailingAnchor.constraint(equalTo: bottomDock.trailingAnchor),
            dockSurface.bottomAnchor.constraint(equalTo: bottomDock.bottomAnchor),
        ])

        bottomToolBar.backgroundColor = .clear
        bottomToolBar.isLayoutMarginsRelativeArrangement = true
        bottomToolBar.layoutMargins = UIEdgeInsets(
            top: 6,
            left: DSUIKit.contentHorizontalPadding,
            bottom: 6,
            right: DSUIKit.contentHorizontalPadding
        )

        modeSelector.axis = .horizontal
        modeSelector.spacing = 6
        modeSelector.distribution = .fillEqually
        modeSelector.translatesAutoresizingMaskIntoConstraints = false
        configureModeButton(textModeButton, title: "Text", symbol: "textformat")
        configureModeButton(drawModeButton, title: "Draw", symbol: "pencil.tip")
        textModeButton.addAction(UIAction { [weak self] _ in self?.enterTextMode() }, for: .touchUpInside)
        drawModeButton.addAction(UIAction { [weak self] _ in self?.enterDrawMode() }, for: .touchUpInside)
        modeSelector.addArrangedSubview(textModeButton)
        modeSelector.addArrangedSubview(drawModeButton)
        modeSelector.heightAnchor.constraint(equalToConstant: 34).isActive = true
        bottomToolBar.addArrangedSubview(modeSelector)

        textCustomizePanel.translatesAutoresizingMaskIntoConstraints = false
        textCustomizePanel.backgroundColor = .clear
        textCustomizePanel.clipsToBounds = true
        textCustomizePanel.layer.cornerRadius = 16
        textCustomizePanel.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        textCustomizePanel.layer.cornerCurve = .continuous
        textCustomizePanel.isHidden = true

        let panelSurface = DSOperationalSheetSurfaceView()
        panelSurface.translatesAutoresizingMaskIntoConstraints = false
        textPanelSheetSurface = panelSurface
        textCustomizePanel.addSubview(panelSurface)
        NSLayoutConstraint.activate([
            panelSurface.topAnchor.constraint(equalTo: textCustomizePanel.topAnchor),
            panelSurface.leadingAnchor.constraint(equalTo: textCustomizePanel.leadingAnchor),
            panelSurface.trailingAnchor.constraint(equalTo: textCustomizePanel.trailingAnchor),
            panelSurface.bottomAnchor.constraint(equalTo: textCustomizePanel.bottomAnchor),
        ])

        let grabber = UIView()
        grabber.translatesAutoresizingMaskIntoConstraints = false
        grabber.backgroundColor = UIColor.tertiaryLabel.withAlphaComponent(0.55)
        grabber.layer.cornerRadius = 2.5
        panelGrabber = grabber

        let panelTitle = UILabel()
        panelTitle.text = "Text"
        panelTitle.font = .systemFont(ofSize: 17, weight: .semibold)
        panelTitle.textColor = MarkupEditorChromeUIKit.primaryText(traitCollection)
        panelTitle.translatesAutoresizingMaskIntoConstraints = false
        panelTitle.setContentCompressionResistancePriority(.required, for: .vertical)
        panelTitleLabel = panelTitle

        let panelDone = UIButton(type: .system)
        panelDone.setTitle("Done", for: .normal)
        panelDone.titleLabel?.font = .systemFont(ofSize: 17, weight: .semibold)
        panelDone.setTitleColor(MarkupEditorChromeUIKit.headerActionText(traitCollection), for: .normal)
        panelDone.translatesAutoresizingMaskIntoConstraints = false
        panelDone.addTarget(self, action: #selector(panelHeaderTapped), for: .touchUpInside)
        panelDone.accessibilityLabel = "Done"
        panelDone.setContentCompressionResistancePriority(.required, for: .vertical)
        panelDoneButton = panelDone
        DSUIKit.installPressFeedback(on: panelDone, scale: DS.Motion.pressScaleCompact)

        let headerDivider = UIView()
        headerDivider.backgroundColor = MarkupEditorChromeUIKit.divider(traitCollection)
        headerDivider.translatesAutoresizingMaskIntoConstraints = false
        panelHeaderDivider = headerDivider

        textCustomizeScroll.translatesAutoresizingMaskIntoConstraints = false
        textCustomizeScroll.alwaysBounceVertical = true
        textCustomizeScroll.showsVerticalScrollIndicator = false
        textCustomizeScroll.contentInsetAdjustmentBehavior = .never
        subsheetHost.translatesAutoresizingMaskIntoConstraints = false
        subsheetHost.isHidden = true
        canvaTextToolbar.translatesAutoresizingMaskIntoConstraints = false

        textCustomizePanel.addSubview(grabber)
        textCustomizePanel.addSubview(panelTitle)
        textCustomizePanel.addSubview(panelDone)
        textCustomizePanel.addSubview(headerDivider)
        textCustomizePanel.addSubview(textCustomizeScroll)
        textCustomizePanel.addSubview(subsheetHost)
        textCustomizeScroll.addSubview(canvaTextToolbar)

        view.addSubview(imageView)
        view.addSubview(canvas)
        view.addSubview(overlayHost)
        view.addSubview(textCustomizePanel)
        view.addSubview(bottomDock)
        bottomDock.addSubview(bottomToolBar)
        bottomDock.layer.zPosition = 20
        textCustomizePanel.layer.zPosition = 19

        bottomDockHeight = bottomDock.heightAnchor.constraint(equalToConstant: bottomToolbarHeight)
        customizePanelHeight = textCustomizePanel.heightAnchor.constraint(equalToConstant: 0)
        imageBottomToToolbar = imageView.bottomAnchor.constraint(equalTo: bottomDock.topAnchor, constant: -4)
        imageBottomToCustomize = imageView.bottomAnchor.constraint(equalTo: textCustomizePanel.topAnchor, constant: -4)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
            imageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            imageView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            imageBottomToToolbar,
            canvas.topAnchor.constraint(equalTo: imageView.topAnchor),
            canvas.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
            overlayHost.topAnchor.constraint(equalTo: imageView.topAnchor),
            overlayHost.leadingAnchor.constraint(equalTo: imageView.leadingAnchor),
            overlayHost.trailingAnchor.constraint(equalTo: imageView.trailingAnchor),
            overlayHost.bottomAnchor.constraint(equalTo: imageView.bottomAnchor),
            textCustomizePanel.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            textCustomizePanel.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            textCustomizePanel.bottomAnchor.constraint(equalTo: bottomDock.topAnchor),
            customizePanelHeight,
            bottomDock.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bottomDock.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bottomDockHeight,
            bottomToolBar.topAnchor.constraint(equalTo: bottomDock.topAnchor),
            bottomToolBar.leadingAnchor.constraint(equalTo: bottomDock.leadingAnchor),
            bottomToolBar.trailingAnchor.constraint(equalTo: bottomDock.trailingAnchor),
            bottomToolBar.bottomAnchor.constraint(equalTo: bottomDock.safeAreaLayoutGuide.bottomAnchor),

            grabber.topAnchor.constraint(equalTo: textCustomizePanel.topAnchor, constant: 8),
            grabber.centerXAnchor.constraint(equalTo: textCustomizePanel.centerXAnchor),
            grabber.widthAnchor.constraint(equalToConstant: 36),
            grabber.heightAnchor.constraint(equalToConstant: 5),

            panelTitle.topAnchor.constraint(equalTo: grabber.bottomAnchor, constant: 12),
            panelTitle.leadingAnchor.constraint(equalTo: textCustomizePanel.leadingAnchor, constant: 20),
            panelDone.centerYAnchor.constraint(equalTo: panelTitle.centerYAnchor),
            panelDone.trailingAnchor.constraint(equalTo: textCustomizePanel.trailingAnchor, constant: -20),
            headerDivider.topAnchor.constraint(equalTo: panelTitle.bottomAnchor, constant: 12),
            headerDivider.leadingAnchor.constraint(equalTo: textCustomizePanel.leadingAnchor),
            headerDivider.trailingAnchor.constraint(equalTo: textCustomizePanel.trailingAnchor),
            headerDivider.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale),

            // Scroll fills remaining panel — no fixed height fighting the header.
            textCustomizeScroll.topAnchor.constraint(equalTo: headerDivider.bottomAnchor, constant: 4),
            textCustomizeScroll.leadingAnchor.constraint(equalTo: textCustomizePanel.leadingAnchor),
            textCustomizeScroll.trailingAnchor.constraint(equalTo: textCustomizePanel.trailingAnchor),
            textCustomizeScroll.bottomAnchor.constraint(equalTo: textCustomizePanel.bottomAnchor, constant: -8),

            // Legacy host kept collapsed so it cannot compress the header.
            subsheetHost.leadingAnchor.constraint(equalTo: textCustomizePanel.leadingAnchor),
            subsheetHost.trailingAnchor.constraint(equalTo: textCustomizePanel.trailingAnchor),
            subsheetHost.bottomAnchor.constraint(equalTo: textCustomizePanel.bottomAnchor),
            subsheetHost.heightAnchor.constraint(equalToConstant: 0),

            canvaTextToolbar.topAnchor.constraint(equalTo: textCustomizeScroll.contentLayoutGuide.topAnchor, constant: 4),
            canvaTextToolbar.leadingAnchor.constraint(equalTo: textCustomizeScroll.frameLayoutGuide.leadingAnchor, constant: 20),
            canvaTextToolbar.trailingAnchor.constraint(equalTo: textCustomizeScroll.frameLayoutGuide.trailingAnchor, constant: -20),
            canvaTextToolbar.bottomAnchor.constraint(equalTo: textCustomizeScroll.contentLayoutGuide.bottomAnchor, constant: -8),
            canvaTextToolbar.widthAnchor.constraint(equalTo: textCustomizeScroll.frameLayoutGuide.widthAnchor, constant: -40),
        ])
        bottomDockBottomConstraint = bottomDock.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor)
        bottomDockBottomConstraint.isActive = true
        updateBottomDockHeight()
    }

    private func configureModeButton(_ button: UIButton, title: String, symbol: String) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: symbol)
        config.imagePadding = 5
        config.imagePlacement = .leading
        config.cornerStyle = .capsule
        config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 14, weight: .semibold)
            return out
        }
        button.configuration = config
        button.accessibilityLabel = title
        DSUIKit.installPressFeedback(on: button, scale: DS.Motion.pressScaleCompact)
    }

    @objc private func modeSegmentTouched(_ sender: Any) {
        // Kept for compatibility with older call sites — mode uses dedicated buttons.
    }

    override func viewSafeAreaInsetsDidChange() {
        super.viewSafeAreaInsetsDidChange()
        updateBottomDockHeight()
    }

    private func updateBottomDockHeight() {
        bottomDockHeight?.constant = bottomToolbarHeight + view.safeAreaInsets.bottom
    }

    @objc func enterDrawMode() {
        interactionMode = .draw
        closeTextSubsheet()
        commitActiveTextEditing()
        deselectAllTextBoxes()
        setTextCustomizePanelVisible(false)
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        DispatchQueue.main.async { [weak self] in
            self?.elevateMarkupChrome()
        }
    }

    @objc func closeTextCustomizePanel() {
        closeTextSubsheet()
        commitActiveTextEditing()
        setTextCustomizePanelVisible(false)
        syncDrawingToolsVisibility()
    }

    // MARK: - Legacy entry points (redirected)

    @objc func openColorsSubsheet() { presentTextGroupSheet(.color) }
    @objc func openTextColorSubsheet() { presentTextGroupSheet(.color) }
    @objc func openBoxBackgroundSubsheet() { presentTextGroupSheet(.box) }
    @objc func openAlignmentSubsheet() { presentTextGroupSheet(.layout) }
    @objc func openSpacingSubsheet() { presentTextGroupSheet(.layout) }
    @objc func openTextSizeSubsheet() { presentTextGroupSheet(.style) }

    func closeTextSubsheet() {
        isTextSubsheetOpen = false
        subsheetHost.subviews.forEach { $0.removeFromSuperview() }
        subsheetHost.isHidden = true
        textCustomizeScroll.isHidden = false
        panelTitleLabel?.text = "Text"
        panelDoneButton?.setTitle("Done", for: .normal)
        if isTextCustomizePanelVisible {
            customizePanelHeight.constant = textInspectorPanelHeight
            UIView.animate(withDuration: 0.22) { self.view.layoutIfNeeded() }
        }
    }

    private func presentTextSubsheet(title: String, body: UIView) {
        // Intentionally disabled — formatting stays in the compact inspector.
        // Keep method so any residual callers do not crash.
        _ = title
        _ = body
        closeTextSubsheet()
    }

    private func setTextCustomizePanelVisible(_ visible: Bool) {
        isTextCustomizePanelVisible = visible
        textCustomizePanel.isHidden = !visible
        customizePanelHeight.constant = visible ? textInspectorPanelHeight : 0
        imageBottomToToolbar.isActive = !visible
        imageBottomToCustomize.isActive = visible

        if visible {
            if let box = activeBox() {
                selectTextBox(box, beginEditing: false)
            }
            canvaTextToolbar.refreshFor(activeBox())
        }
        syncDrawingToolsVisibility()

        // Matches the SwiftUI slide-up sheets' spring (response 0.36, damping 0.86).
        UIView.animate(withDuration: 0.36, delay: 0, usingSpringWithDamping: 0.86, initialSpringVelocity: 0) {
            self.view.layoutIfNeeded()
        }
        if visible {
            ensureActiveTextBoxVisible(animated: true)
            elevateMarkupChrome()
        }
    }

    @objc func focusSelectedTextBox() {
        guard let box = activeBox() else { return }
        selectTextBox(box, beginEditing: true)
    }

    func presentAuxiliary(_ controller: UIViewController) {
        syncDrawingToolsVisibility()
        let presenter = presentedViewController ?? navigationController ?? self
        controller.modalPresentationStyle = .pageSheet
        if let sheet = controller.sheetPresentationController {
            sheet.detents = [.medium(), .large()]
            sheet.selectedDetentIdentifier = .medium
            sheet.prefersGrabberVisible = true
            sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        }
        let presentBlock = { presenter.present(controller, animated: true) }
        // If a group sheet is already up, present the color/font picker from it.
        if let top = presentedViewController {
            top.present(controller, animated: true)
        } else if let nav = navigationController, nav.presentedViewController != nil {
            nav.presentedViewController?.present(controller, animated: true)
        } else {
            presentBlock()
        }
    }

    func isTextBoxSelected(_ box: MarkupTextBoxView) -> Bool {
        selectedTextBox === box
    }

    @objc private func canvasBackgroundTapped(_ gesture: UITapGestureRecognizer) {
        let point = gesture.location(in: overlayHost)
        guard !textBoxes.contains(where: { $0.frame.contains(point) }) else { return }
        commitActiveTextEditing()
        deselectAllTextBoxes()
        if interactionMode == .text {
            // Stay in Text mode with an actionable inspector (Add Text), not a dead control.
            setTextCustomizePanelVisible(true)
            canvaTextToolbar.refreshFor(nil)
        } else {
            interactionMode = .idle
            setTextCustomizePanelVisible(false)
        }
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        refreshMoreMenu()
    }

    private func deselectAllTextBoxes() {
        selectedTextBox?.endEditingText()
        selectedTextBox?.setSelected(false)
        selectedTextBox = nil
        canvaTextToolbar.refreshFor(nil)
    }

    private func setDrawingToolsVisible(_ visible: Bool) {
        guard let picker = toolPicker else { return }
        if visible {
            picker.addObserver(canvas)
            canvas.becomeFirstResponder()
            picker.setVisible(true, forFirstResponder: canvas)
        } else {
            picker.setVisible(false, forFirstResponder: canvas)
            canvas.resignFirstResponder()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func registerKeyboardObservers() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(keyboardWillChange(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        center.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillChange(_ note: Notification) {
        guard let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        let local = view.convert(frame, from: nil)
        keyboardOverlap = max(0, view.bounds.maxY - local.minY)
        if isEditingText { ensureActiveTextBoxVisible(animated: true) }
    }

    @objc private func keyboardWillHide(_ note: Notification) {
        keyboardOverlap = 0
    }

    func textBoxDidBeginEditing(_ box: MarkupTextBoxView) {
        isEditingText = true
        interactionMode = .text
        selectTextBox(box, beginEditing: false)
        canvaTextToolbar.refreshFor(box)
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        ensureActiveTextBoxVisible(animated: false)
    }

    func textBoxDidEndEditing(_ box: MarkupTextBoxView) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.textBoxes.contains(where: { $0.textView.isFirstResponder }) {
                self.isEditingText = true
                return
            }
            self.isEditingText = false
            box.setSelected(self.selectedTextBox === box)
            self.syncDrawingToolsVisibility()
        }
    }

    func ensureActiveTextBoxVisible(animated: Bool) {
        guard let box = selectedTextBox ?? textBoxes.first(where: { $0.textView.isFirstResponder }) else { return }
        let boxInView = box.convert(box.bounds, to: view)
        let panelH = isTextCustomizePanelVisible ? textInspectorPanelHeight : 0
        let safeBottom = view.bounds.height - keyboardOverlap - bottomToolbarHeight - panelH - 8
        guard boxInView.maxY > safeBottom else {
            constrainTextBox(box)
            return
        }
        let delta = boxInView.maxY - safeBottom
        var center = box.center
        center.y -= delta
        box.center = center
        constrainTextBox(box)
    }

    @objc func addTextBoxTapped() {
        addTextBox(focus: true)
    }

    func addTextBox(focus: Bool) {
        interactionMode = .text
        let box = MarkupTextBoxView(frame: .zero)
        box.markupHost = self
        // Default NEW text: white on dark 50% box — only applied to newly created objects.
        box.elementStyle.textColor = .white
        box.elementStyle.usesTextGradient = false
        box.elementStyle.plainText = ""
        box.elementStyle.fontSize = 24
        box.elementStyle.isBold = true
        box.elementStyle.alignment = .center
        box.backgroundStyle = .solid
        box.fillColor = .black
        box.fillOpacity = 0.50
        box.applyBackgroundStyle()
        box.refreshFromStyle()
        let ir = imageRectInOverlay()
        let w = min(ir.width - 24, 220)
        let h = max(44, MarkupTextBoxView.minimumHeight(for: box.elementStyle.fontSize, padding: box.contentPadding) + 8)
        box.frame = CGRect(x: ir.midX - w / 2, y: ir.midY - h / 2, width: w, height: h)
        overlayHost.addSubview(box)
        textBoxes.append(box)
        selectTextBox(box, beginEditing: focus)
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        refreshMoreMenu()
    }

    func selectTextBox(_ box: MarkupTextBoxView, beginEditing: Bool = false) {
        interactionMode = .text
        if selectedTextBox !== box {
            selectedTextBox?.endEditingText()
            selectedTextBox?.setSelected(false)
        }
        selectedTextBox = box
        box.setSelected(true)
        if !isTextCustomizePanelVisible {
            setTextCustomizePanelVisible(true)
        } else {
            canvaTextToolbar.refreshFor(box)
            syncDrawingToolsVisibility()
        }
        if beginEditing {
            // Begin editing after inspector is visible so keyboard is not interrupted by layout.
            DispatchQueue.main.async { [weak self, weak box] in
                guard let self, let box, self.selectedTextBox === box else { return }
                box.beginEditing()
            }
        }
        updateModeButtonChrome()
        refreshMoreMenu()
    }

    @objc func deleteSelectedTextBox() {
        guard let box = selectedTextBox else { return }
        removeTextBox(box)
    }

    private func removeTextBox(_ box: MarkupTextBoxView) {
        // Dismiss any open formatting sheet tied to this object.
        if let presented = presentedViewController ?? navigationController?.presentedViewController {
            presented.dismiss(animated: true)
        }
        textBoxes.removeAll { $0 === box }
        box.removeFromSuperview()
        if selectedTextBox === box {
            selectedTextBox = nil
        }
        // Remain in Text mode; keep inspector useful (Add Text) instead of a dead state.
        interactionMode = .text
        updateModeButtonChrome()
        setTextCustomizePanelVisible(true)
        canvaTextToolbar.refreshFor(nil)
        syncDrawingToolsVisibility()
        refreshMoreMenu()
    }

    @objc func duplicateSelectedTextBox() {
        guard let source = activeBox() else { return }
        duplicateTextBox(source)
    }

    func duplicateTextBox(_ source: MarkupTextBoxView) {
        let box = MarkupTextBoxView(frame: .zero)
        box.markupHost = self
        box.copyState(from: source)
        var f = source.frame
        f.origin.x += 14
        f.origin.y += 14
        box.frame = f
        overlayHost.addSubview(box)
        textBoxes.append(box)
        selectTextBox(box, beginEditing: false)
        resizeTextBox(box)
        constrainTextBox(box)
    }

    func showTextBoxActionMenu(for box: MarkupTextBoxView, sourceView: UIView) {
        selectTextBox(box, beginEditing: false)
        let sheet = UIAlertController(title: nil, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: "Edit text", style: .default) { [weak self, weak box] _ in
            guard let self, let box else { return }
            self.selectTextBox(box, beginEditing: true)
        })
        sheet.addAction(UIAlertAction(title: "Duplicate", style: .default) { [weak self, weak box] _ in
            guard let self, let box else { return }
            self.duplicateTextBox(box)
        })
        sheet.addAction(UIAlertAction(title: "Delete", style: .destructive) { [weak self, weak box] _ in
            guard let self, let box else { return }
            self.removeTextBox(box)
        })
        sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if let pop = sheet.popoverPresentationController {
            pop.sourceView = sourceView
            pop.sourceRect = sourceView.bounds
        }
        present(sheet, animated: true)
    }

    func resizeTextBox(_ box: MarkupTextBoxView) {
        box.resizeToFitText(maxWidth: currentMaxTextWidth, maxHeight: currentMaxTextHeight)
        constrainTextBox(box)
    }

    func constrainTextBox(_ box: MarkupTextBoxView) {
        let ir = imageRectInOverlay()
        guard ir.width > 20, ir.height > 20 else { return }
        var f = box.frame
        f.size.width = min(f.width, ir.width - 8)
        f.size.height = min(max(f.height, MarkupTextBoxView.minimumHeight(for: box.baseFontSize, padding: box.contentPadding)), ir.height - 8)
        if f.midX < ir.minX + f.width / 2 { f.origin.x = ir.minX + 4 }
        if f.midX > ir.maxX - f.width / 2 { f.origin.x = ir.maxX - f.width - 4 }
        if f.midY < ir.minY + f.height / 2 { f.origin.y = ir.minY + 4 }
        if f.midY > ir.maxY - f.height / 2 { f.origin.y = ir.maxY - f.height - 4 }
        box.frame = f
    }

    func imageRectInOverlay() -> CGRect {
        aspectFitRect(imageSize: baseImage.size, in: overlayHost.bounds)
    }

    private func activeBox() -> MarkupTextBoxView? {
        if let selectedTextBox { return selectedTextBox }
        if let editing = textBoxes.first(where: { $0.textView.isFirstResponder }) { return editing }
        return textBoxes.last
    }

    private func markupStyleDidChange() {
        guard let box = activeBox() else { return }
        box.refreshFromStyle()
        if box.isEditingText {
            box.applyStyleToEditorPreservingSelection()
        }
        box.applyBackgroundStyle()
        resizeTextBox(box)
        canvaTextToolbar.refreshFor(box)
    }

    @objc fileprivate func dismissCaptionKeyboard() {
        closeTextCustomizePanel()
    }

    @objc func shrinkCaptionFont() {
        guard let box = activeBox() else { return }
        box.elementStyle.fontSize = max(12, box.elementStyle.fontSize - 2)
        markupStyleDidChange()
    }

    @objc func growCaptionFont() {
        guard let box = activeBox() else { return }
        box.elementStyle.fontSize = min(72, box.elementStyle.fontSize + 2)
        markupStyleDidChange()
    }

    @objc func pickCaptionColor() {
        colorPickTarget = .text
        let picker = UIColorPickerViewController()
        picker.selectedColor = activeBox()?.elementStyle.textColor ?? .white
        picker.supportsAlpha = false
        picker.delegate = self
        presentAuxiliary(picker)
    }

    @objc func pickTextGradientEndColor() {
        colorPickTarget = .textGradientEnd
        let picker = UIColorPickerViewController()
        picker.selectedColor = activeBox()?.elementStyle.textGradientEndColor ?? .white
        picker.supportsAlpha = false
        picker.delegate = self
        presentAuxiliary(picker)
    }

    @objc func pickTextOutlineColor() {
        colorPickTarget = .textOutline
        let picker = UIColorPickerViewController()
        picker.selectedColor = activeBox()?.elementStyle.outlineColor ?? .black
        picker.supportsAlpha = false
        picker.delegate = self
        presentAuxiliary(picker)
    }

    @objc func pickBoxBackgroundColor() {
        colorPickTarget = .boxPrimary
        let picker = UIColorPickerViewController()
        picker.selectedColor = activeBox()?.fillColor ?? .black
        picker.supportsAlpha = true
        picker.delegate = self
        presentAuxiliary(picker)
    }

    @objc func pickBoxSecondaryColor() {
        colorPickTarget = .boxSecondary
        let picker = UIColorPickerViewController()
        picker.selectedColor = activeBox()?.fillSecondaryColor ?? .darkGray
        picker.supportsAlpha = true
        picker.delegate = self
        presentAuxiliary(picker)
    }

    @objc func applyTextGradientPreset(_ sender: UIButton) {
        let presets = MarkupTextColorPresets.textGradients
        guard sender.tag >= 0, sender.tag < presets.count, let box = activeBox() else { return }
        let p = presets[sender.tag]
        box.elementStyle.textColor = p.1
        box.elementStyle.textGradientEndColor = p.2
        box.elementStyle.usesTextGradient = true
        markupStyleDidChange()
    }

    @objc func applyBoxGradientPreset(_ sender: UIButton) {
        let presets = MarkupTextColorPresets.boxGradients
        guard sender.tag >= 0, sender.tag < presets.count, let box = activeBox() else { return }
        let p = presets[sender.tag]
        box.fillColor = p.1
        box.fillSecondaryColor = p.2
        box.backgroundStyle = .gradient
        markupStyleDidChange()
    }

    @objc fileprivate func shrinkPaddingHorizontal() { adjustPadding(horizontal: -2) }
    @objc fileprivate func growPaddingHorizontal() { adjustPadding(horizontal: 2) }
    @objc fileprivate func shrinkPaddingVertical() { adjustPadding(vertical: -2) }
    @objc fileprivate func growPaddingVertical() { adjustPadding(vertical: 2) }
    @objc fileprivate func shrinkMarginHorizontal() { adjustMargin(-2) }
    @objc fileprivate func growMarginHorizontal() { adjustMargin(2) }

    private func adjustPadding(horizontal: CGFloat = 0, vertical: CGFloat = 0) {
        guard let box = activeBox() else { return }
        if horizontal != 0 {
            box.contentPadding.left = max(0, min(48, box.contentPadding.left + horizontal))
            box.contentPadding.right = max(0, min(48, box.contentPadding.right + horizontal))
        }
        if vertical != 0 {
            box.contentPadding.top = max(0, min(48, box.contentPadding.top + vertical))
            box.contentPadding.bottom = max(0, min(48, box.contentPadding.bottom + vertical))
        }
        box.applyContentInsetsToViews()
        markupStyleDidChange()
    }

    private func adjustMargin(_ delta: CGFloat) {
        guard let box = activeBox() else { return }
        box.marginHorizontal = max(0, min(32, box.marginHorizontal + delta))
        box.applyContentInsetsToViews()
        markupStyleDidChange()
    }

    @objc func pickCaptionFontFace() {
        let vc = UIFontPickerViewController()
        vc.delegate = self
        presentAuxiliary(vc)
    }

    @objc func setBgTransparent() {
        guard let box = activeBox() else { return }
        box.backgroundStyle = .transparent
        markupStyleDidChange()
    }

    @objc func setBgSolid() {
        guard let box = activeBox() else { return }
        box.backgroundStyle = .solid
        if box.fillOpacity <= 0.01 { box.fillOpacity = 0.5 }
        markupStyleDidChange()
    }

    @objc func setBgGradient() {
        guard let box = activeBox() else { return }
        box.backgroundStyle = .gradient
        box.fillOpacity = 1.0
        box.applyBackgroundStyle()
        markupStyleDidChange()
    }

    @objc func setBgGlass() {
        guard let box = activeBox() else { return }
        box.backgroundStyle = .glass
        markupStyleDidChange()
    }

    @objc func bgOpacityChanged(_ slider: UISlider) {
        guard let box = activeBox() else { return }
        box.fillOpacity = CGFloat(slider.value)
        box.applyBackgroundStyle()
        canvaTextToolbar.refreshFor(box)
    }

    func fontPickerViewControllerDidPickFont(_ viewController: UIFontPickerViewController) {
        guard let desc = viewController.selectedFontDescriptor, let box = activeBox() else {
            viewController.dismiss(animated: true)
            return
        }
        box.elementStyle.fontDescriptor = desc
        viewController.dismiss(animated: true)
        markupStyleDidChange()
        canvaTextToolbar.refreshFor(box)
        reloadPresentedTextGroupSheet()
    }

    func fontPickerViewControllerDidCancel(_ viewController: UIFontPickerViewController) {
        viewController.dismiss(animated: true)
    }

    @objc func toggleBold() {
        activeBox()?.elementStyle.isBold.toggle()
        markupStyleDidChange()
    }

    @objc func toggleItalic() {
        activeBox()?.elementStyle.isItalic.toggle()
        markupStyleDidChange()
    }

    @objc func alignTextLeft() {
        activeBox()?.elementStyle.alignment = .left
        markupStyleDidChange()
    }

    @objc func alignTextCenter() {
        activeBox()?.elementStyle.alignment = .center
        markupStyleDidChange()
    }

    @objc func alignTextRight() {
        activeBox()?.elementStyle.alignment = .right
        markupStyleDidChange()
    }

    @objc func toggleMarkupUnderline() {
        activeBox()?.elementStyle.isUnderline.toggle()
        markupStyleDidChange()
    }

    @objc func toggleMarkupStrikethrough() {
        activeBox()?.elementStyle.isStrikethrough.toggle()
        markupStyleDidChange()
    }

    func colorPickerViewControllerDidFinish(_ viewController: UIColorPickerViewController) {
        applyPickedColor(viewController.selectedColor)
        viewController.dismiss(animated: true)
    }

    func colorPickerViewControllerDidSelectColor(_ viewController: UIColorPickerViewController) {
        applyPickedColor(viewController.selectedColor)
    }

    private func applyPickedColor(_ color: UIColor) {
        guard let box = activeBox() else { return }
        switch colorPickTarget {
        case .text:
            box.elementStyle.textColor = color
            box.elementStyle.usesTextGradient = false
        case .textGradientEnd:
            box.elementStyle.textGradientEndColor = color
            box.elementStyle.usesTextGradient = true
        case .textOutline:
            box.elementStyle.outlineColor = color
            if box.elementStyle.outlineWidth < 0.5 {
                box.elementStyle.outlineWidth = 2
            }
        case .boxPrimary:
            box.fillColor = color
            if box.backgroundStyle == .transparent {
                box.backgroundStyle = .solid
            }
            box.applyBackgroundStyle()
        case .boxSecondary:
            box.fillSecondaryColor = color
            box.backgroundStyle = .gradient
            box.fillOpacity = 1.0
            box.applyBackgroundStyle()
        }
        markupStyleDidChange()
        canvaTextToolbar.refreshFor(box)
        refreshMoreMenu()
        reloadPresentedTextGroupSheet()
    }

    private func reloadPresentedTextGroupSheet() {
        let presented = presentedViewController ?? navigationController?.presentedViewController
        if let nav = presented as? UINavigationController,
           let sheet = nav.topViewController as? MarkupTextGroupSheetController {
            sheet.reloadFromHost()
        } else if let sheet = presented as? MarkupTextGroupSheetController {
            sheet.reloadFromHost()
        }
    }

    // MARK: Lifecycle

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        attachToolPickerIfNeeded()
        interactionMode = .idle
        updateModeButtonChrome()
        syncDrawingToolsVisibility()
        elevateMarkupChrome()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if toolPicker == nil { attachToolPickerIfNeeded() }
        textBoxes.forEach { constrainTextBox($0) }
        let showPencil = interactionMode == .draw && !isTextCustomizePanelVisible && !isEditingText
        bottomDockBottomConstraint?.constant = showPencil ? -pencilToolbarClearance : 0
        elevateMarkupChrome()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        if let picker = toolPicker {
            picker.setVisible(false, forFirstResponder: canvas)
            picker.removeObserver(canvas)
        }
        toolPicker = nil
    }

    private func attachToolPickerIfNeeded() {
        guard toolPicker == nil else { return }
        let picker = PKToolPicker()
        toolPicker = picker
        picker.addObserver(canvas)
    }

    private var hasInk: Bool { !canvas.drawing.strokes.isEmpty }
    private var hasText: Bool { textBoxes.contains(where: \.hasText) }
    private var hasUnsavedWork: Bool { hasInk || hasText }

    @objc private func cancelTapped() {
        guard hasUnsavedWork else {
            coordinator.onDiscard()
            return
        }
        let alert = UIAlertController(
            title: "Discard markup?",
            message: "Your drawing and text will be lost unless you tap Save (checkmark).",
            preferredStyle: .alert
        )
        alert.addAction(UIAlertAction(title: "Keep editing", style: .cancel))
        alert.addAction(UIAlertAction(title: "Discard", style: .destructive) { [weak self] _ in
            self?.coordinator.onDiscard()
        })
        present(alert, animated: true)
    }

    @objc private func flipImageTapped() {
        let wouldClear = hasInk || hasText
        if wouldClear {
            let alert = UIAlertController(
                title: "Flip image?",
                message: "Flipping clears drawing and text so the photo lines up with a fresh canvas.",
                preferredStyle: .alert
            )
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel))
            alert.addAction(UIAlertAction(title: "Flip & clear", style: .destructive) { [weak self] _ in
                self?.performFlipClearingMarkup()
            })
            present(alert, animated: true)
        } else {
            performFlipClearingMarkup()
        }
    }

    private func performFlipClearingMarkup() {
        baseImage = flipImageHorizontally(baseImage)
        imageView.image = baseImage
        canvas.drawing = PKDrawing()
        textBoxes.forEach { $0.removeFromSuperview() }
        textBoxes.removeAll()
        selectedTextBox = nil
    }

    @objc private func saveTapped() {
        view.endEditing(true)
        let targetSize = baseImage.size
        let mergeScale = max(1, baseImage.scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = mergeScale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
        let merged = renderer.image { ctx in
            let gtx = ctx.cgContext
            baseImage.draw(in: CGRect(origin: .zero, size: targetSize))
            let stroke = canvas.drawing.image(from: canvas.bounds, scale: mergeScale)
            let r = aspectFitRect(imageSize: stroke.size, in: CGRect(origin: .zero, size: targetSize))
            stroke.draw(in: r, blendMode: .normal, alpha: 1)

            let fittedInView = aspectFitRect(imageSize: baseImage.size, in: imageView.bounds)
            let sx = targetSize.width / fittedInView.width
            let sy = targetSize.height / fittedInView.height

            for box in textBoxes where box.hasText && box.exportAttributedText.length > 0 {
                let tvFrameInImageView = box.convert(box.bounds, to: imageView)
                let inter = tvFrameInImageView.intersection(fittedInView)
                guard inter.width > 4, inter.height > 4 else { continue }

                let drawRect = CGRect(
                    x: (inter.minX - fittedInView.minX) * sx,
                    y: (inter.minY - fittedInView.minY) * sy,
                    width: inter.width * sx,
                    height: inter.height * sy
                )

                if box.backgroundStyle != .transparent {
                    let padX = (box.contentPadding.left + box.contentPadding.right + box.marginHorizontal * 2) * sx
                    let padY = (box.contentPadding.top + box.contentPadding.bottom) * sy
                    let plateRect = drawRect.insetBy(dx: -(padX * 0.5 + 2 * sx), dy: -(padY * 0.5 + 2 * sy))
                    gtx.saveGState()
                    gtx.setAlpha(box.fillOpacity)
                    switch box.backgroundStyle {
                    case .transparent:
                        break
                    case .solid:
                        gtx.setFillColor(box.fillColor.cgColor)
                        gtx.fill(plateRect)
                    case .gradient:
                        let colors = [box.fillColor.cgColor, box.fillSecondaryColor.cgColor] as CFArray
                        let locs: [CGFloat] = [0, 1]
                        if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: locs) {
                            gtx.drawLinearGradient(grad, start: plateRect.origin, end: CGPoint(x: plateRect.maxX, y: plateRect.maxY), options: [])
                        }
                    case .glass:
                        gtx.setFillColor(UIColor.black.withAlphaComponent(0.35).cgColor)
                        gtx.fill(plateRect)
                    }
                    gtx.restoreGState()
                }

                let scaledAttr = Self.scaledAttributedString(box.exportAttributedText, sx: sx, sy: sy)
                let shadowBlur = max(1.5, (box.baseFontSize * sx) * 0.11)
                gtx.saveGState()
                gtx.setShadow(
                    offset: CGSize(width: 0, height: max(1, (box.baseFontSize * sx) * 0.05)),
                    blur: shadowBlur,
                    color: UIColor.black.withAlphaComponent(0.62).cgColor
                )
                scaledAttr.draw(with: drawRect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                gtx.restoreGState()
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.coordinator.onSave(merged)
        }
    }

    private static func scaledAttributedString(_ source: NSAttributedString, sx: CGFloat, sy: CGFloat) -> NSAttributedString {
        let m = NSMutableAttributedString(attributedString: source)
        let sScale = (sx + sy) / 2
        m.enumerateAttributes(in: NSRange(location: 0, length: m.length)) { attrs, range, _ in
            var next = attrs
            if let f = attrs[.font] as? UIFont {
                let desc = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits) ?? f.fontDescriptor
                next[.font] = UIFont(descriptor: desc, size: f.pointSize * sScale)
            }
            if let ps = attrs[.paragraphStyle] as? NSParagraphStyle, let mutable = ps.mutableCopy() as? NSMutableParagraphStyle {
                mutable.lineSpacing *= sScale
                next[.paragraphStyle] = mutable
            }
            if let stroke = attrs[.strokeWidth] as? NSNumber {
                next[.strokeWidth] = stroke.doubleValue * Double(sScale)
            }
            m.setAttributes(next, range: range)
        }
        return m
    }
}

extension MarkupViewController: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        let point = touch.location(in: overlayHost)
        return !textBoxes.contains { $0.frame.contains(point) }
    }
}

