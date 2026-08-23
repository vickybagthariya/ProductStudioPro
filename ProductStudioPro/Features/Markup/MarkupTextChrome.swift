import UIKit

// MARK: - Shared Markup sheet chrome

/// One sheet grammar for all Markup formatting sub-sheets.
enum MarkupSheetChrome {
    static let horizontalPadding: CGFloat = 20
    static let sectionSpacing: CGFloat = 22
    static let rowHeight: CGFloat = 44
    static let topContentInset: CGFloat = 8
    static let bottomContentInset: CGFloat = 40
    static let sectionLabelFont = UIFont.systemFont(ofSize: 13, weight: .semibold)
    static let titleFont = UIFont.systemFont(ofSize: 17, weight: .semibold)
    static let bodyFont = UIFont.systemFont(ofSize: 15, weight: .regular)
    static let valueFont = UIFont.monospacedDigitSystemFont(ofSize: 15, weight: .semibold)
    static let cornerRadius: CGFloat = 16
    static let swatchSize: CGFloat = 36
    static let swatchSpacing: CGFloat = 12

    static func applySheetPresentation(_ controller: UIViewController, detent: MarkupSheetDetent) {
        guard let sheet = controller.sheetPresentationController else { return }
        sheet.prefersGrabberVisible = true
        sheet.prefersScrollingExpandsWhenScrolledToEdge = false
        sheet.preferredCornerRadius = cornerRadius
        sheet.detents = detent.detents
        sheet.selectedDetentIdentifier = detent.selected
        sheet.largestUndimmedDetentIdentifier = detent.selected
    }

    static func sectionLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text.uppercased()
        label.font = sectionLabelFont
        label.textColor = .secondaryLabel
        label.accessibilityTraits = .header
        return label
    }

    static func divider() -> UIView {
        let view = UIView()
        view.backgroundColor = .separator
        view.translatesAutoresizingMaskIntoConstraints = false
        view.heightAnchor.constraint(equalToConstant: 1.0 / UIScreen.main.scale).isActive = true
        return view
    }
}

enum MarkupSheetDetent {
    /// Style / Layout — fits controls with comfortable bottom padding.
    case compact
    /// Color / Box — room for preset grids without clipping.
    case medium
    case mediumLarge

    var selected: UISheetPresentationController.Detent.Identifier {
        switch self {
        case .compact: return .init("markupCompact")
        case .medium: return .init("markupMedium")
        case .mediumLarge: return .medium
        }
    }

    var detents: [UISheetPresentationController.Detent] {
        let compact = UISheetPresentationController.Detent.custom(identifier: .init("markupCompact")) { context in
            // Tall enough for Style/Layout + nav + home indicator.
            min(420, max(360, context.maximumDetentValue * 0.52))
        }
        let mediumCustom = UISheetPresentationController.Detent.custom(identifier: .init("markupMedium")) { context in
            // Keeps preset grids fully visible; user can still expand.
            min(560, max(480, context.maximumDetentValue * 0.68))
        }
        switch self {
        case .compact:
            return [compact, .medium()]
        case .medium:
            return [mediumCustom, .large()]
        case .mediumLarge:
            return [.medium(), .large()]
        }
    }
}

enum MarkupTextGroup: String {
    case style
    case layout
    case color
    case box

    var title: String {
        switch self {
        case .style: return "Text Style"
        case .layout: return "Text Layout"
        case .color: return "Text Color"
        case .box: return "Text Box"
        }
    }

    var detent: MarkupSheetDetent {
        switch self {
        case .style, .layout: return .compact
        case .color, .box: return .medium
        }
    }
}

// MARK: - Inspector rows

/// Photos-style labeled row: title · summary · chevron.
final class MarkupInspectorGroupRow: UIControl {
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()
    private let chevron = UIImageView()
    private let leadingAccessoryHost = UIStackView()
    private var actionHandler: (() -> Void)?
    private var leadingAccessory: UIView?

    override init(frame: CGRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        isAccessibilityElement = true
        accessibilityTraits = .button

        titleLabel.font = .systemFont(ofSize: 16, weight: .regular)
        titleLabel.setContentHuggingPriority(.required, for: .horizontal)

        detailLabel.font = .systemFont(ofSize: 15, weight: .regular)
        detailLabel.textAlignment = .right
        detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chevron.image = UIImage(
            systemName: "chevron.right",
            withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        )
        chevron.setContentHuggingPriority(.required, for: .horizontal)

        leadingAccessoryHost.axis = .horizontal
        leadingAccessoryHost.spacing = 8
        leadingAccessoryHost.alignment = .center

        let trailing = UIStackView(arrangedSubviews: [leadingAccessoryHost, detailLabel, chevron])
        trailing.axis = .horizontal
        trailing.alignment = .center
        trailing.spacing = 8

        let stack = UIStackView(arrangedSubviews: [titleLabel, trailing])
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = 12
        stack.isUserInteractionEnabled = false
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)

