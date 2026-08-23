import SwiftUI
import UIKit

private enum LoupeHintKind: Equatable {
    case positionThenLock
    case lockedDrag
}

// MARK: - Single source of truth for the open editor session

@MainActor
final class LoupeEditorSession: ObservableObject {
    @Published var loupes: [ProductLoupe]
    @Published var selectedID: UUID?

    let initialLayout: ProductLoupeLayout

    init(initialLayout: ProductLoupeLayout) {
        let capped = Array(initialLayout.loupes.prefix(ProductLoupe.maxCountPerImage))
        self.initialLayout = ProductLoupeLayout(loupes: capped)
        self.loupes = capped
        self.selectedID = capped.first?.id
    }

    var layout: ProductLoupeLayout { ProductLoupeLayout(loupes: loupes) }

    var isDirty: Bool { layout != initialLayout }

    var canAddMore: Bool { loupes.count < ProductLoupe.maxCountPerImage }

    var selected: ProductLoupe? {
        guard let selectedID else { return nil }
        return loupes.first(where: { $0.id == selectedID })
    }

    /// Property-scoped mutation — never rebuilds the loupe from defaults.
    func mutate(_ id: UUID, _ body: (inout ProductLoupe) -> Void) {
        guard let idx = loupes.firstIndex(where: { $0.id == id }) else { return }
        var item = loupes[idx]
        body(&item)
        item.clamp()
        loupes[idx] = item
    }

    func changeShape(id: UUID, to shape: ProductLoupeShape) {
        mutate(id) { $0.applyShape(shape) }
    }

    func toggleLock(id: UUID) {
        mutate(id) { $0.sourceLocked.toggle() }
        selectedID = id
    }

    func toggleConnector(id: UUID) {
        mutate(id) { $0.connectorVisible.toggle() }
    }

    func setMagnification(id: UUID, _ value: Double) {
        mutate(id) { $0.magnification = value }
    }

    func setRotation(id: UUID, _ degrees: Double) {
        mutate(id) { $0.rotationDegrees = ProductLoupe.normalizedRotation(degrees) }
    }

    func rotateClockwise90(id: UUID) {
        mutate(id) { $0.rotateClockwise90() }
    }

    func resetRotation(id: UUID) {
        mutate(id) { $0.resetRotation() }
    }

    func addLoupe(atNormalized point: CGPoint) -> UUID? {
        guard canAddMore else { return nil }
        let loupe = ProductLoupe(
            centerX: point.x,
            centerY: point.y,
            sourceLocked: false,
            connectorVisible: true,
            shape: .circle
        )
        loupes.append(loupe)
        selectedID = loupe.id
        return loupe.id
    }

    func duplicateSelected() -> UUID? {
        guard canAddMore,
              let id = selectedID,
              let source = loupes.first(where: { $0.id == id }) else { return nil }
        var copy = source
        copy.id = UUID()
        copy.centerX = min(1, source.centerX + 0.05)
        copy.centerY = min(1, source.centerY + 0.04)
        if !copy.sourceLocked {
            copy.sourceX = copy.centerX
            copy.sourceY = copy.centerY
        }
        copy.clamp()
        loupes.append(copy)
        selectedID = copy.id
        return copy.id
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        loupes.removeAll { $0.id == id }
        selectedID = loupes.last?.id
    }
}

// MARK: - Editor sheet

struct LoupeEditorSheet: View {
    let baseImage: UIImage
    let initialLayout: ProductLoupeLayout
    var onSave: (ProductLoupeLayout) -> Void
    var onDiscard: () -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var session: LoupeEditorSession
    @State private var liveBase: UIImage
    @State private var showUnsavedConfirm = false
    @State private var hint: LoupeHintKind?
    @State private var hintAutoDismissTask: Task<Void, Never>?

