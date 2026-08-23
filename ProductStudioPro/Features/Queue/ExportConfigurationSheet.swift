import SwiftUI

/// Shared export configuration + format picker shown before production export/share.
struct ExportConfigurationSheet: View {
    let title: String
    let products: [CapturedProduct]
    let isSingleImage: Bool
    @Binding var configuration: ExportConfiguration
    let onZip: () -> Void
    let onJPG: () -> Void
    let onPNG: () -> Void
    let onCSV: () -> Void
    var onCancel: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var showCustomSizeSheet = false

    private var sampleProduct: CapturedProduct? { products.first }

    private var effectiveMeta: ExportEffectiveMetadata? {
        sampleProduct.map { configuration.effectiveMetadata(for: $0) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.section) {
                    resolutionSection
                    qualitySection
                    estimateSection
                    formatSection
                }
                .padding(.horizontal, DS.Space.screenHorizontal)
                .padding(.top, DS.Space.stack)
                .padding(.bottom, DS.Space.section)
            }
            .background(DS.ColorToken.groupedBackground)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        onCancel?()
                        dismiss()
                    }
                }
            }
            .sheet(isPresented: $showCustomSizeSheet) {
                ExportCustomSizeSheet(configuration: $configuration)
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }

    private var resolutionSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.tight) {
            Text("Resolution")
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .textCase(.uppercase)

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                ForEach(ExportResolutionPreset.allCases.filter { $0 != .custom }) { preset in
                    DSSegmentedChip(
                        title: preset.displayName,
                        isSelected: configuration.resolutionPreset == preset
                    ) {
                        configuration.resolutionPreset = preset
                    }
                }
            }

            if let meta = effectiveMeta {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(meta.resolutionPreset.displayName)")
                        .font(DS.TypeScale.body.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.label)
                    Text(meta.dimensionLabel)
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                    if !meta.usesHighResSource, products.count == 1 {
                        Text("This item will export at preview resolution because high-resolution source rendering is unavailable.")
                            .font(DS.TypeScale.micro)
                            .foregroundStyle(DS.ColorToken.tertiaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if products.count > 1,
                              products.contains(where: { !HighResExportEligibility.canUseHighResolutionSourceRender(for: $0) }) {
                        Text("Some images will export at their highest available resolution.")
                            .font(DS.TypeScale.micro)
                            .foregroundStyle(DS.ColorToken.tertiaryLabel)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.top, 4)
            }

            Button {
                showCustomSizeSheet = true
            } label: {
                Label("More Sizes / Custom", systemImage: "slider.horizontal.3")
                    .font(DS.TypeScale.caption.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(DS.ColorToken.accent)
        }
        .padding(DS.Space.stack)
        .background(DS.ColorToken.backgroundSecondary, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private var qualitySection: some View {
        VStack(alignment: .leading, spacing: DS.Space.tight) {
            Text("Quality")
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .textCase(.uppercase)

            HStack(spacing: 8) {
                ForEach(ExportQualityPreset.allCases) { preset in
                    DSSegmentedChip(
                        title: preset.displayName,
                        isSelected: configuration.qualityPreset == preset
                    ) {
                        configuration.qualityPreset = preset
                    }
                }
            }

            Text("\(configuration.qualityPreset.displayName)")
                .font(DS.TypeScale.body.weight(.semibold))
                .foregroundStyle(DS.ColorToken.label)
            Text(configuration.qualityPreset.qualityLabel)
                .font(DS.TypeScale.caption)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
        }
        .padding(DS.Space.stack)
        .background(DS.ColorToken.backgroundSecondary, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private var estimateSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.tight) {
            Text("Estimated size")
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .textCase(.uppercase)

            if products.count > 1 {
                Text("\(products.count) images")
                    .font(DS.TypeScale.body.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.label)
                Text("Estimated total: \(ExportSizeEstimator.formattedBatchTotalRange(products: products, configuration: configuration))")
                    .font(DS.TypeScale.caption)
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
            } else if let meta = effectiveMeta {
                Text(ExportSizeEstimator.formattedSingleEstimate(
                    width: meta.width,
                    height: meta.height,
                    quality: configuration.jpegQuality,
                    format: .jpg,
                    complexityFactor: meta.complexityFactor
                ))
                .font(DS.TypeScale.body.weight(.semibold))
                .foregroundStyle(DS.ColorToken.label)
            }

            Text("Approximate — actual file size depends on image content.")
                .font(DS.TypeScale.micro)
                .foregroundStyle(DS.ColorToken.tertiaryLabel)
        }
        .padding(DS.Space.stack)
        .background(DS.ColorToken.backgroundSecondary, in: RoundedRectangle(cornerRadius: DS.Radius.card, style: .continuous))
    }

    private var formatSection: some View {
        VStack(alignment: .leading, spacing: DS.Space.section) {
            Text("Export")
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .textCase(.uppercase)

            exportGroup(title: "Package") {
                formatButton(
                    title: "Export Package",
                    subtitle: isSingleImage
                        ? "ZIP with image, product CSV, and manifest"
                        : "ZIP with selected images, product CSV, and manifest",
                    systemImage: PSDesignIcons.zip,
                    emphasis: .primary,
                    action: { onZip(); dismiss() }
                )
            }

            exportGroup(title: "Images") {
                formatButton(
                    title: isSingleImage ? "JPG Image…" : "JPG Images…",
                    subtitle: "Share processed photos. Optional CSV on the next step.",
                    systemImage: "photo",
                    emphasis: .secondary,
                    action: { onJPG(); dismiss() }
                )
                formatButton(
                    title: isSingleImage ? "PNG Transparent Cutout…" : "PNG Transparent Cutouts…",
                    subtitle: "Keeps transparency when backgrounds were removed. Optional CSV next.",
                    systemImage: "circle.dashed",
                    emphasis: .secondary,
                    action: { onPNG(); dismiss() }
                )
            }

            exportGroup(title: "Data") {
                formatButton(
                    title: "CSV Only",
                    subtitle: "Product metadata spreadsheet without images.",
                    systemImage: PSDesignIcons.csv,
                    emphasis: .secondary,
                    action: { onCSV(); dismiss() }
                )
            }
        }
    }

    private func exportGroup<Content: View>(
        title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DS.Space.tight) {
            Text(title)
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .textCase(.uppercase)
            VStack(spacing: DS.Space.stack) {
                content()
            }
        }
    }

    private enum Emphasis {
        case primary
        case secondary
    }

    private func formatButton(
        title: String,
        subtitle: String,
        systemImage: String,
        emphasis: Emphasis,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 17, weight: .semibold))
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                    Text(subtitle)
                        .font(DS.TypeScale.micro)
                        .opacity(0.85)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .bold))
                    .opacity(0.45)
            }
            .foregroundStyle(emphasis == .primary ? DS.ColorToken.onAccent : DS.ColorToken.label)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .fill(emphasis == .primary ? DS.ColorToken.primaryButtonFill : DS.ColorToken.backgroundTertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                    .stroke(DS.ColorToken.separator, lineWidth: 1)
            )
        }
        .buttonStyle(FeedbackPressButtonStyle(pressedScale: DS.Motion.pressScaleCompact, playsHaptic: true))
    }
}

struct ExportCustomSizeSheet: View {
    @Binding var configuration: ExportConfiguration
    @Environment(\.dismiss) private var dismiss
    @State private var widthText = ""
    @State private var heightText = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Width", text: $widthText)
                        .keyboardType(.numberPad)
                    TextField("Height", text: $heightText)
                        .keyboardType(.numberPad)
                } footer: {
                    Text("Custom export size preserves your aspect ratio rules. Preview canvas size is unchanged.")
                }
            }
            .navigationTitle("Custom Size")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        let w = Int(widthText) ?? 2400
                        let h = Int(heightText) ?? 2400
                        configuration.resolutionPreset = .custom
                        configuration.customWidth = max(100, min(4096, w))
                        configuration.customHeight = max(100, min(4096, h))
                        dismiss()
                    }
                }
            }
            .onAppear {
                if configuration.resolutionPreset == .custom {
                    widthText = String(configuration.customWidth ?? 2400)
                    heightText = String(configuration.customHeight ?? 2400)
                } else if let edge = configuration.resolutionPreset.squareLongEdge {
                    widthText = String(edge)
                    heightText = String(edge)
                }
            }
        }
        .presentationDetents([.medium])
    }
}