        NSLayoutConstraint.activate([
            heightAnchor.constraint(greaterThanOrEqualToConstant: MarkupSheetChrome.rowHeight),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])

        addAction(UIAction { [weak self] _ in self?.actionHandler?() }, for: .touchUpInside)
        DSUIKit.installPressFeedback(on: self, scale: DS.Motion.pressScaleCompact)
        applyTraits(traitCollection)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(title: String, accessibility: String, leadingAccessory: UIView? = nil, action: @escaping () -> Void) {
        titleLabel.text = title
        accessibilityLabel = accessibility
        actionHandler = action
        self.leadingAccessory?.removeFromSuperview()
        self.leadingAccessory = leadingAccessory
        if let leadingAccessory {
            leadingAccessoryHost.addArrangedSubview(leadingAccessory)
        }
    }

    func setDetail(_ text: String) {
        detailLabel.text = text
        accessibilityValue = text
    }

    func applyTraits(_ traits: UITraitCollection) {
        titleLabel.textColor = MarkupEditorChromeUIKit.primaryText(traits)
        detailLabel.textColor = MarkupEditorChromeUIKit.captionLabel(traits)
        chevron.tintColor = MarkupEditorChromeUIKit.captionLabel(traits)
    }
}

// MARK: - Main Text inspector

/// Compact main Text inspector — groups open focused sheets; actions stay compact.
final class MarkupCanvaTextToolbar: UIView {
    weak var host: MarkupViewController?

    private var isBuilt = false
    private let root = UIStackView()
    private let emptyHint = UILabel()
    private let groupsStack = UIStackView()
    private let styleRow = MarkupInspectorGroupRow()
    private let layoutRow = MarkupInspectorGroupRow()
    private let colorRow = MarkupInspectorGroupRow()
    private let boxRow = MarkupInspectorGroupRow()
    private let colorPreview = UIView()
    private let boxPreview = UIView()
    private let addButton = UIButton(type: .system)
    private let duplicateButton = UIButton(type: .system)
    private let deleteButton = UIButton(type: .system)
    private let actionsRow = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        accessibilityLabel = "Text formatting"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    func configure(host: MarkupViewController) {
        self.host = host
        guard !isBuilt else { return }
        isBuilt = true
        buildUI()
    }

    func updateAppearance(for traits: UITraitCollection) {
        [styleRow, layoutRow, colorRow, boxRow].forEach { $0.applyTraits(traits) }
        emptyHint.textColor = MarkupEditorChromeUIKit.captionLabel(traits)
        let ink = MarkupEditorChromeUIKit.primaryText(traits)
        [addButton, duplicateButton].forEach {
            $0.tintColor = ink
            $0.setTitleColor(ink, for: .normal)
        }
        deleteButton.tintColor = .systemRed
        deleteButton.setTitleColor(.systemRed, for: .normal)
        colorPreview.layer.borderColor = UIColor.separator.cgColor
        boxPreview.layer.borderColor = UIColor.separator.cgColor
    }

    func refreshFor(_ box: MarkupTextBoxView?) {
        let hasSelection = box != nil
        groupsStack.isHidden = !hasSelection
        emptyHint.isHidden = hasSelection
        duplicateButton.isEnabled = hasSelection
        deleteButton.isEnabled = hasSelection
        duplicateButton.alpha = hasSelection ? 1 : 0.35
        deleteButton.alpha = hasSelection ? 1 : 0.35

        guard let box else {
            styleRow.setDetail("—")
            layoutRow.setDetail("—")
            colorRow.setDetail("—")
            boxRow.setDetail("—")
            colorPreview.backgroundColor = .clear
            boxPreview.backgroundColor = .clear
            return
        }

        let fontName = MarkupFontPreset.displayName(for: box.elementStyle.fontDescriptor)
        let size = Int(box.elementStyle.fontSize.rounded())
        var emphasis: [String] = []
        if box.elementStyle.isBold { emphasis.append("Bold") }
        if box.elementStyle.isItalic { emphasis.append("Italic") }
        if box.elementStyle.isUnderline { emphasis.append("Underline") }
        let emphasisSuffix = emphasis.isEmpty ? "" : " · " + emphasis.joined(separator: " · ")
        styleRow.setDetail("\(fontName) · \(size) pt\(emphasisSuffix)")

        switch box.elementStyle.alignment {
        case .left: layoutRow.setDetail("Left")
        case .right: layoutRow.setDetail("Right")
        default: layoutRow.setDetail("Centered")
        }

        colorRow.setDetail(box.elementStyle.usesTextGradient ? "Gradient" : "Solid")
        colorPreview.backgroundColor = box.elementStyle.textColor

        switch box.backgroundStyle {
        case .transparent:
            boxRow.setDetail("Clear")
            boxPreview.backgroundColor = .clear
        case .solid:
            boxRow.setDetail("Solid · \(Int(box.fillOpacity * 100))%")
            boxPreview.backgroundColor = box.fillColor.withAlphaComponent(box.fillOpacity)
        case .glass:
            boxRow.setDetail("Glass · \(Int(box.fillOpacity * 100))%")
            boxPreview.backgroundColor = UIColor.white.withAlphaComponent(0.25)
        case .gradient:
            boxRow.setDetail("Gradient · \(Int(box.fillOpacity * 100))%")
            boxPreview.backgroundColor = box.fillColor.withAlphaComponent(box.fillOpacity)
        }
    }

