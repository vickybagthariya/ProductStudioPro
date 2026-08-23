import Foundation

/// Production-safe gate: high-res export only when every visible edit can be faithfully re-rendered.
enum HighResExportEligibility {
    enum FallbackReason: String, Sendable {
        case eligible
        case missingPipelineProfile
        case missingSourceMasterFile
        case missingSourceMasterOnDisk
        case missingProcessingOriginal
        case markupRasterOnly
        case defringeRasterOnly
        case groupedCoverComposite
        case memoryPressure
        case renderFailed
    }

    struct Decision: Sendable {
        let eligible: Bool
        let reason: FallbackReason

        var isEligible: Bool { eligible && reason == .eligible }
    }

    static func evaluate(for product: CapturedProduct) -> Decision {
        if product.isGroupedCoverItem {
            return Decision(eligible: false, reason: .groupedCoverComposite)
        }
        if product.hasCommittedRasterPreview {
            return Decision(eligible: false, reason: .markupRasterOnly)
        }
        if product.hasDefringeSharpenApplied {
            return Decision(eligible: false, reason: .defringeRasterOnly)
        }
        guard let profile = product.imagePipelineProfile else {
            return Decision(eligible: false, reason: .missingPipelineProfile)
        }
        guard profile.hasSourceMasterFile else {
            return Decision(eligible: false, reason: .missingSourceMasterFile)
        }
        guard SessionDiskStore.sourceMasterFileURL(for: product.id) != nil else {
            return Decision(eligible: false, reason: .missingSourceMasterOnDisk)
        }
        guard SessionDiskStore.originalImageFileURL(for: product.id) != nil else {
            return Decision(eligible: false, reason: .missingProcessingOriginal)
        }
        return Decision(eligible: true, reason: .eligible)
    }

    /// Backward-compatible boolean gate used by render paths.
    static func canUseHighResolutionSourceRender(for product: CapturedProduct) -> Bool {
        evaluate(for: product).isEligible
    }
}
