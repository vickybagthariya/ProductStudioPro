import SwiftUI

struct ExportProgressView: View {
    @ObservedObject var controller: ExportProgressController
    var onCancel: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ringPulse = false
    @State private var checkmarkScale: CGFloat = 0.6

    var body: some View {
        ZStack {
            DS.ColorToken.groupedBackground
                .ignoresSafeArea()

            VStack(spacing: DS.Space.section) {
                Spacer(minLength: DS.Space.section)

                if controller.isOpeningShare {
                    openingShareContent
                } else if controller.showCompletionCheckmark {
                    completionContent
                } else {
                    progressContent
                }

                Spacer(minLength: DS.Space.section)

                if controller.showsCancelButton {
                    Button("Cancel", role: .cancel) {
                        onCancel()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                    .padding(.bottom, DS.Space.section)
                }
            }
            .padding(.horizontal, DS.Space.screenHorizontal)
        }
        .interactiveDismissDisabled(true)
        .accessibilityElement(children: .contain)
    }

    private var progressContent: some View {
        VStack(spacing: DS.Space.stack) {
            Text(controller.primaryTitle)
                .font(DS.TypeScale.sectionTitle)
                .foregroundStyle(DS.ColorToken.label)

            progressIndicator
                .padding(.vertical, DS.Space.tight)

            Text(controller.exportingCountLabel)
                .font(.system(size: 44, weight: .semibold, design: .rounded))
                .foregroundStyle(DS.ColorToken.label)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : DS.Motion.pressSpringSoft, value: controller.completedCount)
                .animation(reduceMotion ? nil : DS.Motion.pressSpringSoft, value: controller.phase)

            if !controller.isPackaging {
                Text("\(controller.progressPercent)%")
                    .font(DS.TypeScale.sectionTitle.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .contentTransition(.numericText())
            }

            Text(controller.configurationLine)
                .font(DS.TypeScale.caption)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .multilineTextAlignment(.center)

            if controller.isPackaging {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(DS.ColorToken.accent)
                    .scaleEffect(1.1)
            } else {
                ProgressView(value: controller.progressFraction)
                    .progressViewStyle(.linear)
                    .tint(DS.ColorToken.accent)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: controller.progressFraction)
            }

            Text(controller.statusLine)
                .font(DS.TypeScale.body)
                .foregroundStyle(DS.ColorToken.label)
                .multilineTextAlignment(.center)

            if let eta = controller.etaLabel {
                Text(eta)
                    .font(DS.TypeScale.caption)
                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
            }

            if let sizeLine = controller.optionalSizeLine {
                Text(sizeLine)
                    .font(DS.TypeScale.caption)
                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
            }

            if controller.showMixedResolutionNote {
                Text("Some images will export at their highest available resolution.")
                    .font(DS.TypeScale.micro)
                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
                    .multilineTextAlignment(.center)
                    .padding(.top, 4)
            }
        }
        .accessibilityLabel(accessibilityProgressLabel)
    }

    private var completionContent: some View {
        VStack(spacing: DS.Space.stack) {
            ZStack {
                Circle()
                    .fill(DS.ColorToken.accent.opacity(0.12))
                    .frame(width: 88, height: 88)
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundStyle(DS.ColorToken.accent)
                    .scaleEffect(checkmarkScale)
            }
            .onAppear {
                guard !reduceMotion else {
                    checkmarkScale = 1
                    return
                }
                withAnimation(DS.Motion.pressSpringSoft) {
                    checkmarkScale = 1
                }
            }

            Text(controller.primaryTitle)
                .font(DS.TypeScale.sectionTitle)
                .foregroundStyle(DS.ColorToken.label)

            Text(controller.completionSummaryLine)
                .font(DS.TypeScale.sectionTitle.weight(.semibold))
                .foregroundStyle(DS.ColorToken.label)

            Text(controller.completionDetailLine)
                .font(DS.TypeScale.caption)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .multilineTextAlignment(.center)
        }
        .accessibilityLabel("Export ready. \(controller.completionSummaryLine)")
    }

    private var openingShareContent: some View {
        VStack(spacing: DS.Space.stack) {
            ProgressView()
                .progressViewStyle(.circular)
                .tint(DS.ColorToken.accent)
                .scaleEffect(1.35)
                .frame(width: 96, height: 96)

            Text(controller.primaryTitle)
                .font(DS.TypeScale.sectionTitle)
                .foregroundStyle(DS.ColorToken.label)

            Text(controller.statusLine)
                .font(DS.TypeScale.body)
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .multilineTextAlignment(.center)

            if let sizeLine = controller.optionalSizeLine {
                Text(sizeLine)
                    .font(DS.TypeScale.caption)
                    .foregroundStyle(DS.ColorToken.tertiaryLabel)
            }
        }
        .accessibilityLabel("Opening share. \(controller.statusLine)")
    }

    @ViewBuilder
    private var progressIndicator: some View {
        if controller.isPackaging {
            ZStack {
                Circle()
                    .stroke(DS.ColorToken.separator.opacity(0.35), lineWidth: 6)
                    .frame(width: 96, height: 96)
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(DS.ColorToken.accent)
                    .scaleEffect(1.2)
            }
        } else {
            progressRing
        }
    }

    private var progressRing: some View {
        ZStack {
            Circle()
                .stroke(DS.ColorToken.separator.opacity(0.35), lineWidth: 6)
                .frame(width: 96, height: 96)

            Circle()
                .trim(from: 0, to: controller.progressFraction)
                .stroke(
                    DS.ColorToken.accent,
                    style: StrokeStyle(lineWidth: 6, lineCap: .round)
                )
                .frame(width: 96, height: 96)
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: controller.progressFraction)

            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(DS.ColorToken.accent)
                .scaleEffect(reduceMotion ? 1 : (ringPulse ? 1.04 : 0.96))
                .animation(
                    reduceMotion ? nil : .easeInOut(duration: 1.4).repeatForever(autoreverses: true),
                    value: ringPulse
                )
        }
        .onAppear {
            ringPulse = true
        }
    }

    private var accessibilityProgressLabel: String {
        if controller.isPackaging {
            return "Packaging export. \(controller.statusLine)"
        }
        return "Exporting image \(min(controller.completedCount + 1, max(controller.totalCount, 1))) of \(max(controller.totalCount, 1)), \(controller.progressPercent) percent"
    }
}

struct ExportShareHandoffOverlay: View {
    @ObservedObject var controller: ExportProgressController

    var body: some View {
        ZStack {
            DS.ColorToken.groupedBackground
                .ignoresSafeArea()

            VStack(spacing: DS.Space.stack) {
                ProgressView()
                    .progressViewStyle(.circular)
                    .tint(DS.ColorToken.accent)
                    .scaleEffect(1.35)
                    .frame(width: 96, height: 96)

                Text(controller.primaryTitle)
                    .font(DS.TypeScale.sectionTitle)
                    .foregroundStyle(DS.ColorToken.label)

                Text(controller.statusLine)
                    .font(DS.TypeScale.body)
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                    .multilineTextAlignment(.center)

                if let sizeLine = controller.optionalSizeLine {
                    Text(sizeLine)
                        .font(DS.TypeScale.caption)
                        .foregroundStyle(DS.ColorToken.tertiaryLabel)
                }
            }
            .padding(.horizontal, DS.Space.screenHorizontal)
        }
        .interactiveDismissDisabled(true)
        .accessibilityLabel("Opening share. \(controller.statusLine)")
    }
}