    private func buildUI() {
        root.axis = .vertical
        root.spacing = 14
        root.translatesAutoresizingMaskIntoConstraints = false

        emptyHint.text = "Tap Add Text to place a caption on the photo."
        emptyHint.font = .systemFont(ofSize: 15, weight: .regular)
        emptyHint.numberOfLines = 0
        emptyHint.textAlignment = .center

        groupsStack.axis = .vertical
        groupsStack.spacing = 0

        colorPreview.translatesAutoresizingMaskIntoConstraints = false
        colorPreview.layer.cornerRadius = 8
        colorPreview.layer.borderWidth = 1
        colorPreview.clipsToBounds = true
        NSLayoutConstraint.activate([
            colorPreview.widthAnchor.constraint(equalToConstant: 18),
            colorPreview.heightAnchor.constraint(equalToConstant: 18),
        ])

        boxPreview.translatesAutoresizingMaskIntoConstraints = false
        boxPreview.layer.cornerRadius = 8
        boxPreview.layer.borderWidth = 1
        boxPreview.clipsToBounds = true
        NSLayoutConstraint.activate([
            boxPreview.widthAnchor.constraint(equalToConstant: 18),
            boxPreview.heightAnchor.constraint(equalToConstant: 18),
        ])

        styleRow.configure(title: "Style", accessibility: "Text style") { [weak self] in
            self?.host?.presentTextGroupSheet(.style)
        }
        layoutRow.configure(title: "Layout", accessibility: "Text layout") { [weak self] in
            self?.host?.presentTextGroupSheet(.layout)
        }
        colorRow.configure(title: "Text Color", accessibility: "Text color", leadingAccessory: colorPreview) { [weak self] in
            self?.host?.presentTextGroupSheet(.color)
        }
        boxRow.configure(title: "Text Box", accessibility: "Text box", leadingAccessory: boxPreview) { [weak self] in
            self?.host?.presentTextGroupSheet(.box)
        }

        for (index, row) in [styleRow, layoutRow, colorRow, boxRow].enumerated() {
            groupsStack.addArrangedSubview(row)
            if index < 3 {
                groupsStack.addArrangedSubview(MarkupSheetChrome.divider())
            }
        }

        configureAction(addButton, title: "Add Text", symbol: "plus") { [weak self] in
            self?.host?.addTextBoxTapped()
        }
        configureAction(duplicateButton, title: "Duplicate", symbol: "plus.square.on.square") { [weak self] in
            self?.host?.duplicateSelectedTextBox()
        }
        configureAction(deleteButton, title: "Delete", symbol: "trash") { [weak self] in
            self?.host?.deleteSelectedTextBox()
        }
        deleteButton.tintColor = .systemRed
        deleteButton.setTitleColor(.systemRed, for: .normal)

        actionsRow.axis = .horizontal
        actionsRow.distribution = .fillEqually
        actionsRow.spacing = 4
        actionsRow.addArrangedSubview(addButton)
        actionsRow.addArrangedSubview(duplicateButton)
        actionsRow.addArrangedSubview(deleteButton)

        root.addArrangedSubview(emptyHint)
        root.addArrangedSubview(groupsStack)
        root.addArrangedSubview(actionsRow)
        addSubview(root)

        NSLayoutConstraint.activate([
            root.topAnchor.constraint(equalTo: topAnchor),
            root.leadingAnchor.constraint(equalTo: leadingAnchor),
            root.trailingAnchor.constraint(equalTo: trailingAnchor),
            root.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        updateAppearance(for: traitCollection)
        refreshFor(nil)
    }

    private func configureAction(_ button: UIButton, title: String, symbol: String, action: @escaping () -> Void) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        config.imagePadding = 5
        config.imagePlacement = .top
        config.baseForegroundColor = MarkupEditorChromeUIKit.primaryText(traitCollection)
        config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 2, bottom: 4, trailing: 2)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 11, weight: .medium)
            return out
        }
        button.configuration = config
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.heightAnchor.constraint(equalToConstant: 52).isActive = true
        button.accessibilityLabel = title
        DSUIKit.installPressFeedback(on: button, scale: DS.Motion.pressScaleCompact)
    }
}