    init(
        baseImage: UIImage,
        initialLayout: ProductLoupeLayout,
        onSave: @escaping (ProductLoupeLayout) -> Void,
        onDiscard: @escaping () -> Void
    ) {
        self.baseImage = baseImage
        self.initialLayout = initialLayout
        self.onSave = onSave
        self.onDiscard = onDiscard
        // Prepare once up-front — no mid-edit bitmap swap (that caused visual jumps/resets).
        _liveBase = State(initialValue: LoupeEditorWorkingImage.prepare(from: baseImage))
        _session = StateObject(wrappedValue: LoupeEditorSession(initialLayout: initialLayout))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                canvas
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                bottomChrome
            }
            .background(DS.ColorToken.background.ignoresSafeArea())
            .navigationTitle("Loupe")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { requestCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { commitAndDismiss() }
                        .fontWeight(.semibold)
                }
            }
            .confirmationDialog(
                "Unsaved changes",
                isPresented: $showUnsavedConfirm,
                titleVisibility: .visible
            ) {
                Button("Keep Editing", role: .cancel) {}
                Button("Discard Changes", role: .destructive) {
                    LoupeRenderer.clearLiveTileCache()
                    onDiscard()
                    dismiss()
                }
            } message: {
                Text("You have loupe edits that haven’t been saved.")
            }
            .interactiveDismissDisabled(session.isDirty)
            .onDisappear {
                hintAutoDismissTask?.cancel()
                LoupeRenderer.clearLiveTileCache()
            }
        }
    }

    // MARK: - Canvas

    private var canvas: some View {
        GeometryReader { geo in
            let fit = aspectFitRect(imageSize: liveBase.size, in: geo.size)
            ZStack {
                DS.ColorToken.backgroundSecondary
                Image(uiImage: liveBase)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: fit.width, height: fit.height)
                    .position(x: fit.midX, y: fit.midY)
                    .overlay { emptyStateOverlay(fit: fit) }
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        handleCanvasTap(location, fit: fit)
                    }

                ForEach(session.loupes) { loupe in
                    if loupe.shouldDrawConnector {
                        LoupeConnectorLine(loupe: loupe, fit: fit)
                    }
                }

                ForEach(session.loupes) { loupe in
                    LoupeCanvasItem(
                        loupe: loupe,
                        isSelected: loupe.id == session.selectedID,
                        fit: fit,
                        baseImage: liveBase,
                        onSelect: { session.selectedID = loupe.id },
                        mutate: { session.mutate(loupe.id, $0) },
                        onToggleLock: { handleToggleLock(loupe.id) },
                        onMeaningfulInteraction: { dismissHintIfNeeded(forMeaningfulInteraction: true) },
                        onLockedDragBegan: {
                            if hint == .lockedDrag { dismissHint() }
                        }
                    )
                }

                if let hint, let loupe = session.selected {
                    LoupeOnboardingHint(kind: hint, loupe: loupe, fit: fit)
                        .transition(.opacity)
                        .zIndex(20)
                        .allowsHitTesting(false)
                }
            }
            .coordinateSpace(name: LoupeCanvasCoordinateSpace.name)
            // Direct manipulation must not fight implicit animations.
            .transaction { $0.animation = nil }
            .animation(.easeOut(duration: 0.18), value: hint)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Loupe canvas")
    }

    @ViewBuilder
    private func emptyStateOverlay(fit: CGRect) -> some View {
        if session.loupes.isEmpty {
            Text("Tap the image to add a loupe.")
                .font(DS.TypeScale.caption.weight(.medium))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .position(x: fit.midX, y: fit.maxY - 28)
        } else if !session.canAddMore {
            Text("Maximum \(ProductLoupe.maxCountPerImage) loupes")
                .font(DS.TypeScale.caption.weight(.medium))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(.ultraThinMaterial, in: Capsule())
                .position(x: fit.midX, y: fit.maxY - 28)
        }
    }

    // MARK: - Bottom chrome

    /// Comfortable inspector heights — chrome expands into canvas spare space.
    private static let emptyAddLoupeHeight: CGFloat = 50
    private static let inspectorControlHeight: CGFloat = 40
    private static let inspectorChipHeight: CGFloat = 36

    private var bottomChrome: some View {
        VStack(spacing: 12) {
            if let selected = session.selected, let id = session.selectedID {
                shapePicker(selected: selected, id: id)
                magnificationSection(selected: selected, id: id)
                rotationSection(selected: selected, id: id)

                HStack(spacing: 8) {
                    sourceLockChip(selected: selected, id: id)
                    connectorChip(selected: selected, id: id)
                }

                HStack(spacing: 8) {
                    loupeActionButton(
                        title: "Add Loupe",
                        systemImage: "plus.circle",
                        role: nil,
                        prominence: .primary,
                        isEnabled: session.canAddMore
                    ) {
                        addLoupe(atNormalized: CGPoint(x: 0.5, y: 0.5))
                    }
                    loupeActionButton(
                        title: "Duplicate",
                        systemImage: PSDesignIcons.duplicate,
                        role: nil,
                        prominence: .secondary,
                        isEnabled: session.canAddMore
                    ) {
                        if session.duplicateSelected() != nil {
                            InteractionHaptics.selection()
                            dismissHintIfNeeded(forMeaningfulInteraction: true)
                        } else {
                            InteractionHaptics.warning()
                        }
                    }
                    loupeActionButton(
                        title: "Delete",
                        systemImage: "trash",
                        role: .destructive,
                        prominence: .secondary
                    ) {
                        session.deleteSelected()
                        InteractionHaptics.warning()
                        dismissHint()
                    }
                }
            } else {
                Button {
                    addLoupe(atNormalized: CGPoint(x: 0.5, y: 0.5))
                } label: {
                    Label("Add Loupe", systemImage: "plus.circle")
                        .font(DS.TypeScale.bodyEmphasis)
                        .foregroundStyle(DS.ColorToken.onAccent)
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.emptyAddLoupeHeight)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.control, style: .continuous)
                                .fill(DS.ColorToken.primaryButtonFill)
                        )
                }
                .buttonStyle(.plain)
                .disabled(!session.canAddMore)
                .accessibilityLabel("Add Loupe")
            }
        }
        .padding(.horizontal, DS.Space.screenHorizontal)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background {
            DS.ColorToken.backgroundSecondary
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(DS.ColorToken.separator)
                        .frame(height: 1 / UIScreen.main.scale)
                }
                .ignoresSafeArea(edges: .bottom)
        }
    }

    private func magnificationSection(selected: ProductLoupe, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Magnification")
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                Spacer()
                Text(String(format: "%.1f×", selected.magnification))
                    .font(DS.TypeScale.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(DS.ColorToken.label)
                    .accessibilityLabel("Magnification \(String(format: "%.1f", selected.magnification)) times")
            }
            Slider(
                value: Binding(
                    get: { session.selected?.magnification ?? selected.magnification },
                    set: { session.setMagnification(id: id, $0) }
                ),
                in: ProductLoupe.minMagnification...ProductLoupe.maxMagnification
            )
            .tint(DS.ColorToken.accent)
            .accessibilityLabel("Magnification")
        }
    }

    private func rotationSection(selected: ProductLoupe, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Rotation")
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .foregroundStyle(DS.ColorToken.secondaryLabel)
                Spacer()
                Text("\(Int(selected.rotationDegrees.rounded()))°")
                    .font(DS.TypeScale.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(DS.ColorToken.label)
                    .accessibilityLabel("Loupe rotation, \(Int(selected.rotationDegrees.rounded())) degrees")
            }

            HStack(spacing: 8) {
                compactInspectorButton(
                    title: "Rotate 90°",
                    systemImage: "rotate.right",
                    isEnabled: true,
                    expands: true
                ) {
                    session.rotateClockwise90(id: id)
                    dismissHintIfNeeded(forMeaningfulInteraction: true)
                    InteractionHaptics.selection()
                }
                .accessibilityLabel("Rotate Loupe 90 degrees clockwise")

                compactInspectorButton(
                    title: "Reset",
                    systemImage: "arrow.counterclockwise",
                    isEnabled: abs(selected.rotationDegrees) >= 0.01,
                    expands: true
                ) {
                    session.resetRotation(id: id)
                    dismissHintIfNeeded(forMeaningfulInteraction: true)
                    InteractionHaptics.selection()
                }
                .accessibilityLabel("Reset Loupe rotation")
            }

            Slider(
                value: Binding(
                    get: { session.selected?.rotationDegrees ?? selected.rotationDegrees },
                    set: { session.setRotation(id: id, $0) }
                ),
                in: ProductLoupe.minRotationDegrees...ProductLoupe.maxRotationDegrees
            )
            .tint(DS.ColorToken.accent)
            .accessibilityLabel("Loupe rotation")
            .accessibilityValue("\(Int(selected.rotationDegrees.rounded())) degrees")
        }
    }

    private func shapePicker(selected: ProductLoupe, id: UUID) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Shape")
                .font(DS.TypeScale.caption.weight(.semibold))
                .foregroundStyle(DS.ColorToken.secondaryLabel)
            HStack(spacing: 8) {
                ForEach(ProductLoupeShape.allCases, id: \.self) { shape in
                    let isOn = selected.shape == shape
                    Button {
                        session.changeShape(id: id, to: shape)
                        dismissHintIfNeeded(forMeaningfulInteraction: true)
                        InteractionHaptics.selection()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: shape.systemImage)
                                .font(.system(size: 13, weight: .semibold))
                            Text(shape.title)
                                .font(DS.TypeScale.caption.weight(.semibold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: Self.inspectorChipHeight)
                        .background(
                            RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                                .fill(isOn ? DS.ColorToken.accent.opacity(0.18) : DS.ColorToken.backgroundTertiary)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                                .strokeBorder(
                                    isOn ? DS.ColorToken.accent : DS.ColorToken.separator.opacity(0.7),
                                    lineWidth: isOn ? 1.5 : 1
                                )
                        )
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isOn ? DS.ColorToken.accent : DS.ColorToken.label)
                    .accessibilityLabel(shape.title)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
    }

    private func sourceLockChip(selected: ProductLoupe, id: UUID) -> some View {
        let locked = selected.sourceLocked
        return Button {
            handleToggleLock(id)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: locked ? "lock.fill" : "lock.open")
                    .font(.system(size: 13, weight: .semibold))
                Text(locked ? "Locked" : "Set Detail")
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(locked ? DS.ColorToken.accent : DS.ColorToken.label)
            .frame(maxWidth: .infinity)
            .frame(height: Self.inspectorControlHeight)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .fill(locked ? DS.ColorToken.accent.opacity(0.16) : DS.ColorToken.backgroundTertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .strokeBorder(
                        locked ? DS.ColorToken.accent.opacity(0.55) : DS.ColorToken.separator.opacity(0.7),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(locked ? "Unlock Loupe Source" : "Lock Loupe Source")
    }

    private func connectorChip(selected: ProductLoupe, id: UUID) -> some View {
        let on = selected.connectorVisible
        return Button {
            session.toggleConnector(id: id)
            dismissHintIfNeeded(forMeaningfulInteraction: true)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "line.diagonal")
                    .font(.system(size: 13, weight: .semibold))
                    .opacity(on ? 1 : 0.35)
                Text(on ? "Connector On" : "Connector Off")
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(on ? DS.ColorToken.label : DS.ColorToken.secondaryLabel)
            .frame(maxWidth: .infinity)
            .frame(height: Self.inspectorControlHeight)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .fill(DS.ColorToken.backgroundTertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .strokeBorder(DS.ColorToken.separator.opacity(0.7), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "Connector On" : "Connector Off")
    }

    private enum LoupeActionProminence {
        case primary
        case secondary
    }

    private func compactInspectorButton(
        title: String,
        systemImage: String,
        isEnabled: Bool,
        expands: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isEnabled ? DS.ColorToken.label : DS.ColorToken.tertiaryLabel)
            .frame(maxWidth: expands ? .infinity : nil)
            .padding(.horizontal, expands ? 0 : 10)
            .frame(height: Self.inspectorChipHeight)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    .fill(DS.ColorToken.backgroundTertiary)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.chip, style: .continuous)
                    .strokeBorder(DS.ColorToken.separator.opacity(0.7), lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    private func loupeActionButton(
        title: String,
        systemImage: String,
        role: ButtonRole?,
        prominence: LoupeActionProminence,
        isEnabled: Bool = true,
        action: @escaping () -> Void
    ) -> some View {
        let isPrimary = prominence == .primary
        let foreground: Color = {
            if role == .destructive { return DS.ColorToken.error }
            if isPrimary { return DS.ColorToken.onAccent }
            return DS.ColorToken.label
        }()
        let fill: Color = {
            if isPrimary { return DS.ColorToken.primaryButtonFill }
            return DS.ColorToken.backgroundTertiary
        }()

        return Button(role: role, action: action) {
            HStack(spacing: 5) {
                Image(systemName: systemImage)
                    .font(.system(size: 13, weight: .semibold))
                Text(title)
                    .font(DS.TypeScale.caption.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(foreground)
            .frame(maxWidth: .infinity)
            .frame(height: Self.inspectorControlHeight)
            .background(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .fill(fill)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DS.Radius.compactControl, style: .continuous)
                    .strokeBorder(
                        isPrimary ? Color.clear : DS.ColorToken.separator.opacity(0.7),
                        lineWidth: 1
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
        .accessibilityLabel(title)
    }

    // MARK: - Actions

    private func handleToggleLock(_ id: UUID) {
        session.toggleLock(id: id)
        InteractionHaptics.selection()
        let locked = session.loupes.first(where: { $0.id == id })?.sourceLocked == true
        if locked {
            if !LoupeOnboardingPreference.hasSeenLockHint {
                showHint(.lockedDrag, autoDismissSeconds: 2.6)
            } else {
                dismissHint()
            }
        } else {
            dismissHintIfNeeded(forMeaningfulInteraction: true)
        }
    }

    private func handleCanvasTap(_ location: CGPoint, fit: CGRect) {
        guard fit.contains(location) else { return }
        if let hit = loupeHitTest(location, fit: fit) {
            session.selectedID = hit
            dismissHintIfNeeded(forMeaningfulInteraction: true)
            return
        }
        dismissHint()
        let nx = (location.x - fit.minX) / fit.width
        let ny = (location.y - fit.minY) / fit.height
        addLoupe(atNormalized: CGPoint(x: nx, y: ny))
    }

    private func loupeHitTest(_ location: CGPoint, fit: CGRect) -> UUID? {
        for loupe in session.loupes.reversed() {
            let rect = LoupeGeometry.displayRect(for: loupe, in: fit)
            let bounds = LoupeGeometry.axisAlignedBounds(for: loupe, displayRect: rect).insetBy(dx: -8, dy: -8)
            if bounds.contains(location) { return loupe.id }
        }
        return nil
    }

    private func addLoupe(atNormalized point: CGPoint) {
        guard session.addLoupe(atNormalized: point) != nil else {
            InteractionHaptics.warning()
            return
        }
        InteractionHaptics.selection()
        if !LoupeOnboardingPreference.hasSeenLockHint {
            showHint(.positionThenLock, autoDismissSeconds: 3.6)
        }
    }

    private func requestCancel() {
        if session.isDirty {
            showUnsavedConfirm = true
        } else {
            LoupeRenderer.clearLiveTileCache()
            onDiscard()
            dismiss()
        }
    }

    private func commitAndDismiss() {
        LoupeRenderer.clearLiveTileCache()
        onSave(session.layout)
        dismiss()
    }

    private func showHint(_ kind: LoupeHintKind, autoDismissSeconds: Double) {
        hintAutoDismissTask?.cancel()
        hint = kind
        hintAutoDismissTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(autoDismissSeconds * 1_000_000_000))
            guard !Task.isCancelled else { return }
            if hint == kind {
                if kind == .lockedDrag {
                    LoupeOnboardingPreference.hasSeenLockHint = true
                }
                hint = nil
            }
        }
    }

    private func dismissHint() {
        hintAutoDismissTask?.cancel()
        hint = nil
    }

    private func dismissHintIfNeeded(forMeaningfulInteraction: Bool) {
        guard forMeaningfulInteraction, hint != nil else { return }
        if hint == .lockedDrag {
            LoupeOnboardingPreference.hasSeenLockHint = true
        }
        dismissHint()
    }
}

// MARK: - Onboarding hint

private struct LoupeOnboardingHint: View {
    let kind: LoupeHintKind
    let loupe: ProductLoupe
    let fit: CGRect

    private var text: String {
        switch kind {
        case .positionThenLock:
            return "Position the detail, then lock it to move the loupe anywhere."
        case .lockedDrag:
            return "Locked — drag the loupe anywhere."
        }
    }

    private var anchor: CGPoint {
        let rect = LoupeGeometry.displayRect(for: loupe, in: fit)
        let aboveY = rect.minY - 28
        let y = aboveY < fit.minY + 24 ? rect.maxY + 28 : aboveY
        let x = min(max(rect.midX, fit.minX + 90), fit.maxX - 90)
        return CGPoint(x: x, y: y)
    }

    var body: some View {
        Text(text)
            .font(DS.TypeScale.caption.weight(.medium))
            .foregroundStyle(DS.ColorToken.label)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 240)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DS.ColorToken.separator.opacity(0.55), lineWidth: 1)
            )
            .position(anchor)
            .accessibilityLabel(text)
    }
}

// MARK: - Connector (derived geometry only)

private struct LoupeConnectorLine: View {
    let loupe: ProductLoupe
    let fit: CGRect

    var body: some View {
        let rect = LoupeGeometry.displayRect(for: loupe, in: fit)
        let source = LoupeGeometry.imagePoint(
            normalizedX: loupe.sourceX,
            normalizedY: loupe.sourceY,
            in: fit
        )
        let edge = LoupeGeometry.edgePoint(for: loupe, displayRect: rect, toward: source)

        Path { path in
            path.move(to: source)
            path.addLine(to: edge)
        }
        .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1.25, lineCap: .round))
        .overlay {
            Path { path in
                path.move(to: source)
                path.addLine(to: edge)
            }
            .stroke(Color.black.opacity(0.2), style: StrokeStyle(lineWidth: 0.6, lineCap: .round))
        }
        .allowsHitTesting(false)
    }
}

