#if DEBUG
import SwiftUI
import UIKit

struct ProductCameraFusionCompareView: View {
    let state: ProductCameraFusionCompareState
    @State private var pane: Pane = .bestSingle
    @State private var showOverlay = false
    @State private var showSubjectMask = false
    @State private var zoom: CGFloat = 1
    @Environment(\.dismiss) private var dismiss

    enum Pane: String, Hashable {
        case bestSingle
        case candidate
        case planeMap
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Compare", selection: $pane) {
                    Text("Best Single").tag(Pane.bestSingle)
                    Text(state.candidatePaneTitle).tag(Pane.candidate)
                    Text("Plane Map").tag(Pane.planeMap)
                }
                .pickerStyle(.segmented)
                .disabled(state.candidate == nil && pane == .candidate)

                Text(statusLine)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ZStack {
                    image(for: pane)
                    if showOverlay, let overlay = state.planeMap, pane != .planeMap {
                        Image(uiImage: overlay)
                            .resizable()
                            .scaledToFit()
                            .opacity(0.45)
                    }
                    if showSubjectMask, let mask = state.subjectMask, pane != .planeMap {
                        Image(uiImage: mask)
                            .resizable()
                            .scaledToFit()
                            .opacity(0.35)
                            .blendMode(.screen)
                    }
                }
                .scaleEffect(zoom)
                .gesture(
                    MagnificationGesture().onChanged { value in
                        zoom = min(6, max(1, value))
                    }
                )
                .onTapGesture(count: 2) {
                    zoom = zoom > 1 ? 1 : 4
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color.black)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityLabel("1:1 fusion inspection")

                Toggle("Plane overlay", isOn: $showOverlay)
                    .disabled(state.planeMap == nil)
                if state.subjectMask != nil {
                    Toggle("Subject mask overlay", isOn: $showSubjectMask)
                }
                if !state.candidateAccepted {
                    Text("Best Single is the result of record. The fusion candidate is diagnostic only.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .navigationTitle("Fusion compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .onAppear {
                pane = state.candidateAccepted ? .candidate : .bestSingle
            }
        }
    }

    private var statusLine: String {
        if let reason = state.fallbackReason, !reason.isEmpty {
            return "\(state.candidatePaneTitle): \(reason)"
        }
        return state.candidatePaneTitle
    }

    @ViewBuilder
    private func image(for pane: Pane) -> some View {
        let ui: UIImage? = {
            switch pane {
            case .bestSingle: return state.bestSingle
            case .candidate: return state.candidate
            case .planeMap: return state.planeMap
            }
        }()
        if let ui {
            Image(uiImage: ui)
                .resizable()
                .scaledToFit()
        } else {
            Text(pane == .candidate ? "No fusion candidate" : "No image")
                .foregroundStyle(.secondary)
        }
    }
}
#endif
