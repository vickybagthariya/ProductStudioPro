import SwiftUI

// MARK: - Enhance result banner

struct PreviewEnhanceResultBanner: Identifiable, Equatable {
    let id = UUID()
    let title: String
    let details: [String]
}

struct PreviewEnhanceResultOverlay: View {
    let banner: PreviewEnhanceResultBanner
    var onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.28)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)

            VStack(alignment: .leading, spacing: DS.Space.stack) {
                HStack(spacing: 10) {
                    Image(systemName: PSDesignIcons.polish)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(DS.ColorToken.accent)
                        .frame(width: 36, height: 36)
                        .background(DS.ColorToken.accent.opacity(0.14), in: Circle())

                    Text(banner.title)
                        .font(DS.TypeScale.sectionTitle)
                        .foregroundStyle(DS.ColorToken.label)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                            .frame(width: 28, height: 28)
                            .background(DS.ColorToken.backgroundTertiary, in: Circle())
                    }
                    .buttonStyle(.plainPressable)
                    .accessibilityLabel("Dismiss")
                }

                VStack(alignment: .leading, spacing: 6) {
                    ForEach(banner.details, id: \.self) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(DS.ColorToken.accent)
                                .frame(width: 5, height: 5)
                                .padding(.top, 6)
                            Text(line)
                                .font(DS.TypeScale.caption)
                                .foregroundStyle(DS.ColorToken.secondaryLabel)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(DS.Space.cardPadding)
            .frame(maxWidth: 320)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous)
                    .stroke(DS.ColorToken.separator, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.22), radius: 18, y: 8)
            .padding(.horizontal, DS.Space.screenHorizontal)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(banner.title). \(banner.details.joined(separator: " "))")
        }
    }
}

// MARK: - Primary preview editing category

enum PreviewPrimaryTool: String, CaseIterable, Identifiable {
    case edit
    case background
    case aspect
    case markup
    case info

    var id: String { rawValue }

    var title: String {
        switch self {
        case .edit: return "Edit"
        case .background: return "Background"
        case .aspect: return "Aspect"
        case .markup: return "Markup"
        case .info: return "Info"
        }
    }

    var systemImage: String {
        switch self {
        case .edit: return "slider.horizontal.3"
        case .background: return PSDesignIcons.background
        case .aspect: return "rectangle.ratio.3.to.4"
        case .markup: return PSDesignIcons.markup
        case .info: return "info.circle"
        }
    }
}

// MARK: - Photos-style filmstrip & bottom actions

struct PhotosFilmstripView: View {
    let products: [CapturedProduct]
    @Binding var selectedIndex: Int
    let thumbnail: (CapturedProduct) -> UIImage
    var onSelect: ((Int) -> Void)?

    private let thumbSize = CGSize(width: 52, height: 52)

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: DS.Space.stack) {
                    ForEach(Array(products.enumerated()), id: \.element.id) { index, product in
                        Button {
                            onSelect?(index)
                        } label: {
                            filmstripCell(product: product, index: index)
                        }
                        .buttonStyle(FeedbackPressButtonStyle(pressedScale: 0.92))
                        .id(index)
                        .accessibilityLabel("Photo \(index + 1) of \(products.count)")
                        .accessibilityAddTraits(index == selectedIndex ? .isSelected : [])
                    }
                }
                .padding(.horizontal, DS.Space.cardPadding)
                .padding(.vertical, DS.Space.tight)
            }
            .onAppear { scrollToSelected(proxy, animated: false) }
            .onChange(of: selectedIndex) { _, _ in scrollToSelected(proxy, animated: true) }
            .onChange(of: products.count) { _, _ in scrollToSelected(proxy, animated: false) }
        }
        .frame(height: 68)
    }

    private func filmstripCell(product: CapturedProduct, index: Int) -> some View {
        let selected = index == selectedIndex
        return Image(uiImage: thumbnail(product))
            .resizable()
            .scaledToFill()
            .frame(width: thumbSize.width, height: thumbSize.height)
            .clipShape(RoundedRectangle(cornerRadius: DS.Radius.thumbnail, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.thumbnail, style: .continuous)
                    .strokeBorder(
                        selected ? DS.ColorToken.accent : DS.ColorToken.separator.opacity(0.7),
                        lineWidth: selected ? 2.5 : 1
                    )
            )
            .opacity(selected ? 1 : 0.72)
            .scaleEffect(selected ? 1.04 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.82), value: selectedIndex)
    }

    private func scrollToSelected(_ proxy: ScrollViewProxy, animated: Bool) {
        guard selectedIndex >= 0, selectedIndex < products.count else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.22)) {
                proxy.scrollTo(selectedIndex, anchor: .center)
            }
        } else {
            proxy.scrollTo(selectedIndex, anchor: .center)
        }
    }
}