// MARK: - Focused formatting sheets

final class MarkupTextGroupSheetController: UIViewController {
    weak var host: MarkupViewController?
    private let group: MarkupTextGroup
    private let scroll = UIScrollView()
    private let content = UIStackView()

    // Style
    private let fontButton = UIButton(type: .system)
    private let sizeMinus = CanvaToolbarButton(symbol: "minus", accessibility: "Decrease size")
    private let sizePlus = CanvaToolbarButton(symbol: "plus", accessibility: "Increase size")
    private let sizeLabel = UILabel()
    private let boldBtn = CanvaToolbarButton(symbol: "bold", accessibility: "Bold")
    private let italicBtn = CanvaToolbarButton(symbol: "italic", accessibility: "Italic")
    private let underlineBtn = CanvaToolbarButton(symbol: "underline", accessibility: "Underline")

    // Layout
    private let alignLeft = CanvaToolbarButton(symbol: "text.alignleft", accessibility: "Align left")
    private let alignCenter = CanvaToolbarButton(symbol: "text.aligncenter", accessibility: "Align center")
    private let alignRight = CanvaToolbarButton(symbol: "text.alignright", accessibility: "Align right")
    private let paddingSlider = UISlider()
    private let paddingValue = UILabel()
    private let marginSlider = UISlider()
    private let marginValue = UILabel()

    // Color
    private let colorMode = UISegmentedControl(items: ["Solid", "Gradient"])
    private let currentColorSwatch = UIView()
    private let pickColorButton = UIButton(type: .system)
    private let pickEndButton = UIButton(type: .system)
    private let colorPresetGrid = UIStackView()

    // Box
    private let boxStyle = UISegmentedControl(items: ["Clear", "Solid", "Glass", "Gradient"])
    private let boxPickButton = UIButton(type: .system)
    private let opacitySlider = UISlider()
    private let opacityValue = UILabel()
    private let boxExtras = UIStackView()
    private let boxPresetGrid = UIStackView()

