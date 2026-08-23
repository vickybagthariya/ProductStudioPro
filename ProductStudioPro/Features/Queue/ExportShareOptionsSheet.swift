import SwiftUI

/// Full-width share/export format picker — clear outcomes for Images / Images+CSV / Package.
struct ExportShareOptionsSheet: View {
    let title: String
    let message: String
    var isSingleImage: Bool = false
    let onZip: () -> Void
    let onJPG: () -> Void
    let onPNG: () -> Void
    let onCSV: () -> Void
    var onCancel: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: DS.Space.section) {
                    Text(message)
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)

                    exportGroup(title: "Package") {
                        shareOptionButton(
                            title: "Export Package",
                            subtitle: isSingleImage
                                ? "ZIP with image, product CSV, and manifest"
                                : "ZIP with selected images, product CSV, and manifest",
                            systemImage: PSDesignIcons.zip,
                            emphasis: .primary,
                            action: onZip
                        )
                    }

                    exportGroup(title: "Images") {
                        shareOptionButton(
                            title: isSingleImage ? "JPG Image…" : "JPG Images…",
                            subtitle: "Share processed photos. Optional CSV on the next step.",
                            systemImage: "photo",
                            emphasis: .secondary,
                            action: onJPG
                        )
                        shareOptionButton(
                            title: isSingleImage ? "PNG Transparent Cutout…" : "PNG Transparent Cutouts…",
                            subtitle: "Keeps transparency when backgrounds were removed. Optional CSV next.",
                            systemImage: "circle.dashed",
                            emphasis: .secondary,
                            action: onPNG
                        )
                    }

                    exportGroup(title: "Data") {
                        shareOptionButton(
                            title: "CSV Only",
                            subtitle: "Product metadata spreadsheet without images.",
                            systemImage: PSDesignIcons.csv,
                            emphasis: .secondary,
                            action: onCSV
                        )
                    }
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
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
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

    private func shareOptionButton(
        title: String,
        subtitle: String,
        systemImage: String,
        emphasis: Emphasis,
        action: @escaping () -> Void
    ) -> some View {
        Button {
            action()
            dismiss()
        } label: {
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
        .accessibilityLabel("\(title). \(subtitle)")
    }
}
