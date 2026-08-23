#if DEBUG
import SwiftUI
import UIKit

/// DEBUG-only Gate 2 lab. Visual chrome only — capture, focus, and export stay on the model/service.
struct ProductCameraFoundationLabView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var model = ProductCameraFoundationModel()
    @State private var isClosing = false
    @State private var reticleOpacity: Double = 0
    @State private var reticleScale: CGFloat = 1.15
    @State private var shutterScale: CGFloat = 1
    @State private var shutterRingPulse = false
    @State private var showPartialExportConfirm = false
    @State private var partialExportMessage = ""
    @ScaledMetric(relativeTo: .caption2) private var scaledLabel: CGFloat = ProductCameraLabChromeMetrics.controlLabelSize

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                ProductCameraPreviewView(
                    session: model.previewSession,
                    attach: { layer in
                        model.attachPreview(layer)
                    },
                    onTap: { layerPoint, devicePoint, viewSize in
                        model.applyTap(layerPoint: layerPoint, devicePoint: devicePoint, viewSize: viewSize)
                    }
                )
                .ignoresSafeArea()

                bottomScrim

                reticleOverlay(in: geo.size)

                VStack(spacing: 0) {
                    topChrome
                        .padding(.top, geo.safeAreaInsets.top + 4)
                        .padding(.horizontal, ProductCameraLabChromeMetrics.horizontalPadding)
                    if let result = model.lastExportResult, !result.isEmpty {
                        Text(result)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(model.lastExportError == nil ? mint : .orange)
                            .multilineTextAlignment(.center)
                            .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                    } else if let error = model.userError {
                        Text(error)
                            .font(.caption2)
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                            .shadow(color: .black.opacity(0.55), radius: 4, y: 1)
                            .padding(.horizontal, 16)
                            .padding(.top, 4)
                    }
                    Spacer(minLength: 0)
                        .allowsHitTesting(false)
                    bottomChrome(safeBottom: max(geo.safeAreaInsets.bottom, 8))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                if model.chrome.isAdvancedInspectorPresented {
                    advancedInspector
                }
            }
        }
        .sheet(isPresented: $model.isFusionComparePresented) {
            if let compare = model.fusionCompare {
                ProductCameraFusionCompareView(state: compare)
            }
        }
        .statusBarHidden(true)
        .background(HostViewControllerReader { model.hostViewController = $0 })
        .onAppear {
            model.collapseControlDeck()
            model.openLab()
        }
        .onChange(of: model.focusReticleToken) { _, _ in
            animateReticle()
            playFocusReticleHaptic()
        }
        .onChange(of: model.shutterFeedbackToken) { _, token in
            guard token > 0 else { return }
            playShutterFeedback()
        }
        .onChange(of: model.bracketCompletionFeedbackToken) { _, token in
            guard token > 0 else { return }
            playBracketCompletionHaptic()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didReceiveMemoryWarningNotification)) { _ in
            model.handleMemoryWarning()
        }
        .alert("Save partial test set?", isPresented: $showPartialExportConfirm) {
            Button("Save Anyway") {
                presentExport(model.confirmPartialExport())
            }
            Button("Cancel", role: .cancel) {
                model.cancelPartialExport()
            }
        } message: {
            Text(partialExportMessage)
        }
    }

    private func reticleOverlay(in size: CGSize) -> some View {
        Group {
            if let point = model.focusReticleNormalized {
                Circle()
                    .stroke(mint, lineWidth: 1.5)
                    .frame(width: 52, height: 52)
                    .overlay(
                        Circle()
                            .fill(mint)
                            .frame(width: 4, height: 4)
                    )
                    .scaleEffect(reticleScale)
                    .opacity(reticleOpacity)
                    .position(x: point.x * size.width, y: point.y * size.height)
                    .accessibilityLabel("Focus point")
                    .id(model.focusReticleToken)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topChrome: some View {
        HStack(alignment: .center, spacing: 8) {
            chromeIconButton(
                systemName: PSDesignIcons.close,
                label: "Close",
                action: close
            )
            .disabled(isClosing)

            Spacer(minLength: 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    collapseIfExpandedFromChrome()
                }

            Text(model.compactStatusLabel)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .shadow(color: .black.opacity(0.7), radius: 6, y: 1)
                .accessibilityLabel("Camera status \(model.compactStatusLabel)")

            Spacer(minLength: 4)
                .contentShape(Rectangle())
                .onTapGesture {
                    collapseIfExpandedFromChrome()
                }

            chromeIconButton(
                systemName: model.isControlDeckExpanded ? "chevron.down" : "chevron.up",
                label: model.isControlDeckExpanded ? "Collapse controls" : "Expand controls",
                action: {
                    animateChrome {
                        model.toggleControlDeck()
                    }
                }
            )
            .disabled(isClosing)
        }
    }

    private var bottomScrim: some View {
        LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: Color.black.opacity(0.08), location: 0.30),
                .init(color: Color.black.opacity(0.32), location: 0.62),
                .init(color: Color.black.opacity(0.58), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: ProductCameraLabChromeMetrics.bottomScrimHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func bottomChrome(safeBottom: CGFloat) -> some View {
        let expanded = model.isControlDeckExpanded
        return VStack(spacing: 8) {
            if expanded, let selected = model.selectedControl {
                contextualRow(selected)
                    .id(selected)
                    .transition(contextualTransition)
            }
            if expanded {
                primaryControlRow
                    .transition(contextualTransition)
            }
            shutterRow
        }
        .padding(.horizontal, ProductCameraLabChromeMetrics.horizontalPadding)
        .padding(.bottom, safeBottom + 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(expanded ? "Camera controls" : "Camera shutter")
        .animation(chromeAnimation, value: model.isControlDeckExpanded)
        .animation(chromeAnimation, value: model.selectedControl)
    }

    private var primaryControlRow: some View {
        HStack(spacing: 0) {
            ForEach(ProductCameraLabControlItem.allCases, id: \.self) { item in
                primaryControl(item)
                    .frame(maxWidth: .infinity)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Camera tools")
    }

    private func primaryControl(_ item: ProductCameraLabControlItem) -> some View {
        let selected = model.selectedControl == item
        let symbol = item.systemImage(isAEWBLocked: model.controls.isAEWBLocked)
        return Button {
            PSDesignHaptics.selection()
            animateChrome {
                model.selectControl(item)
            }
        } label: {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: ProductCameraLabChromeMetrics.iconPointSize, weight: .semibold))
                    .foregroundStyle(selected ? Color.black : Color.white)
                    .frame(
                        width: ProductCameraLabChromeMetrics.hitTarget,
                        height: ProductCameraLabChromeMetrics.hitTarget
                    )
                    .background(
                        Circle().fill(selected ? mint : chromeFill)
                    )
                Text(item.shortLabel)
                    .font(.system(size: controlLabelSize, weight: .semibold))
                    .foregroundStyle(selected ? mint : Color.white.opacity(0.72))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .allowsTightening(true)
            }
            .frame(minWidth: ProductCameraLabChromeMetrics.hitTarget)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.shortLabel)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    @ViewBuilder
    private func contextualRow(_ item: ProductCameraLabControlItem) -> some View {
        switch item {
        case .ev:
            exposureControls
        case .lock:
            lockToggle
        case .focus:
            diagnosticModeBar
        case .progress:
            captureChecklist
        case .save:
            saveTestSetButton
        case .advanced:
            advancedStrip
        }
    }

    private var shutterRow: some View {
        ZStack(alignment: .bottom) {
            HStack(alignment: .bottom) {
                lastCaptureThumb
                fusionCompareChip
                Spacer(minLength: 0)
            }
            VStack(spacing: 8) {
                if model.showsCollapsedFocusModeBadge {
                    Text(model.compactFocusModeShortTitle)
                        .font(.system(size: controlLabelSize, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 28)
                        .background(Capsule(style: .continuous).fill(chromeFill))
                        .accessibilityLabel("Focus mode \(model.compactFocusModeShortTitle)")
                }
                shutterButton
            }
        }
    }

    private var lastCaptureThumb: some View {
        Group {
            if let thumbnail = model.focusPlanes.first?.thumbnail ?? model.latestThumbnail {
                Image(uiImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(width: ProductCameraLabChromeMetrics.hitTarget, height: ProductCameraLabChromeMetrics.hitTarget)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(0.55), lineWidth: 1)
                    )
                    .accessibilityLabel("Last capture")
            } else {
                Color.clear
                    .frame(width: ProductCameraLabChromeMetrics.hitTarget, height: ProductCameraLabChromeMetrics.hitTarget)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder
    private var fusionCompareChip: some View {
        if model.fusionCompare != nil || model.isPreparingAdaptiveDiagnostics {
            Button {
                if model.fusionCompare != nil {
                    model.isFusionComparePresented = true
                }
            } label: {
                Text(model.isPreparingAdaptiveDiagnostics ? "Fusing…" : "Fusion")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .frame(height: ProductCameraLabChromeMetrics.hitTarget)
                    .background(Capsule(style: .continuous).fill(Color.black.opacity(0.72)))
            }
            .buttonStyle(.plain)
            .disabled(model.fusionCompare == nil)
            .accessibilityLabel(model.fusionStatusLine.isEmpty ? "Fusion compare" : model.fusionStatusLine)
        }
    }

    private var shutterButton: some View {
        Button {
            if model.capture() {
                PSDesignHaptics.tap()
            }
        } label: {
            ZStack {
                Circle()
                    .stroke(mint.opacity(shutterRingPulse ? 0.85 : 0), lineWidth: 2)
                    .frame(
                        width: ProductCameraLabChromeMetrics.shutterOuter + 12,
                        height: ProductCameraLabChromeMetrics.shutterOuter + 12
                    )
                    .scaleEffect(shutterRingPulse ? 1.06 : 1)
                Circle()
                    .trim(from: 0, to: model.controls.isAdaptiveSequenceActive ? max(0.04, model.adaptiveProgress) : 0)
                    .stroke(mint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(
                        width: ProductCameraLabChromeMetrics.shutterOuter + 10,
                        height: ProductCameraLabChromeMetrics.shutterOuter + 10
                    )
                    .opacity(model.controls.isAdaptiveSequenceActive ? 1 : 0)
                    .accessibilityHidden(true)
                Circle()
                    .strokeBorder(Color.white.opacity(0.88), lineWidth: ProductCameraLabChromeMetrics.shutterRingWidth)
                    .frame(
                        width: ProductCameraLabChromeMetrics.shutterOuter,
                        height: ProductCameraLabChromeMetrics.shutterOuter
                    )
                Circle()
                    .fill(model.shutterEnabled ? Color.white : Color.white.opacity(0.35))
                    .frame(
                        width: ProductCameraLabChromeMetrics.shutterInner,
                        height: ProductCameraLabChromeMetrics.shutterInner
                    )
            }
            .frame(
                width: ProductCameraLabChromeMetrics.shutterOuter,
                height: ProductCameraLabChromeMetrics.shutterOuter
            )
            .scaleEffect(shutterScale)
        }
        .buttonStyle(.plain)
        .disabled(!model.shutterEnabled || isClosing)
        .accessibilityLabel("Shutter")
    }

    private var exposureControls: some View {
        HStack(spacing: 8) {
            Image(systemName: "minus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: ProductCameraLabChromeMetrics.hitTarget)
                .accessibilityHidden(true)
            Slider(
                value: $model.draftExposureBias,
                in: model.controls.displayMinExposureBias...model.controls.displayMaxExposureBias,
                step: 0.1
            ) { editing in
                if editing {
                    model.beginExposureBiasEdit()
                } else {
                    model.commitExposureBias(model.draftExposureBias)
                }
            }
            .tint(mint)
            .disabled(model.controls.isAEWBLocked || isClosing)
            .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
            Image(systemName: "plus")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: ProductCameraLabChromeMetrics.hitTarget)
                .accessibilityHidden(true)
            Text(String(format: "%+.1f", model.draftExposureBias))
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.white)
                .frame(minWidth: 36, alignment: .trailing)
                .accessibilityLabel("Exposure \(String(format: "%+.1f", model.draftExposureBias))")
        }
        .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
    }

    private var lockToggle: some View {
        Button {
            if model.controls.isAEWBLocked {
                model.unlockAEWB()
            } else {
                model.lockAEWB()
            }
        } label: {
            Text(model.lockControlTitle)
                .font(.caption.weight(.semibold))
                .foregroundStyle(model.controls.isAEWBLocked ? Color.black : Color.white)
                .padding(.horizontal, 16)
                .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
                .background(
                    Capsule(style: .continuous)
                        .fill(model.controls.isAEWBLocked ? mint : chromeFill)
                )
        }
        .buttonStyle(.plain)
        .disabled(isClosing || (!model.controls.isAEWBLocked && !model.shutterEnabled))
        .accessibilityLabel(model.lockControlTitle)
        .accessibilityAddTraits(model.controls.isAEWBLocked ? .isSelected : [])
    }

    /// Focus mode: Auto · Tap · Near (0.15) · Mid (0.50) · Far (0.85) · Adaptive.
    private var diagnosticModeBar: some View {
        HStack(spacing: 0) {
            diagnosticModeButton("Auto", mode: .auto)
            diagnosticModeButton("Tap", mode: .tap)
            diagnosticModeButton("Near", mode: .nearerManualPlane)
            diagnosticModeButton("Mid", mode: .middleManualPlane)
            diagnosticModeButton("Far", mode: .fartherManualPlane)
            diagnosticModeButton("Adaptive", mode: .adaptive)
        }
        .frame(height: ProductCameraLabChromeMetrics.focusSegmentHeight)
        .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
        .background(Capsule(style: .continuous).fill(chromeFill))
        .disabled(
            isClosing
                || model.controls.isManualFocusPending
                || model.controls.isLockPending
                || model.controls.isAdaptiveSequenceActive
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus mode")
    }

    private func diagnosticModeButton(_ title: String, mode: ProductCameraCaptureMode) -> some View {
        let selected = model.controls.captureMode == mode
        return Button {
            model.selectDiagnosticMode(mode)
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(selected ? Color.black : Color.white)
                .frame(maxWidth: .infinity)
                .frame(minHeight: ProductCameraLabChromeMetrics.focusSegmentHeight)
                .background(
                    Capsule(style: .continuous)
                        .fill(selected ? mint : Color.clear)
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(focusModeAccessibilityLabel(title: title, mode: mode))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func focusModeAccessibilityLabel(title: String, mode: ProductCameraCaptureMode) -> String {
        if let preset = ProductCameraManualFocusPreset.diagnosticPlanes.first(where: { $0.captureMode == mode }) {
            return "Focus \(title), lens position \(ProductCameraFocusMath.formatLens(preset.lensPosition))"
        }
        return "Focus \(title)"
    }

    private var captureChecklist: some View {
        HStack(spacing: 10) {
            checklistItem("Auto", done: model.capturedModes.contains(.auto))
            checklistItem("Tap", done: model.capturedModes.contains(.tap))
            checklistItem("Near", done: model.capturedModes.contains(.nearerManualPlane))
            checklistItem("Mid", done: model.capturedModes.contains(.middleManualPlane))
            checklistItem("Far", done: model.capturedModes.contains(.fartherManualPlane))
        }
        .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Test progress")
    }

    private func checklistItem(_ title: String, done: Bool) -> some View {
        Text("\(title) \(done ? "✓" : "○")")
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(done ? mint : Color.white.opacity(0.72))
            .frame(maxWidth: .infinity)
            .accessibilityLabel("\(title) \(done ? "captured" : "not captured")")
    }

    private var saveTestSetButton: some View {
        Button {
            if model.canRetryExport {
                presentExport(model.retryExport())
            } else {
                presentExport(model.requestExport())
            }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "square.and.arrow.down")
                    .font(.system(size: 14, weight: .semibold))
                Text(model.saveControlStatus)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(Color.black)
            .padding(.horizontal, 16)
            .frame(maxWidth: .infinity, minHeight: ProductCameraLabChromeMetrics.hitTarget)
            .background(Capsule(style: .continuous).fill(mint))
        }
        .buttonStyle(.plain)
        .disabled(!model.canShareTestSet || isClosing)
        .accessibilityLabel(model.saveControlStatus)
    }

    private var advancedStrip: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(model.advancedTelemetryLine)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(model.advancedTelemetryLine)
                Button {
                    animateChrome {
                        model.setAdvancedDisclosed(!model.chrome.isAdvancedDisclosed)
                    }
                } label: {
                    Image(systemName: model.chrome.isAdvancedDisclosed ? "chevron.down" : "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: ProductCameraLabChromeMetrics.hitTarget, height: ProductCameraLabChromeMetrics.hitTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(model.chrome.isAdvancedDisclosed ? "Hide manual focus" : "Show manual focus")
                Button {
                    model.presentAdvancedInspector()
                } label: {
                    Image(systemName: "info.circle")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: ProductCameraLabChromeMetrics.hitTarget, height: ProductCameraLabChromeMetrics.hitTarget)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open diagnostic inspector")
            }
            .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
            if model.chrome.isAdvancedDisclosed {
                HStack(spacing: 8) {
                    Text("Lens \(ProductCameraFocusMath.formatLens(model.manualSliderPosition))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(minWidth: 64, alignment: .leading)
                    Slider(
                        value: $model.manualSliderPosition,
                        in: 0...1
                    ) { editing in
                        if !editing {
                            model.setManualFocus(position: model.manualSliderPosition, label: "custom")
                        }
                    }
                    .tint(mint)
                    .disabled(!model.controls.supportsLockedFocus || model.controls.isManualFocusPending || isClosing)
                    .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
                }
            }
        }
    }

    private var advancedInspector: some View {
        ZStack {
            Color.black.opacity(0.35)
                .ignoresSafeArea()
                .onTapGesture {
                    model.dismissAdvancedInspector()
                }
                .accessibilityLabel("Dismiss diagnostic inspector")
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Diagnostics")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button {
                        model.dismissAdvancedInspector()
                    } label: {
                        Image(systemName: PSDesignIcons.close)
                            .font(.system(size: ProductCameraLabChromeMetrics.iconPointSize, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: ProductCameraLabChromeMetrics.hitTarget, height: ProductCameraLabChromeMetrics.hitTarget)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Close diagnostics")
                }
                Text(model.focusStatusLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.88))
                Text("Focus \(model.controls.deviceFocusMode) · AE \(model.controls.deviceExposureMode) · WB \(model.controls.deviceWhiteBalanceMode)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.78))
                Text(
                    String(
                        format: "WB gains %.3f %.3f %.3f",
                        model.controls.whiteBalanceRed,
                        model.controls.whiteBalanceGreen,
                        model.controls.whiteBalanceBlue
                    )
                )
                .font(.caption2.monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.78))
                Text(model.advancedTelemetryLine)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.78))
                if !model.fusionStatusLine.isEmpty {
                    Text(model.fusionStatusLine)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(Color.white.opacity(0.78))
                }
                Button {
                    model.setForceValidationTimeoutEnabled(!model.forceValidationTimeoutEnabled)
                } label: {
                    Text(model.forceValidationTimeoutEnabled ? "Force validation timeout · ON" : "Force validation timeout")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(model.forceValidationTimeoutEnabled ? Color.black : Color.white)
                        .padding(.horizontal, 12)
                        .frame(maxWidth: .infinity, minHeight: ProductCameraLabChromeMetrics.hitTarget, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(model.forceValidationTimeoutEnabled ? mint : Color.white.opacity(0.12))
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Force validation timeout")
                .accessibilityHint("Next Adaptive fusion that reaches validation uses the timeout fallback path, then this switch turns off.")
                .accessibilityAddTraits(model.forceValidationTimeoutEnabled ? .isSelected : [])
                if model.fusionCompare != nil {
                    Button("Open fusion compare") {
                        model.dismissAdvancedInspector()
                        model.isFusionComparePresented = true
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(mint)
                    .frame(minHeight: ProductCameraLabChromeMetrics.hitTarget)
                    .accessibilityLabel("Open fusion compare")
                }
            }
            .padding(14)
            .frame(maxWidth: 340)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(Color.black.opacity(0.88))
            )
            .padding(.horizontal, 24)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Diagnostic inspector")
        }
    }

    private func chromeIconButton(systemName: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: ProductCameraLabChromeMetrics.iconPointSize, weight: .semibold))
                .foregroundStyle(.white)
                .frame(
                    width: ProductCameraLabChromeMetrics.hitTarget,
                    height: ProductCameraLabChromeMetrics.hitTarget
                )
                .background(Circle().fill(chromeFill))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var mint: Color { Color(hex: BrandPalette.mint) }
    private var chromeFill: Color { Color.black.opacity(0.72) }
    private var controlLabelSize: CGFloat {
        min(11, max(ProductCameraLabChromeMetrics.controlLabelSize, scaledLabel))
    }

    private var chromeAnimation: Animation? {
        reduceMotion ? .easeInOut(duration: 0.12) : PSDesignMotion.springSoft
    }

    private var contextualTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(
                insertion: .opacity.combined(with: .move(edge: .bottom)),
                removal: .opacity
            )
    }

    private func animateChrome(_ changes: () -> Void) {
        if let chromeAnimation {
            withAnimation(chromeAnimation, changes)
        } else {
            changes()
        }
    }

    private func collapseIfExpandedFromChrome() {
        guard model.isControlDeckExpanded else { return }
        animateChrome {
            model.collapseControlDeck()
        }
    }

    private func presentExport(_ decision: ProductCameraShareDecision) {
        switch decision {
        case .empty, .failed:
            break
        case .needsConfirmation(let missing, _):
            partialExportMessage = "This set is missing \(missing). Save available captures anyway?"
            showPartialExportConfirm = true
        case .preparingDiagnostics:
            break
        case .ready:
            model.presentStagedExportIfNeeded()
        }
    }

    private func playShutterFeedback() {
        shutterScale = ProductCameraLabChromeMetrics.shutterPressScale
        shutterRingPulse = true
        let spring = reduceMotion ? Animation.easeOut(duration: 0.12) : PSDesignMotion.springSoft
        withAnimation(spring) {
            shutterScale = 1
        }
        withAnimation(.easeOut(duration: reduceMotion ? 0.16 : 0.28)) {
            shutterRingPulse = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.16 : 0.32)) {
            model.noteShutterFeedbackEnded()
        }
    }

    private func playBracketCompletionHaptic() {
        guard InteractionHaptics.vibrateEnabledFromSettings else { return }
        let generator = UINotificationFeedbackGenerator()
        generator.prepare()
        generator.notificationOccurred(.success)
    }

    private func playFocusReticleHaptic() {
        guard InteractionHaptics.vibrateEnabledFromSettings else { return }
        let generator = UIImpactFeedbackGenerator(style: .light)
        generator.prepare()
        generator.impactOccurred(intensity: 0.7)
    }

    private func animateReticle() {
        reticleOpacity = 1
        reticleScale = 1.18
        withAnimation(.easeOut(duration: 0.18)) {
            reticleScale = 1
        }
        withAnimation(.easeOut(duration: 0.35).delay(0.55)) {
            reticleOpacity = 0
        }
    }

    private func close() {
        guard !isClosing else { return }
        isClosing = true
        model.collapseControlDeck()
        Task {
            await model.closeLab()
            dismiss()
        }
    }
}

private struct HostViewControllerReader: UIViewControllerRepresentable {
    var onUpdate: (UIViewController) -> Void

    func makeUIViewController(context: Context) -> UIViewController {
        let controller = UIViewController()
        controller.view.isUserInteractionEnabled = false
        controller.view.backgroundColor = .clear
        return controller
    }

    func updateUIViewController(_ uiViewController: UIViewController, context: Context) {
        onUpdate(uiViewController)
    }
}
#endif
