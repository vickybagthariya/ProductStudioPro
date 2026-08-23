#if DEBUG
import SwiftUI

/// Compact DEBUG workflow: Capture Quality Compare A/B/C + sharpness calibration labels.
struct CaptureQualityCompareView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var packs: [CaptureForensics.Pack] = []
    @State private var records: [UUID: CaptureSharpnessCalibration.Record] = [:]
    @State private var inspectedStage: InspectedStage?

    private struct InspectedStage: Identifiable {
        let id = UUID()
        let title: String
        let image: UIImage
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Mark captures Sharp or Soft after physical-device testing. Labels are DEBUG-only and do not affect Queue status.")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if packs.isEmpty {
                        ContentUnavailableView(
                            "No capture bundles",
                            systemImage: "camera.viewfinder",
                            description: Text("Capture with the system camera to populate A/B/C forensics bundles.")
                        )
                        .frame(minHeight: 240)
                    } else {
                        ForEach(packs, id: \.meta.captureID) { pack in
                            packCard(pack)
                        }
                    }
                }
                .padding()
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Capture Quality Compare")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button("Refresh") { reload() }
                }
            }
            .sheet(item: $inspectedStage) { item in
                NavigationStack {
                    ScrollView {
                        Image(uiImage: item.image)
                            .resizable()
                            .scaledToFit()
                            .padding()
                    }
                    .background(Color.black)
                    .navigationTitle(item.title)
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { inspectedStage = nil }
                        }
                    }
                }
            }
            .onAppear { reload() }
        }
    }

    private func reload() {
        packs = CaptureForensics.recentPacks()
        var map: [UUID: CaptureSharpnessCalibration.Record] = [:]
        for pack in packs {
            if let record = CaptureSharpnessCalibration.record(forCaptureID: pack.meta.captureID) {
                map[pack.meta.captureID] = record
            }
        }
        records = map
    }

    @ViewBuilder
    private func packCard(_ pack: CaptureForensics.Pack) -> some View {
        let record = records[pack.meta.captureID]
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(pack.meta.captureID.uuidString.prefix(8) + "…")
                        .font(.subheadline.weight(.semibold).monospaced())
                    if let productID = pack.meta.productID {
                        Text("Product \(productID.uuidString.prefix(8))…")
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                    }
                    if let record {
                        Text("Source: \(record.captureSource)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                labelBadge(record?.testerLabel ?? .unclassified)
            }

            HStack(spacing: 8) {
                ForEach(CaptureForensics.Stage.allCases) { stage in
                    stageThumb(pack: pack, stage: stage)
                }
            }

            if let record {
                sharpnessMetrics(record)
            } else {
                Text("Sharpness diagnostics pending…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 10) {
                Button("Mark Sharp") {
                    CaptureSharpnessCalibration.setTesterLabel(.testerMarkedSharp, captureID: pack.meta.captureID)
                    reload()
                }
                .buttonStyle(.borderedProminent)

                Button("Mark Soft") {
                    CaptureSharpnessCalibration.setTesterLabel(.testerMarkedSoft, captureID: pack.meta.captureID)
                    reload()
                }
                .buttonStyle(.bordered)

                Button("Reset") {
                    CaptureSharpnessCalibration.setTesterLabel(.unclassified, captureID: pack.meta.captureID)
                    reload()
                }
                .buttonStyle(.borderless)
            }
            .font(.caption.weight(.semibold))
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(.secondarySystemGroupedBackground)))
    }

    private func stageThumb(pack: CaptureForensics.Pack, stage: CaptureForensics.Stage) -> some View {
        Button {
            if let image = CaptureForensics.loadStageImage(stage, pack: pack) {
                inspectedStage = InspectedStage(title: stage.title, image: image)
            }
        } label: {
            VStack(spacing: 4) {
                Group {
                    if let image = CaptureForensics.loadStageImage(stage, pack: pack) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color(.tertiarySystemFill)
                            .overlay {
                                Text("—")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                    }
                }
                .frame(width: 72, height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Text(stage.shortTitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func sharpnessMetrics(_ record: CaptureSharpnessCalibration.Record) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            metricRow("Full", record.fullFrameBlurScore)
            metricRow("Center", record.centerBlurScore)
            metricRow("Tiles min/med/max", record.tileMinBlurScore, record.tileMedianBlurScore, record.tileMaxBlurScore)
            metricRow("Tile combined", record.tileCombinedBlurScore)
            metricRow("Adaptive parity (72px)", record.adaptiveParityBlurScore)
            if let importCap = record.importCapBlurScore {
                metricRow("Import cap parity", importCap)
            }
            if record.subjectAvailable {
                metricRow("Subject", record.subjectBlurScore ?? 0)
                metricRow("Subject interior (legacy)", record.subjectInteriorBlurScore ?? 0)
                if let rawLegacy = record.rawLegacyInteriorVariance {
                    metricRow("Legacy interior raw VoL", rawLegacy)
                }
            } else {
                Text("Subject region: unavailable")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if let rawFull = record.rawFullLaplacian, let rawCenter = record.rawCenterLaplacian {
                metricRow("Raw full / center VoL", rawFull, rawCenter)
            }
            if let classification = record.detailClassification {
                detailMetrics(record, classification: classification)
            }
            Text("Analysis \(record.analysisMs) ms · \(record.originalPixelWidth)×\(record.originalPixelHeight) → \(record.analyzedPixelWidth)×\(record.analyzedPixelHeight)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
            if let band = record.classifierBand {
                let reasons = record.classifierReasons?.joined(separator: ", ") ?? "—"
                Text("Classifier v\(CaptureQualityClassifier.version): \(band) [\(reasons)]")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                calibrationSummary(record, band: band)
            }
        }
    }

    @ViewBuilder
    private func detailMetrics(_ record: CaptureSharpnessCalibration.Record, classification: String) -> some View {
        Divider().padding(.vertical, 2)
        HStack {
            Text("Subject detail (calib only)")
                .font(.caption2.weight(.semibold))
            Spacer()
            Text(classification)
                .font(.caption2.weight(.semibold).monospaced())
                .foregroundStyle(detailColor(classification))
        }
        if let w = record.subjectCropWidth, let h = record.subjectCropHeight {
            Text("Crop \(w)×\(h) · occupancy \(String(format: "%.3f", record.subjectOccupancy ?? 0)) · interior \(record.validInteriorPixels ?? 0)px")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        if let rawLap = record.rawSubjectLaplacian {
            metricRow("Raw interior Laplacian", rawLap)
        }
        if let rawTen = record.rawTenengrad {
            metricRow("Raw Tenengrad", rawTen)
        }
        if let retention = record.highFrequencyRetention {
            metricRow("HF retention", retention)
        }
        if let detailMs = record.detailAnalysisMs {
            Text("Detail analysis \(detailMs) ms · not used by classifier v2")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private func detailColor(_ classification: String) -> Color {
        switch classification {
        case "sharp": return .green
        case "soft": return .orange
        case "unavailable": return .secondary
        default: return .primary
        }
    }

    @ViewBuilder
    private func calibrationSummary(_ record: CaptureSharpnessCalibration.Record, band: String) -> some View {
        let tester = record.testerLabel
        let mismatch: String? = {
            switch (tester, band) {
            case (.testerMarkedSharp, "clearlySoft"):
                return "Mismatch — false-positive candidate"
            case (.testerMarkedSoft, "clearlySharp"):
                return "Mismatch — false-negative candidate"
            case (.testerMarkedSoft, "uncertain"):
                return "Mismatch — false-negative candidate (uncertain)"
            case (.testerMarkedSharp, "clearlySharp"), (.testerMarkedSoft, "clearlySoft"):
                return "Match"
            case (.testerMarkedSharp, "uncertain"):
                return "Tester Sharp / classifier uncertain"
            default:
                return nil
            }
        }()
        if let mismatch {
            Text(mismatch)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(mismatch.hasPrefix("Mismatch") ? Color.orange : .green)
        }
    }

    private func metricRow(_ title: String, _ a: Double, _ b: Double? = nil, _ c: Double? = nil) -> some View {
        HStack {
            Text(title)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Spacer()
            if let b, let c {
                Text(String(format: "%.3f / %.3f / %.3f", a, b, c))
                    .font(.caption.monospacedDigit())
            } else if let b {
                Text(String(format: "%.4f / %.4f", a, b))
                    .font(.caption.monospacedDigit())
            } else if a >= 10 || (a > 0 && a < 0.01) {
                Text(String(format: "%.4f", a))
                    .font(.caption.monospacedDigit())
            } else {
                Text(String(format: "%.3f", a))
                    .font(.caption.monospacedDigit())
            }
        }
    }

    @ViewBuilder
    private func labelBadge(_ label: CaptureSharpnessCalibrationTesterLabel) -> some View {
        let color: Color = switch label {
        case .unclassified: .secondary
        case .testerMarkedSharp: .green
        case .testerMarkedSoft: .orange
        }
        Text(label.title)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Capsule().fill(color.opacity(0.18)))
            .foregroundStyle(color)
    }
}
#endif