// MARK: - Adaptive external move handle

private enum LoupeCanvasCoordinateSpace {
    static let name = "loupeCanvas"
}

private enum LoupeMoveHandleSide: CaseIterable, Equatable {
    case top, right, bottom, left

    var opposite: LoupeMoveHandleSide {
        switch self {
        case .top: return .bottom
        case .bottom: return .top
        case .left: return .right
        case .right: return .left
        }
    }
}

private enum LoupeMoveHandlePlacement {
    static let handleVisualRadius: CGFloat = 15
    static let hitRadius: CGFloat = 22
    /// Distance from loupe outer edge to handle center.
    static let edgeOffset: CGFloat = 12
    /// Keep this much clearance inside the canvas.
    static let canvasInset: CGFloat = 8
    /// Don't switch sides until current side has less than this clearance.
    static let hysteresisClearance: CGFloat = 28
    /// Collision padding against other chrome.
    static let collisionPad: CGFloat = 6

    struct Context {
        let loupeRect: CGRect
        let canvasBounds: CGRect
        let occupiedRects: [CGRect]
        let preferred: LoupeMoveHandleSide?
        let freezeSide: Bool
    }

    static func side(for context: Context) -> LoupeMoveHandleSide {
        if context.freezeSide, let preferred = context.preferred,
           isUsable(preferred, context: context, requireHysteresis: false) {
            return preferred
        }
        if let preferred = context.preferred,
           isUsable(preferred, context: context, requireHysteresis: true) {
            return preferred
        }

        let ranked = LoupeMoveHandleSide.allCases
            .map { side -> (LoupeMoveHandleSide, CGFloat) in
                (side, score(side, context: context))
            }
            .filter { $0.1 > -5000 }
            .sorted { $0.1 > $1.1 }

        return ranked.first?.0 ?? context.preferred ?? .top
    }

