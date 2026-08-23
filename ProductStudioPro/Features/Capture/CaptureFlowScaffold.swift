import SwiftUI

/// Scroll targets for the guided capture workflow.
enum CaptureScrollID {
    /// Primary Retake Photo button — post-capture auto-scroll anchor.
    static let retakePhoto = "retakePhoto"
    static let identifyProduct = "identifyProduct"
}

/// Capture-specific screen chrome using PSDesign tokens.
struct CaptureFlowScaffold<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    let queueCount: Int
    let onBack: () -> Void
    let onHome: () -> Void
    let onQueue: () -> Void
    var scrollDismissesKeyboardInteractively: Bool = false
    @Binding var scrollTargetID: String?
    var scrollAnchor: UnitPoint = .top
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    content()
                        .padding(.horizontal, PSDesignSpacing.screenHorizontal)
                        .padding(.top, PSDesignSpacing.sm)
                        .padding(.bottom, PSDesignSpacing.lg)
                }
                .scrollDismissesKeyboard(scrollDismissesKeyboardInteractively ? .interactively : .never)
                .onChange(of: scrollTargetID) { _, targetID in
                    guard let targetID else { return }
                    withAnimation(PSDesignMotion.springSoft) {
                        proxy.scrollTo(targetID, anchor: scrollAnchor)
                    }
                    DispatchQueue.main.async {
                        scrollTargetID = nil
                    }
                }
            }

            reviewQueueFooter
        }
        .background(PSDesignColors.background)
        .navigationBarHidden(true)
    }

    private var reviewQueueTitle: String {
        "Review Queue (\(queueCount))"
    }

    private var reviewQueueFooter: some View {
        SecondaryButton(reviewQueueTitle, systemImage: PSDesignIcons.queue, action: onQueue)
            .padding(.horizontal, PSDesignSpacing.screenHorizontal)
            .padding(.top, PSDesignSpacing.sm)
            .safeAreaPadding(.bottom, 10)
            .accessibilityLabel("Review queue, \(queueCount) items")
    }

    private var header: some View {
        HStack(alignment: .center, spacing: PSDesignSpacing.sm) {
            CircularIconButton(
                systemName: PSDesignIcons.back,
                accessibilityLabel: "Back",
                style: .ghost,
                action: onBack
            )

            VStack(alignment: .leading, spacing: PSDesignSpacing.xs) {
                HStack(alignment: .center, spacing: PSDesignSpacing.xs) {
                    Text(title)
                        .font(PSDesignTypography.headline)
                        .foregroundStyle(PSDesignColors.textPrimary)
                        .lineLimit(1)

                    CircularIconButton(
                        systemName: PSDesignIcons.home,
                        accessibilityLabel: "Home",
                        style: .ghost,
                        action: onHome
                    )
                }

                if let subtitle {
                    Text(subtitle)
                        .psCaption()
                        .lineLimit(2)
                }
            }

            Spacer(minLength: PSDesignSpacing.sm)
        }
        .padding(.horizontal, PSDesignSpacing.screenHorizontal)
        .padding(.top, PSDesignSpacing.sm)
        .padding(.bottom, PSDesignSpacing.sm)
    }
}

// MARK: - Toast

struct CaptureFlowToast: View {
    let text: String

    var body: some View {
        Text(text)
            .font(PSDesignTypography.headline)
            .foregroundStyle(PSDesignColors.onPrimaryAccent)
            .padding(.horizontal, PSDesignSpacing.md)
            .padding(.vertical, PSDesignSpacing.sm + 2)
            .background(Capsule().fill(PSDesignColors.primaryButtonFill))
            .psShadowMedium()
    }
}