/// Primary editing toolbar: Edit · Background · Aspect · Markup · Info · Delete
struct PhotosLibraryActionBar: View {
    let onEdit: () -> Void
    let onBackground: () -> Void
    let onAspect: () -> Void
    let onMarkup: () -> Void
    let onInfo: () -> Void
    let onDelete: () -> Void
    var selectedTool: PreviewPrimaryTool? = nil
    var deleteEnabled: Bool = true

    var body: some View {
        HStack(spacing: 0) {
            ForEach(PreviewPrimaryTool.allCases) { tool in
                FeedbackDockButton(
                    systemName: tool.systemImage,
                    label: tool.title,
                    isSelected: selectedTool == tool,
                    action: {
                        switch tool {
                        case .edit: onEdit()
                        case .background: onBackground()
                        case .aspect: onAspect()
                        case .markup: onMarkup()
                        case .info: onInfo()
                        }
                    }
                )
            }
            FeedbackDockButton(
                systemName: "trash",
                label: "Delete",
                isEnabled: deleteEnabled,
                isDestructive: true,
                action: onDelete
            )
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, DS.Space.tight)
        .padding(.top, 2)
        .padding(.bottom, DS.Space.tight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Editing tools")
    }
}

// MARK: - Aspect sheet

/// Quick aspect / canvas sizing without marketplace naming.
struct PreviewAspectSheet: View {
    let currentWidth: Int
    let currentHeight: Int
    @Binding var fillRatio: Double
    var effectiveFillRatio: Double?
    var isDraggingFill: Binding<Bool>? = nil
    var onOriginalAspect: () -> Void
    var onSelectPreset: (_ width: Int, _ height: Int) -> Void
    var onCustom: () -> Void
    var onFillEditingChanged: ((Bool) -> Void)? = nil
    var onFillChangedWhileDragging: (() -> Void)? = nil
    var onDismiss: () -> Void