    static func position(side: LoupeMoveHandleSide, loupeRect: CGRect) -> CGPoint {
        let gap = edgeOffset + handleVisualRadius
        switch side {
        case .top:
            return CGPoint(x: loupeRect.midX, y: loupeRect.minY - gap)
        case .bottom:
            return CGPoint(x: loupeRect.midX, y: loupeRect.maxY + gap)
        case .left:
            return CGPoint(x: loupeRect.minX - gap, y: loupeRect.midY)
        case .right:
            return CGPoint(x: loupeRect.maxX + gap, y: loupeRect.midY)
        }
    }

    static func handleRect(side: LoupeMoveHandleSide, loupeRect: CGRect) -> CGRect {
        let center = position(side: side, loupeRect: loupeRect)
        let r = hitRadius
        return CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
    }

    private static func isUsable(
        _ side: LoupeMoveHandleSide,
        context: Context,
        requireHysteresis: Bool
    ) -> Bool {
        let needed = requireHysteresis ? hysteresisClearance : (hitRadius + canvasInset)
        guard clearance(side, loupeRect: context.loupeRect, canvas: context.canvasBounds) >= needed else {
            return false
        }
        let rect = handleRect(side: side, loupeRect: context.loupeRect)
        guard context.canvasBounds.insetBy(dx: canvasInset, dy: canvasInset).contains(rect) else {
            return false
        }
        return !collides(rect, with: context.occupiedRects)
    }