    init(group: MarkupTextGroup) {
        self.group = group
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        title = group.title

        let done = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in
            self?.doneTapped()
        })
        done.accessibilityLabel = "Done"
        navigationItem.rightBarButtonItem = done
        navigationItem.largeTitleDisplayMode = .never

        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.alwaysBounceVertical = true
        scroll.keyboardDismissMode = .onDrag
        scroll.showsVerticalScrollIndicator = true
        scroll.contentInsetAdjustmentBehavior = .automatic
        scroll.contentInset = UIEdgeInsets(
            top: MarkupSheetChrome.topContentInset,
            left: 0,
            bottom: MarkupSheetChrome.bottomContentInset,
            right: 0
        )
        scroll.scrollIndicatorInsets = scroll.contentInset

        content.axis = .vertical
        content.spacing = MarkupSheetChrome.sectionSpacing
        content.translatesAutoresizingMaskIntoConstraints = false
        content.isLayoutMarginsRelativeArrangement = true
        content.layoutMargins = UIEdgeInsets(
            top: 4,
            left: MarkupSheetChrome.horizontalPadding,
            bottom: 16,
            right: MarkupSheetChrome.horizontalPadding
        )

        view.addSubview(scroll)
        scroll.addSubview(content)
        NSLayoutConstraint.activate([
            scroll.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            content.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor),
        ])

        switch group {
        case .style: buildStyle()
        case .layout: buildLayout()
        case .color: buildColor()
        case .box: buildBox()
        }
        refresh()
    }

    func reloadFromHost() { refresh() }

    @objc private func doneTapped() {
        // Finish any keyboard editing inside the sheet, keep live canvas edits, return to inspector.
        view.endEditing(true)
        let hostRef = host
        dismiss(animated: true) {
            hostRef?.textGroupSheetDidDismiss()
        }
    }

    // MARK: Builders

    private func buildStyle() {
        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Font"))
        styleRowButton(fontButton, title: "System")
        rebuildFontMenu()
        content.addArrangedSubview(fontButton)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Size"))
        sizeLabel.font = MarkupSheetChrome.valueFont
        sizeLabel.textAlignment = .center
        sizeLabel.setContentHuggingPriority(.required, for: .horizontal)
        sizeMinus.addAction(UIAction { [weak self] _ in
            self?.host?.shrinkCaptionFont()
            self?.refresh()
        }, for: .touchUpInside)
        sizePlus.addAction(UIAction { [weak self] _ in
            self?.host?.growCaptionFont()
            self?.refresh()
        }, for: .touchUpInside)
        let sizeRow = UIStackView(arrangedSubviews: [sizeMinus, sizeLabel, sizePlus])
        sizeRow.axis = .horizontal
        sizeRow.alignment = .center
        sizeRow.spacing = 12
        sizeRow.distribution = .equalCentering
        content.addArrangedSubview(sizeRow)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Emphasis"))
        boldBtn.addAction(UIAction { [weak self] _ in self?.host?.toggleBold(); self?.refresh() }, for: .touchUpInside)
        italicBtn.addAction(UIAction { [weak self] _ in self?.host?.toggleItalic(); self?.refresh() }, for: .touchUpInside)
        underlineBtn.addAction(UIAction { [weak self] _ in self?.host?.toggleMarkupUnderline(); self?.refresh() }, for: .touchUpInside)
        let emphasis = UIStackView(arrangedSubviews: [boldBtn, italicBtn, underlineBtn, UIView()])
        emphasis.axis = .horizontal
        emphasis.spacing = 8
        content.addArrangedSubview(emphasis)
        content.addArrangedSubview(sheetFooterSpacer())
    }

    private func buildLayout() {
        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Alignment"))
        alignLeft.addAction(UIAction { [weak self] _ in self?.host?.alignTextLeft(); self?.refresh() }, for: .touchUpInside)
        alignCenter.addAction(UIAction { [weak self] _ in self?.host?.alignTextCenter(); self?.refresh() }, for: .touchUpInside)
        alignRight.addAction(UIAction { [weak self] _ in self?.host?.alignTextRight(); self?.refresh() }, for: .touchUpInside)
        let align = UIStackView(arrangedSubviews: [alignLeft, alignCenter, alignRight, UIView()])
        align.axis = .horizontal
        align.spacing = 8
        content.addArrangedSubview(align)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Padding"))
        configureValueLabel(paddingValue)
        paddingSlider.minimumValue = 0
        paddingSlider.maximumValue = 48
        paddingSlider.addAction(UIAction { [weak self] _ in self?.applyPaddingFromSlider() }, for: .valueChanged)
        content.addArrangedSubview(labeledSliderHeader(title: "Inset", valueLabel: paddingValue))
        content.addArrangedSubview(paddingSlider)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Spacing"))
        configureValueLabel(marginValue)
        marginSlider.minimumValue = 0
        marginSlider.maximumValue = 32
        marginSlider.addAction(UIAction { [weak self] _ in self?.applyMarginFromSlider() }, for: .valueChanged)
        content.addArrangedSubview(labeledSliderHeader(title: "Side margin", valueLabel: marginValue))
        content.addArrangedSubview(marginSlider)

        content.addArrangedSubview(sheetFooterSpacer())
    }

    private func buildColor() {
        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Type"))
        colorMode.addTarget(self, action: #selector(colorModeChanged), for: .valueChanged)
        content.addArrangedSubview(colorMode)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Current Color"))
        currentColorSwatch.translatesAutoresizingMaskIntoConstraints = false
        currentColorSwatch.layer.cornerRadius = 12
        currentColorSwatch.layer.cornerCurve = .continuous
        currentColorSwatch.layer.borderWidth = 1
        currentColorSwatch.layer.borderColor = UIColor.separator.cgColor
        currentColorSwatch.heightAnchor.constraint(equalToConstant: 44).isActive = true

        styleRowButton(pickColorButton, title: "Choose Color")
        pickColorButton.addAction(UIAction { [weak self] _ in self?.host?.pickCaptionColor() }, for: .touchUpInside)
        styleRowButton(pickEndButton, title: "End Color")
        pickEndButton.addAction(UIAction { [weak self] _ in self?.host?.pickTextGradientEndColor() }, for: .touchUpInside)

        let currentRow = UIStackView(arrangedSubviews: [currentColorSwatch])
        currentRow.axis = .vertical
        content.addArrangedSubview(currentRow)
        content.addArrangedSubview(pickColorButton)
        content.addArrangedSubview(pickEndButton)

        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Presets"))
        colorPresetGrid.axis = .vertical
        colorPresetGrid.spacing = MarkupSheetChrome.swatchSpacing
        content.addArrangedSubview(colorPresetGrid)
        content.addArrangedSubview(sheetFooterSpacer())
    }

    private func buildBox() {
        content.addArrangedSubview(MarkupSheetChrome.sectionLabel("Style"))
        boxStyle.addTarget(self, action: #selector(boxStyleChanged), for: .valueChanged)
        content.addArrangedSubview(boxStyle)

        boxExtras.axis = .vertical
        boxExtras.spacing = 12
        styleRowButton(boxPickButton, title: "Choose Color")
        boxPickButton.addAction(UIAction { [weak self] _ in self?.host?.pickBoxBackgroundColor() }, for: .touchUpInside)

        configureValueLabel(opacityValue)
        opacitySlider.minimumValue = 0
        opacitySlider.maximumValue = 1
        opacitySlider.addAction(UIAction { [weak self] _ in
            guard let self, let box = self.host?.activeBoxForInspector() else { return }
            box.fillOpacity = CGFloat(self.opacitySlider.value)
            box.applyBackgroundStyle()
            self.opacityValue.text = "\(Int(box.fillOpacity * 100))%"
            self.host?.markupStyleDidChangeFromInspector()
        }, for: .valueChanged)

        boxPresetGrid.axis = .vertical
        boxPresetGrid.spacing = MarkupSheetChrome.swatchSpacing
        content.addArrangedSubview(boxExtras)
        content.addArrangedSubview(sheetFooterSpacer())
    }

    private func sheetFooterSpacer() -> UIView {
        let footer = UIView()
        footer.translatesAutoresizingMaskIntoConstraints = false
        footer.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return footer
    }

    private func labeledSliderHeader(title: String, valueLabel: UILabel) -> UIStackView {
        let titleLabel = UILabel()
        titleLabel.text = title
        titleLabel.font = MarkupSheetChrome.bodyFont
        titleLabel.textColor = .label
        let row = UIStackView(arrangedSubviews: [titleLabel, UIView(), valueLabel])
        row.axis = .horizontal
        row.alignment = .center
        return row
    }

    private func configureValueLabel(_ label: UILabel) {
        label.font = MarkupSheetChrome.valueFont
        label.textColor = .secondaryLabel
        label.setContentHuggingPriority(.required, for: .horizontal)
    }

    private func styleRowButton(_ button: UIButton, title: String) {
        var config = UIButton.Configuration.plain()
        config.title = title
        config.baseForegroundColor = .label
        config.background.backgroundColor = .tertiarySystemBackground
        config.background.cornerRadius = DS.Radius.chip
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var out = incoming
            out.font = .systemFont(ofSize: 15, weight: .semibold)
            return out
        }
        button.configuration = config
        button.contentHorizontalAlignment = .leading
        button.accessibilityLabel = title
        DSUIKit.installPressFeedback(on: button, scale: DS.Motion.pressScaleCompact)
    }

    private func rebuildFontMenu() {
        let actions = MarkupFontPreset.allCases.map { preset in
            UIAction(title: preset.rawValue) { [weak self] _ in
                self?.host?.applyFontPreset(preset)
                self?.refresh()
            }
        }
        let browse = UIAction(title: "Browse Fonts…") { [weak self] _ in
            self?.host?.pickCaptionFontFace()
        }
        fontButton.menu = UIMenu(children: actions + [browse])
        fontButton.showsMenuAsPrimaryAction = true
    }

    // MARK: Refresh / apply

    private func refresh() {
        guard let box = host?.activeBoxForInspector() else { return }
        let traits = traitCollection
        [boldBtn, italicBtn, underlineBtn, alignLeft, alignCenter, alignRight, sizeMinus, sizePlus]
            .forEach { $0.applyTraits(traits) }

        switch group {
        case .style:
            var cfg = fontButton.configuration ?? .plain()
            cfg.title = MarkupFontPreset.displayName(for: box.elementStyle.fontDescriptor)
            fontButton.configuration = cfg
            sizeLabel.text = "\(Int(box.elementStyle.fontSize.rounded())) pt"
            boldBtn.isCanvaSelected = box.elementStyle.isBold
            italicBtn.isCanvaSelected = box.elementStyle.isItalic
            underlineBtn.isCanvaSelected = box.elementStyle.isUnderline
        case .layout:
            alignLeft.isCanvaSelected = box.elementStyle.alignment == .left
            alignCenter.isCanvaSelected = box.elementStyle.alignment == .center
            alignRight.isCanvaSelected = box.elementStyle.alignment == .right
            let avg = (box.contentPadding.top + box.contentPadding.bottom + box.contentPadding.left + box.contentPadding.right) / 4
            paddingSlider.value = Float(avg)
            paddingValue.text = "\(Int(avg.rounded())) pt"
            marginSlider.value = Float(box.marginHorizontal)
            marginValue.text = "\(Int(box.marginHorizontal.rounded())) pt"
        case .color:
            colorMode.selectedSegmentIndex = box.elementStyle.usesTextGradient ? 1 : 0
            pickEndButton.isHidden = !box.elementStyle.usesTextGradient
            currentColorSwatch.backgroundColor = box.elementStyle.usesTextGradient
                ? box.elementStyle.textColor
                : box.elementStyle.textColor
            rebuildColorPresets(box)
        case .box:
            switch box.backgroundStyle {
            case .transparent: boxStyle.selectedSegmentIndex = 0
            case .solid: boxStyle.selectedSegmentIndex = 1
            case .glass: boxStyle.selectedSegmentIndex = 2
            case .gradient: boxStyle.selectedSegmentIndex = 3
            }
            opacitySlider.value = Float(box.fillOpacity)
            opacityValue.text = "\(Int(box.fillOpacity * 100))%"
            rebuildBoxExtras(box)
        }
        host?.canvaTextToolbar.refreshFor(box)
    }

    private func applyPaddingFromSlider() {
        guard let box = host?.activeBoxForInspector() else { return }
        let value = CGFloat(paddingSlider.value)
        box.contentPadding = UIEdgeInsets(top: value, left: value, bottom: value, right: value)
        box.applyContentInsetsToViews()
        paddingValue.text = "\(Int(value.rounded())) pt"
        host?.markupStyleDidChangeFromInspector()
    }

    private func applyMarginFromSlider() {
        guard let box = host?.activeBoxForInspector() else { return }
        box.marginHorizontal = CGFloat(marginSlider.value)
        box.applyContentInsetsToViews()
        marginValue.text = "\(Int(box.marginHorizontal.rounded())) pt"
        host?.markupStyleDidChangeFromInspector()
    }

    @objc private func colorModeChanged() {
        guard let box = host?.activeBoxForInspector() else { return }
        box.elementStyle.usesTextGradient = colorMode.selectedSegmentIndex == 1
        host?.markupStyleDidChangeFromInspector()
        refresh()
    }

    @objc private func boxStyleChanged() {
        switch boxStyle.selectedSegmentIndex {
        case 0: host?.setBgTransparent()
        case 1: host?.setBgSolid()
        case 2: host?.setBgGlass()
        case 3: host?.setBgGradient()
        default: break
        }
        refresh()
    }

    private func rebuildColorPresets(_ box: MarkupTextBoxView) {
        colorPresetGrid.arrangedSubviews.forEach {
            colorPresetGrid.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        if box.elementStyle.usesTextGradient {
            colorPresetGrid.addArrangedSubview(makeSwatchRows(
                items: MarkupTextColorPresets.textGradients.map { ($0.0, $0.1, $0.2) },
                columns: 4
            ) { [weak self] index in
                self?.host?.applyTextGradientPresetIndex(index)
                self?.refresh()
            })
        } else {
            let solids: [(String, UIColor)] = [
                ("White", .white),
                ("Black", .black),
                ("Mint", UIColor(hexString: "#99DDC8") ?? .systemTeal),
                ("Coral", UIColor(hexString: "#FF6B6B") ?? .systemRed),
                ("Gold", UIColor(hexString: "#C9A227") ?? .systemYellow),
                ("Sky", UIColor(hexString: "#6DD5ED") ?? .systemCyan),
                ("Violet", UIColor(hexString: "#8E2DE2") ?? .systemPurple),
                ("Ink", UIColor(hexString: "#1A1A1E") ?? .darkGray),
            ]
            colorPresetGrid.addArrangedSubview(makeSolidSwatchRows(solids) { [weak self] color in
                guard let box = self?.host?.activeBoxForInspector() else { return }
                box.elementStyle.textColor = color
                box.elementStyle.usesTextGradient = false
                self?.host?.markupStyleDidChangeFromInspector()
                self?.refresh()
            })
        }
    }

    private func rebuildBoxExtras(_ box: MarkupTextBoxView) {
        boxExtras.arrangedSubviews.forEach {
            boxExtras.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }
        boxPresetGrid.arrangedSubviews.forEach {
            boxPresetGrid.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        switch box.backgroundStyle {
        case .transparent:
            let hint = UILabel()
            hint.text = "No fill behind the text."
            hint.font = MarkupSheetChrome.bodyFont
            hint.textColor = .secondaryLabel
            boxExtras.addArrangedSubview(hint)
        case .solid, .glass:
            boxExtras.addArrangedSubview(boxPickButton)
            boxExtras.addArrangedSubview(labeledSliderHeader(title: "Opacity", valueLabel: opacityValue))
            boxExtras.addArrangedSubview(opacitySlider)
            boxExtras.addArrangedSubview(MarkupSheetChrome.sectionLabel("Presets"))
            let solids: [(String, UIColor)] = [
                ("Dark 50%", UIColor(white: 0, alpha: 0.5)),
                ("Dark 85%", UIColor(white: 0.08, alpha: 0.85)),
                ("Light 85%", UIColor(white: 1, alpha: 0.85)),
                ("Mint", UIColor(hexString: "#283F3B") ?? .darkGray),
                ("Blue", UIColor(hexString: "#0D47A1") ?? .systemBlue),
                ("Warm", UIColor(hexString: "#BF360C") ?? .systemOrange),
                ("Wine", UIColor(hexString: "#880E4F") ?? .systemPink),
                ("Slate", UIColor(hexString: "#37474F") ?? .gray),
            ]
            boxPresetGrid.addArrangedSubview(makeSolidSwatchRows(solids) { [weak self] color in
                guard let box = self?.host?.activeBoxForInspector() else { return }
                box.fillColor = color
                if box.backgroundStyle == .transparent { box.backgroundStyle = .solid }
                // Preserve intentional opacity from preset alpha when present.
                if color.cgColor.alpha < 0.99 {
                    box.fillOpacity = color.cgColor.alpha
                }
                box.applyBackgroundStyle()
                self?.host?.markupStyleDidChangeFromInspector()
                self?.refresh()
            })
            boxExtras.addArrangedSubview(boxPresetGrid)
        case .gradient:
            boxExtras.addArrangedSubview(boxPickButton)
            boxExtras.addArrangedSubview(labeledSliderHeader(title: "Opacity", valueLabel: opacityValue))
            boxExtras.addArrangedSubview(opacitySlider)
            boxExtras.addArrangedSubview(MarkupSheetChrome.sectionLabel("Gradient Presets"))
            boxPresetGrid.addArrangedSubview(makeSwatchRows(
                items: MarkupTextColorPresets.boxGradients.map { ($0.0, $0.1, $0.2) },
                columns: 4
            ) { [weak self] index in
                self?.host?.applyBoxGradientPresetIndex(index)
                self?.refresh()
            })
            boxExtras.addArrangedSubview(boxPresetGrid)
        }
    }

    private func makeSolidSwatchRows(_ items: [(String, UIColor)], action: @escaping (UIColor) -> Void) -> UIStackView {
        let columnCount = 4
        let outer = UIStackView()
        outer.axis = .vertical
        outer.spacing = MarkupSheetChrome.swatchSpacing
        var row = UIStackView()
        row.axis = .horizontal
        row.spacing = MarkupSheetChrome.swatchSpacing
        row.distribution = .fillEqually
        for (index, item) in items.enumerated() {
            if index > 0, index % columnCount == 0 {
                outer.addArrangedSubview(row)
                row = UIStackView()
                row.axis = .horizontal
                row.spacing = MarkupSheetChrome.swatchSpacing
                row.distribution = .fillEqually
            }
            row.addArrangedSubview(solidSwatch(item.1, title: item.0) { action(item.1) })
        }
        while row.arrangedSubviews.count < columnCount {
            row.addArrangedSubview(UIView())
        }
        outer.addArrangedSubview(row)
        return outer
    }

    private func makeSwatchRows(
        items: [(String, UIColor, UIColor)],
        columns: Int,
        action: @escaping (Int) -> Void
    ) -> UIStackView {
        let outer = UIStackView()
        outer.axis = .vertical
        outer.spacing = MarkupSheetChrome.swatchSpacing
        var row = UIStackView()
        row.axis = .horizontal
        row.spacing = MarkupSheetChrome.swatchSpacing
        row.distribution = .fillEqually
        for (index, item) in items.enumerated() {
            if index > 0, index % columns == 0 {
                outer.addArrangedSubview(row)
                row = UIStackView()
                row.axis = .horizontal
                row.spacing = MarkupSheetChrome.swatchSpacing
                row.distribution = .fillEqually
            }
            row.addArrangedSubview(gradientSwatch(start: item.1, end: item.2, title: item.0) {
                action(index)
            })
        }
        while row.arrangedSubviews.count < columns {
            row.addArrangedSubview(UIView())
        }
        outer.addArrangedSubview(row)
        return outer
    }

    private func solidSwatch(_ color: UIColor, title: String, action: @escaping () -> Void) -> UIControl {
        let control = UIControl()
        control.backgroundColor = color
        control.layer.cornerRadius = MarkupSheetChrome.swatchSize / 2
        control.layer.borderWidth = 1
        control.layer.borderColor = UIColor.separator.cgColor
        control.heightAnchor.constraint(equalToConstant: MarkupSheetChrome.swatchSize).isActive = true
        control.accessibilityLabel = title
        control.accessibilityTraits = .button
        control.addAction(UIAction { _ in action() }, for: .touchUpInside)
        DSUIKit.installPressFeedback(on: control, scale: DS.Motion.pressScaleIcon)
        return control
    }

    private func gradientSwatch(start: UIColor, end: UIColor, title: String, action: @escaping () -> Void) -> UIControl {
        let control = UIControl()
        control.layer.cornerRadius = 10
        control.clipsToBounds = true
        control.accessibilityLabel = title
        control.accessibilityTraits = .button
        control.heightAnchor.constraint(equalToConstant: MarkupSheetChrome.swatchSize).isActive = true
        let gradient = CAGradientLayer()
        gradient.colors = [start.cgColor, end.cgColor]
        gradient.startPoint = CGPoint(x: 0, y: 0.5)
        gradient.endPoint = CGPoint(x: 1, y: 0.5)
        control.layer.insertSublayer(gradient, at: 0)
        control.addAction(UIAction { _ in action() }, for: .touchUpInside)
        DispatchQueue.main.async { gradient.frame = control.bounds }
        DSUIKit.installPressFeedback(on: control, scale: DS.Motion.pressScaleIcon)
        return control
    }
}