    private let quickRatios: [(id: String, title: String, subtitle: String, width: Int, height: Int)] = [
        ("1-1", "1:1", "Square", 1200, 1200),
        ("4-5", "4:5", "Portrait", 1200, 1500),
        ("3-4", "3:4", "Classic", 1200, 1600),
        ("2-3", "2:3", "Poster", 1200, 1800),
        ("3-2", "3:2", "Photo", 1800, 1200),
        ("16-9", "16:9", "Wide", 1600, 900),
        ("9-16", "9:16", "Tall", 1080, 1920),
    ]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.section) {
                    VStack(alignment: .leading, spacing: DS.Space.tight) {
                        Text("Common ratios")
                            .font(DS.TypeScale.caption.weight(.semibold))
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                            .textCase(.uppercase)

                        LazyVGrid(
                            columns: [GridItem(.adaptive(minimum: 72, maximum: 110), spacing: DS.Space.tight)],
                            spacing: DS.Space.tight
                        ) {
                            ForEach(quickRatios, id: \.id) { ratio in
                                aspectRatioChip(
                                    title: ratio.title,
                                    subtitle: ratio.subtitle,
                                    isSelected: matchesRatio(width: ratio.width, height: ratio.height)
                                ) {
                                    onSelectPreset(ratio.width, ratio.height)
                                }
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: DS.Space.tight) {
                        Text("Custom canvas size")
                            .font(DS.TypeScale.caption.weight(.semibold))
                            .foregroundStyle(DS.ColorToken.secondaryLabel)
                            .textCase(.uppercase)

                        DSDropdownCanvasPresetMenu(
                            currentWidth: currentWidth,
                            currentHeight: currentHeight,
                            includeOriginalAspect: true,
                            onOriginalAspect: onOriginalAspect,
                            onSelect: onSelectPreset,
                            onCustom: onCustom
                        ) {
                            HStack(spacing: 12) {
                                Image(systemName: "rectangle.ratio.3.to.4")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(DS.ColorToken.accent)
                                    .frame(width: 28, height: 28)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Custom Size")
                                        .font(DS.TypeScale.caption.weight(.semibold))
                                        .foregroundStyle(DS.ColorToken.label)
                                    Text("\(currentWidth.formatted()) × \(currentHeight.formatted())")
                                        .font(DS.TypeScale.micro)
                                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                    .fill(DS.ColorToken.backgroundTertiary)
                            )
                        }
                        .accessibilityLabel("Custom canvas size, \(currentWidth) by \(currentHeight)")

                        Text("Exact output dimensions for export framing.")
                            .font(DS.TypeScale.micro)
                            .foregroundStyle(DS.ColorToken.tertiaryLabel)
                    }

                    VStack(alignment: .leading, spacing: DS.Space.tight) {
                        HStack(alignment: .firstTextBaseline) {
                            Text("Object Fill")
                                .font(DS.TypeScale.caption.weight(.semibold))
                                .foregroundStyle(DS.ColorToken.label)
                            Spacer(minLength: 8)
                            Text("\(Int(fillRatio * 100))%")
                                .font(DS.TypeScale.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(DS.ColorToken.secondaryLabel)
                        }

                        Slider(value: $fillRatio, in: 0.70...1.0, step: 0.01) { editing in
                            isDraggingFill?.wrappedValue = editing
                            onFillEditingChanged?(editing)
                        }
                        .tint(DS.ColorToken.accent)
                        .onChange(of: fillRatio) { _, _ in
                            guard isDraggingFill?.wrappedValue == true else { return }
                            onFillChangedWhileDragging?()
                        }
                        .accessibilityLabel("Object fill")
                        .accessibilityValue("\(Int(fillRatio * 100)) percent")

                        if let effectiveFillRatio, abs(effectiveFillRatio - fillRatio) > 0.004 {
                            Text("→ \(Int(effectiveFillRatio * 100))% to avoid cropping")
                                .font(DS.TypeScale.micro.weight(.semibold))
                                .foregroundStyle(DS.ColorToken.accent)
                        }
                    }
                }
                .padding(.horizontal, DS.Space.screenHorizontal)
                .padding(.top, DS.Space.stack)
                .padding(.bottom, DS.Space.section)
            }
            .background(DS.ColorToken.groupedBackground)
            .navigationTitle("Aspect")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDismiss() }
                        .fontWeight(.semibold)
                }
            }
        }
        .presentationDetents([.height(360), .medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackgroundInteraction(.enabled(upThrough: .medium))
    }

    private func matchesRatio(width: Int, height: Int) -> Bool {
        guard currentHeight > 0, height > 0 else { return false }
        let current = Double(currentWidth) / Double(currentHeight)
        let target = Double(width) / Double(height)
        return abs(current - target) < 0.02
    }

    private func aspectRatioChip(
        title: String,
        subtitle: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(isSelected ? DS.ColorToken.accent : DS.ColorToken.label)
                Text(subtitle)
                    .font(DS.TypeScale.micro)
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(minHeight: 44)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    .fill(isSelected ? DS.ColorToken.accent.opacity(0.14) : DS.ColorToken.backgroundTertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    .stroke(isSelected ? DS.ColorToken.accent : Color.clear, lineWidth: 1.5)
            )
        }
        .buttonStyle(FeedbackPressButtonStyle(pressedScale: DS.Motion.pressScaleCompact))
        .accessibilityLabel("\(title) \(subtitle)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