    private static func score(_ side: LoupeMoveHandleSide, context: Context) -> CGFloat {
        let rect = handleRect(side: side, loupeRect: context.loupeRect)
        let paddedCanvas = context.canvasBounds.insetBy(dx: canvasInset, dy: canvasInset)
        guard paddedCanvas.intersects(rect) else { return -10_000 }
        // Prefer fully inside.
        if !paddedCanvas.contains(rect) { return -8_000 }
        if collides(rect, with: context.occupiedRects) { return -9_000 }

        let clear = clearance(side, loupeRect: context.loupeRect, canvas: context.canvasBounds)
        // Prefer sides with more room; slight bias to bottom then top then left then right.
        let bias: CGFloat
        switch side {
        case .bottom: bias = 12
        case .top: bias = 8
        case .left: bias = 4
        case .right: bias = 0
        }
        return clear + bias
    }

    private static func clearance(
        _ side: LoupeMoveHandleSide,
        loupeRect: CGRect,
        canvas: CGRect
    ) -> CGFloat {
        let gap = edgeOffset + handleVisualRadius
        switch side {
        case .top: return loupeRect.minY - gap - canvas.minY
        case .bottom: return canvas.maxY - (loupeRect.maxY + gap)
        case .left: return loupeRect.minX - gap - canvas.minX
        case .right: return canvas.maxX - (loupeRect.maxX + gap)
        }
    }

    private static func collides(_ handle: CGRect, with occupied: [CGRect]) -> Bool {
        let inflated = handle.insetBy(dx: -collisionPad, dy: -collisionPad)
        return occupied.contains { $0.intersects(inflated) }
    }
}

// MARK: - Canvas item

private struct LoupeCanvasItem: View {
    let loupe: ProductLoupe
    let isSelected: Bool
    let fit: CGRect
    let baseImage: UIImage
    let onSelect: () -> Void
    /// Mutate only the intended fields of this loupe in the session.
    let mutate: ((inout ProductLoupe) -> Void) -> Void
    let onToggleLock: () -> Void
    let onMeaningfulInteraction: () -> Void
    let onLockedDragBegan: () -> Void

