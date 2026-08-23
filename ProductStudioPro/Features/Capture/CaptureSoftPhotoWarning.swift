import SwiftUI

/// Compact, nonblocking clearly-soft warning. Does not cover the photo or identification fields.
struct CaptureSoftPhotoWarning: View {
    var onRetake: () -> Void
    var onUseAnyway: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: PSDesignSpacing.xs) {
            HStack(alignment: .top, spacing: PSDesignSpacing.sm) {
                Image(systemName: PSDesignIcons.warning)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(PSDesignColors.warning)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Photo may be blurry")
                        .font(DS.TypeScale.rowTitle.weight(.semibold))
                        .foregroundStyle(DS.ColorToken.label)
                    Text("Some product details may not look sharp. You can retake it or continue.")
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.secondaryLabel)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: PSDesignSpacing.sm) {
                Button("Retake", action: onRetake)
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Opens the camera to replace this photo")

                Button("Use Anyway", action: onUseAnyway)
                    .buttonStyle(SecondaryButtonStyle())
                    .accessibilityHint("Keeps this photo and continues")
            }
        }
        .padding(PSDesignSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: PSDesignRadius.md, style: .continuous)
                .fill(PSDesignColors.warning.opacity(0.12))
        )
        .overlay(
            RoundedRectangle(cornerRadius: PSDesignRadius.md, style: .continuous)
                .stroke(PSDesignColors.warning.opacity(0.35), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Photo may be blurry. Some product details may not look sharp.")
    }
}