    /// Shared Loupe-move origin for body drag AND move-handle drag (identical semantics).
    @State private var loupeMoveOrigin: (centerX: Double, centerY: Double)?
    @State private var sourceOrigin: (x: Double, y: Double)?
    @State private var widthOrigin: Double?
    @State private var heightOrigin: Double?
    @State private var uniformOrigin: Double?
    @State private var moveHandleSide: LoupeMoveHandleSide = .bottom
    @State private var isDraggingLoupeMove = false

    private var displaySize: CGSize { LoupeGeometry.displaySize(for: loupe, in: fit) }
    private var displayRect: CGRect { LoupeGeometry.displayRect(for: loupe, in: fit) }
    /// Axis-aligned chrome frame after rotation (move handle / lock placement).
    private var chromeBounds: CGRect {
        LoupeGeometry.axisAlignedBounds(for: loupe, displayRect: displayRect)
    }
    private var displayCenter: CGPoint {
        LoupeGeometry.imagePoint(normalizedX: loupe.centerX, normalizedY: loupe.centerY, in: fit)
    }
    private var sourcePoint: CGPoint {
        LoupeGeometry.imagePoint(normalizedX: loupe.sourceX, normalizedY: loupe.sourceY, in: fit)
    }
    private var minEdge: CGFloat { min(fit.width, fit.height) }

    private var lockPosition: CGPoint {
        CGPoint(x: chromeBounds.midX, y: chromeBounds.minY - 22)
    }

    private var occupiedControlRects: [CGRect] {
        var rects: [CGRect] = []
        // Lock button
        rects.append(CGRect(x: lockPosition.x - 22, y: lockPosition.y - 22, width: 44, height: 44))
        // Source marker
        rects.append(CGRect(x: sourcePoint.x - 22, y: sourcePoint.y - 22, width: 44, height: 44))
        // Approximate rotated resize handle footprints via chrome AABB edges.
        switch loupe.shape {
        case .circle:
            rects.append(CGRect(x: chromeBounds.maxX - 24, y: chromeBounds.maxY - 24, width: 44, height: 44))
        case .roundedRectangle, .capsule:
            rects.append(CGRect(x: chromeBounds.maxX - 22, y: chromeBounds.midY - 22, width: 44, height: 44))
            rects.append(CGRect(x: chromeBounds.midX - 22, y: chromeBounds.maxY - 22, width: 44, height: 44))
        }
        return rects
    }

    private var moveHandlePosition: CGPoint {
        // Place relative to rotated AABB so the handle stays accessible after rotation.
        LoupeMoveHandlePlacement.position(side: moveHandleSide, loupeRect: chromeBounds)
    }

    @State private var rotationGestureStart: Double?

    var body: some View {
        ZStack {
            // Rotated visual unit: callout + outline + resize handles.
            ZStack {
                LoupeLivePreview(baseImage: baseImage, loupe: loupe, displaySize: displaySize)
                    .frame(width: displaySize.width, height: displaySize.height)
                    .overlay { selectionOutline }
                    .shadow(color: .black.opacity(0.22), radius: 5, y: 2)

                if isSelected {
                    switch loupe.shape {
                    case .circle:
                        uniformResizeHandle
                    case .roundedRectangle, .capsule:
                        widthResizeHandle
                        heightResizeHandle
                    }
                }
            }
            .frame(width: displaySize.width, height: displaySize.height)
            .rotationEffect(.degrees(loupe.rotationDegrees))
            .position(displayCenter)
            .gesture(loupeMoveGesture(minimumDistance: 2))
            .modifier(LoupeTwoFingerRotationIfSelected(
                isSelected: isSelected,
                currentRotation: loupe.rotationDegrees,
                start: $rotationGestureStart,
                onChanged: { degrees in
                    mutate { $0.rotationDegrees = ProductLoupe.normalizedRotation(degrees) }
                },
                onEnded: {
                    rotationGestureStart = nil
                    onMeaningfulInteraction()
                    reevaluateMoveHandleSide(animated: true)
                }
            ))
            .onTapGesture(perform: onSelect)
            .accessibilityLabel(accessibilityLoupeLabel)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityHint(loupe.sourceLocked ? "Drag to move callout" : "Drag to set magnified detail")

            if isSelected {
                sourceMarker
                lockButton
                    .position(lockPosition)
                moveHandle
                    .position(moveHandlePosition)
            }
        }
        .transaction { $0.animation = nil }
        .onAppear { reevaluateMoveHandleSide(animated: false) }
        .onChange(of: loupe.id) { _, _ in reevaluateMoveHandleSide(animated: false) }
        .onChange(of: isSelected) { _, selected in
            if selected { reevaluateMoveHandleSide(animated: false) }
        }
        .onChange(of: loupe.shape) { _, _ in reevaluateMoveHandleSide(animated: true) }
        .onChange(of: loupe.rotationDegrees) { _, _ in
            if !isDraggingLoupeMove { reevaluateMoveHandleSide(animated: false) }
        }
        .onChange(of: loupe.widthNorm) { _, _ in
            if !isDraggingLoupeMove { reevaluateMoveHandleSide(animated: false) }
        }
        .onChange(of: loupe.heightNorm) { _, _ in
            if !isDraggingLoupeMove { reevaluateMoveHandleSide(animated: false) }
        }
        .onChange(of: fit) { _, _ in reevaluateMoveHandleSide(animated: false) }
    }

    private func reevaluateMoveHandleSide(animated: Bool) {
        guard !isDraggingLoupeMove else { return }
        let next = LoupeMoveHandlePlacement.side(
            for: .init(
                loupeRect: chromeBounds,
                canvasBounds: fit,
                occupiedRects: occupiedControlRects,
                preferred: moveHandleSide,
                freezeSide: false
            )
        )
        guard next != moveHandleSide else { return }
        if animated {
            withAnimation(.easeInOut(duration: 0.18)) {
                moveHandleSide = next
            }
        } else {
            moveHandleSide = next
        }
    }

    @ViewBuilder
    private var selectionOutline: some View {
        if isSelected {
            let stroke = DS.ColorToken.accent.opacity(0.85)
            Group {
                switch loupe.shape {
                case .circle:
                    Circle().stroke(stroke, lineWidth: 1.25)
                case .roundedRectangle:
                    RoundedRectangle(
                        cornerRadius: LoupeGeometry.cornerRadius(for: loupe, size: displaySize),
                        style: .continuous
                    )
                    .stroke(stroke, lineWidth: 1.25)
                case .capsule:
                    Capsule(style: .continuous).stroke(stroke, lineWidth: 1.25)
                }
            }
            .frame(width: displaySize.width + 4, height: displaySize.height + 4)
            .allowsHitTesting(false)
        }
    }

    private var accessibilityLoupeLabel: String {
        if isSelected {
            return loupe.sourceLocked
                ? "Selected \(loupe.shape.title) loupe, source locked"
                : "Selected \(loupe.shape.title) loupe, set detail"
        }
        return "\(loupe.shape.title) loupe"
    }

    private var moveHandle: some View {
        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(DS.ColorToken.label)
            .frame(width: 30, height: 30)
            .background(.ultraThinMaterial, in: Circle())
            .overlay(Circle().strokeBorder(DS.ColorToken.separator.opacity(0.75), lineWidth: 1))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
            .highPriorityGesture(loupeMoveGesture(minimumDistance: 1))
            .accessibilityLabel("Move Loupe")
            .accessibilityHint(
                loupe.sourceLocked
                    ? "Drag to move the loupe while keeping the detail fixed."
                    : "Drag to reposition the magnified callout."
            )
    }

    private var sourceMarker: some View {
        ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(0.9), lineWidth: 1.5)
                .frame(width: 12, height: 12)
            Circle()
                .fill(DS.ColorToken.accent.opacity(loupe.sourceLocked ? 0.85 : 1))
                .frame(width: 6, height: 6)
        }
        .frame(width: 44, height: 44)
        .contentShape(Circle())
        .position(sourcePoint)
        .highPriorityGesture(sourceDragGesture)
        .accessibilityLabel(loupe.sourceLocked ? "Magnified source point" : "Source point, drag to set detail")
    }

    private var lockButton: some View {
        Button(action: onToggleLock) {
            Image(systemName: loupe.sourceLocked ? "lock.fill" : "lock.open")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(DS.ColorToken.label)
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().strokeBorder(DS.ColorToken.separator.opacity(0.7), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .frame(width: 44, height: 44)
        .contentShape(Circle())
        .accessibilityLabel(loupe.sourceLocked ? "Unlock Loupe Source" : "Lock Loupe Source")
    }

    private var uniformResizeHandle: some View {
        resizeKnob
            .position(x: displaySize.width - 2, y: displaySize.height - 2)
            .highPriorityGesture(uniformResizeGesture)
            .accessibilityLabel("Resize loupe")
    }

    private var widthResizeHandle: some View {
        resizeKnob
            .position(x: displaySize.width, y: displaySize.height / 2)
            .highPriorityGesture(widthResizeGesture)
            .accessibilityLabel("Resize loupe width")
    }

    private var heightResizeHandle: some View {
        resizeKnob
            .position(x: displaySize.width / 2, y: displaySize.height)
            .highPriorityGesture(heightResizeGesture)
            .accessibilityLabel("Resize loupe height")
    }

    private var resizeKnob: some View {
        Circle()
            .fill(DS.ColorToken.accent)
            .frame(width: 14, height: 14)
            .overlay(Circle().strokeBorder(Color.white, lineWidth: 2))
            .frame(width: 44, height: 44)
            .contentShape(Circle())
    }

    // MARK: Shared Loupe movement (body drag == handle drag)

    /// Begin / update / end — both body and move-handle gestures call these.
    private func beginLoupeMove() {
        guard loupeMoveOrigin == nil else { return }
        loupeMoveOrigin = (loupe.centerX, loupe.centerY)
        isDraggingLoupeMove = true
        onSelect()
        if loupe.sourceLocked {
            onLockedDragBegan()
            if !LoupeOnboardingPreference.hasSeenLockHint {
                LoupeOnboardingPreference.hasSeenLockHint = true
            }
        } else {
            onMeaningfulInteraction()
        }
    }

    private func updateLoupeMove(translation: CGSize) {
        guard let origin = loupeMoveOrigin else { return }
        // Same canvas mapping for body and handle — translation is in loupeCanvas points.
        let dx = Double(translation.width / fit.width)
        let dy = Double(translation.height / fit.height)
        mutate { item in
            item.centerX = origin.centerX + dx
            item.centerY = origin.centerY + dy
            // Unlocked: source follows display (Set Detail). Locked: source stays fixed.
            if !item.sourceLocked {
                item.sourceX = item.centerX
                item.sourceY = item.centerY
            }
        }
    }

    private func endLoupeMove() {
        loupeMoveOrigin = nil
        isDraggingLoupeMove = false
        reevaluateMoveHandleSide(animated: true)
    }

    /// Identical movement controller used by Loupe body and external move handle.
    private func loupeMoveGesture(minimumDistance: CGFloat) -> some Gesture {
        DragGesture(
            minimumDistance: minimumDistance,
            coordinateSpace: .named(LoupeCanvasCoordinateSpace.name)
        )
        .onChanged { value in
            beginLoupeMove()
            updateLoupeMove(translation: value.translation)
        }
        .onEnded { _ in
            endLoupeMove()
        }
    }

    private var sourceDragGesture: some Gesture {
        DragGesture(
            minimumDistance: 1,
            coordinateSpace: .named(LoupeCanvasCoordinateSpace.name)
        )
        .onChanged { value in
            guard !loupe.sourceLocked else { return }
            if sourceOrigin == nil {
                sourceOrigin = (loupe.sourceX, loupe.sourceY)
                onSelect()
                onMeaningfulInteraction()
            }
            guard let origin = sourceOrigin else { return }
            let dx = Double(value.translation.width / fit.width)
            let dy = Double(value.translation.height / fit.height)
            mutate { item in
                item.sourceX = origin.x + dx
                item.sourceY = origin.y + dy
                // Unlocked: display follows source by design.
                item.centerX = item.sourceX
                item.centerY = item.sourceY
            }
        }
        .onEnded { _ in
            sourceOrigin = nil
            reevaluateMoveHandleSide(animated: true)
        }
    }

    /// Map canvas drag translation into the loupe's local (unrotated) axes.
    private func localResizeDelta(from translation: CGSize) -> (width: Double, height: Double) {
        let radians = LoupeGeometry.rotationRadians(for: loupe)
        let cosA = Double(cos(radians))
        let sinA = Double(sin(radians))
        let tx = Double(translation.width)
        let ty = Double(translation.height)
        // Inverse-rotate screen delta into loupe-local space.
        let localX = tx * cosA + ty * sinA
        let localY = -tx * sinA + ty * cosA
        return (localX / Double(minEdge), localY / Double(minEdge))
    }

    private var widthResizeGesture: some Gesture {
        DragGesture(
            minimumDistance: 1,
            coordinateSpace: .named(LoupeCanvasCoordinateSpace.name)
        )
        .onChanged { value in
            if widthOrigin == nil {
                widthOrigin = loupe.widthNorm
                onSelect()
                onMeaningfulInteraction()
            }
            guard let origin = widthOrigin else { return }
            let dw = localResizeDelta(from: value.translation).width
            mutate { item in
                item.widthNorm = origin + dw
            }
        }
        .onEnded { _ in
            widthOrigin = nil
            reevaluateMoveHandleSide(animated: true)
        }
    }

    private var heightResizeGesture: some Gesture {
        DragGesture(
            minimumDistance: 1,
            coordinateSpace: .named(LoupeCanvasCoordinateSpace.name)
        )
        .onChanged { value in
            if heightOrigin == nil {
                heightOrigin = loupe.heightNorm
                onSelect()
                onMeaningfulInteraction()
            }
            guard let origin = heightOrigin else { return }
            let dh = localResizeDelta(from: value.translation).height
            mutate { item in
                item.heightNorm = origin + dh
            }
        }
        .onEnded { _ in
            heightOrigin = nil
            reevaluateMoveHandleSide(animated: true)
        }
    }

    private var uniformResizeGesture: some Gesture {
        DragGesture(
            minimumDistance: 1,
            coordinateSpace: .named(LoupeCanvasCoordinateSpace.name)
        )
        .onChanged { value in
            if uniformOrigin == nil {
                uniformOrigin = loupe.widthNorm
                onSelect()
                onMeaningfulInteraction()
            }
            guard let origin = uniformOrigin else { return }
            let local = localResizeDelta(from: value.translation)
            let delta = (local.width + local.height) / 2
            let side = origin + delta
            mutate { item in
                item.widthNorm = side
                item.heightNorm = side
            }
        }
        .onEnded { _ in
            uniformOrigin = nil
            reevaluateMoveHandleSide(animated: true)
        }
    }
}

private struct LoupeTwoFingerRotationIfSelected: ViewModifier {
    let isSelected: Bool
    let currentRotation: Double
    @Binding var start: Double?
    let onChanged: (Double) -> Void
    let onEnded: () -> Void

    @ViewBuilder
    func body(content: Content) -> some View {
        if isSelected {
            content.simultaneousGesture(
                RotationGesture()
                    .onChanged { angle in
                        if start == nil {
                            start = currentRotation
                        }
                        guard let origin = start else { return }
                        onChanged(origin + angle.degrees)
                    }
                    .onEnded { _ in
                        onEnded()
                    }
            )
        } else {
            content
        }
    }
}

/// Live loupe tile — uses cached canonical raster; move does not rebuild.
private struct LoupeLivePreview: View {
    let baseImage: UIImage
    let loupe: ProductLoupe
    let displaySize: CGSize

    var body: some View {
        Image(uiImage: LoupeRenderer.cachedCallout(base: baseImage, loupe: loupe, displaySize: displaySize))
            .resizable()
            .interpolation(.high)
    }
}

private func aspectFitRect(imageSize: CGSize, in container: CGSize) -> CGRect {
    guard imageSize.width > 1, imageSize.height > 1, container.width > 1, container.height > 1 else {
        return CGRect(origin: .zero, size: container)
    }
    let scale = min(container.width / imageSize.width, container.height / imageSize.height)
    let w = imageSize.width * scale
    let h = imageSize.height * scale
    return CGRect(
        x: (container.width - w) / 2,
        y: (container.height - h) / 2,
        width: w,
        height: h
    )
}
