import Foundation
import UIKit

/// Authoritative export render path — single decision point for high-resolution vs legacy export.
enum ExportRenderEngine {
    enum Path: String, Sendable {
        case highResolutionSourceRender = "HIGH_RES_SOURCE"
        case legacyProcessedFallback = "LEGACY_PROCESSED_FALLBACK"
    }

    enum Purpose: Sendable {
        case export
    }

    struct Telemetry: Sendable {
        let sourceDimensions: String?
        let processingDimensions: String?
        let previewDimensions: String?
        let exportRequest: String
        let exportActual: String
        let path: Path
        let maskAnalysisDimensions: String?
        let eligibility: HighResExportEligibility.Decision
        let effectScaleFactor: CGFloat
        let renderMilliseconds: Int?
    }

    struct Result: Sendable {
        let image: UIImage
        let path: Path
        let targetPixelSize: CGSize
        let actualPixelSize: CGSize
        let telemetry: Telemetry
    }

    #if DEBUG
    /// When set, overrides square-canvas long edge for export proofing (1200 / 2000 / 3000).
    static var debugOverrideTargetLongEdge: Int?
    #endif

    struct SessionContext: Sendable {
        let smartColorAccuracyEnabled: Bool
        let imageNameText: String?
    }

    /// Renders one product for export at the requested canvas pixel size.
    static func render(
        product: CapturedProduct,
        session: SessionContext,
        targetCanvasWidth: Int,
        targetCanvasHeight: Int,
        purpose: Purpose = .export,
        transparentPNG: Bool = false
    ) async -> Result? {
        let renderStart = CFAbsoluteTimeGetCurrent()
        let resolvedTarget = resolvedTargetCanvas(
            product: product,
            requestedWidth: targetCanvasWidth,
            requestedHeight: targetCanvasHeight
        )
        let previewDims = previewDimensionsLabel(for: product)
        let processingDims = processingDimensionsLabel(for: product)
        let sourceDims = sourceDimensionsLabel(for: product)
        let eligibility = HighResExportEligibility.evaluate(for: product)
        let previewLongEdge = ProductionExportResolution.previewLongEdge(for: product)
        let effectScale = ExportEffectScaling.scaleFactor(
            exportCanvasWidth: resolvedTarget.width,
            exportCanvasHeight: resolvedTarget.height,
            previewLongEdge: previewLongEdge
        )

        #if DEBUG
        HighResLineage.log(.exportResolve, product: product)
        #endif

        guard eligibility.isEligible else {
            return legacyFallback(
                product: product,
                target: resolvedTarget,
                transparentPNG: transparentPNG,
                sourceDimensions: sourceDims,
                processingDimensions: processingDims,
                previewDimensions: previewDims,
                eligibility: eligibility,
                effectScaleFactor: effectScale,
                renderStart: renderStart
            )
        }

        guard await MemoryPressureMonitor.shared.canStartHeavyPass() else {
            let blocked = HighResExportEligibility.Decision(eligible: false, reason: .memoryPressure)
            #if DEBUG
            NSLog("[ExportRender] memory pressure blocked high-res export id=%@", product.id.uuidString)
            #endif
            return legacyFallback(
                product: product,
                target: resolvedTarget,
                transparentPNG: transparentPNG,
                sourceDimensions: sourceDims,
                processingDimensions: processingDims,
                previewDimensions: previewDims,
                eligibility: blocked,
                effectScaleFactor: effectScale,
                renderStart: renderStart
            )
        }

        return await Task.detached(priority: .userInitiated) {
            autoreleasepool {
                renderHighResolutionSource(
                    product: product,
                    session: session,
                    target: resolvedTarget,
                    transparentPNG: transparentPNG,
                    sourceDimensions: sourceDims,
                    processingDimensions: processingDims,
                    previewDimensions: previewDims,
                    eligibility: eligibility,
                    effectScaleFactor: effectScale,
                    renderStart: renderStart
                )
            }
        }.value
    }

    // MARK: - Eligibility

    static func canUseHighResolutionSourceRender(for product: CapturedProduct) -> Bool {
        HighResExportEligibility.canUseHighResolutionSourceRender(for: product)
    }

    private static func resolvedTargetCanvas(
        product: CapturedProduct,
        requestedWidth: Int,
        requestedHeight: Int
    ) -> (width: Int, height: Int) {
        #if DEBUG
        if let override = debugOverrideTargetLongEdge, override > 0,
           product.canvasWidth == product.canvasHeight {
            return (override, override)
        }
        #endif
        let w = max(100, requestedWidth)
        let h = max(100, requestedHeight)
        return (w, h)
    }

    // MARK: - High-resolution path

    private static func renderHighResolutionSource(
        product: CapturedProduct,
        session: SessionContext,
        target: (width: Int, height: Int),
        transparentPNG: Bool,
        sourceDimensions: String?,
        processingDimensions: String?,
        previewDimensions: String?,
        eligibility: HighResExportEligibility.Decision,
        effectScaleFactor: CGFloat,
        renderStart: CFAbsoluteTime
    ) -> Result? {
        #if DEBUG
        HighResExportMemory.log(
            stage: .begin,
            productID: product.id,
            requestSize: target
        )
        #endif

        guard let sourceMaster = SessionDiskStore.loadSourceMasterImage(id: product.id),
              ImageProcessor.isValidExportBitmap(sourceMaster) else {
            #if DEBUG
            ExportPerf.clearActive()
            #endif
            return legacyFallback(
                product: product,
                target: target,
                transparentPNG: transparentPNG,
                sourceDimensions: sourceDimensions,
                processingDimensions: processingDimensions,
                previewDimensions: previewDimensions,
                eligibility: HighResExportEligibility.Decision(eligible: false, reason: .renderFailed),
                effectScaleFactor: effectScaleFactor,
                renderStart: renderStart
            )
        }

        #if DEBUG
        let sourcePixels = ImageProcessor.normalizedPixelSize(of: sourceMaster)
        ExportPerf.markActive(
            "SOURCE_DECODE",
            extra: "pixels=\(Int(sourcePixels.width.rounded()))×\(Int(sourcePixels.height.rounded()))"
        )
        HighResExportMemory.log(
            stage: .sourceLoaded,
            productID: product.id,
            requestSize: target,
            sourceSize: sourcePixels
        )
        #endif

        guard let maskAnalysisImage = QueueImageResolver.uncompressedOriginal(for: product, fallbackToProcessed: false),
              ImageProcessor.isValidExportBitmap(maskAnalysisImage) else {
            return legacyFallback(
                product: product,
                target: target,
                transparentPNG: transparentPNG,
                sourceDimensions: sourceDimensions,
                processingDimensions: processingDimensions,
                previewDimensions: previewDimensions,
                eligibility: HighResExportEligibility.Decision(eligible: false, reason: .missingProcessingOriginal),
                effectScaleFactor: effectScaleFactor,
                renderStart: renderStart
            )
        }

        #if DEBUG
        ExportPerf.markActive("MASK_IMAGE_LOAD")
        HighResExportMemory.log(
            stage: .maskLoaded,
            productID: product.id,
            requestSize: target,
            sourceSize: ImageProcessor.normalizedPixelSize(of: sourceMaster),
            foregroundSize: ImageProcessor.normalizedPixelSize(of: maskAnalysisImage)
        )
        #endif

        let maskAnalysisSize = ImageProcessor.normalizedPixelSize(of: maskAnalysisImage)
        let maskLabel = ImageAssetPipeline.formatDimensions(
            Int(maskAnalysisSize.width.rounded()),
            Int(maskAnalysisSize.height.rounded())
        )

        let fillSpec = product.resolvedBackgroundFillSpec
        let baseShadow = product.polishEnabled ? SoftSyntheticShadowSettings.off : product.studioShadow
        let resolvedShadow = ExportEffectScaling.scaledStudioShadow(baseShadow, scale: effectScaleFactor)
        let removeBackground = product.backgroundRemoved

        let rendered: UIImage?
        if transparentPNG, removeBackground {
            rendered = ImageProcessor.highResolutionTransparentCutout(
                sourceMaster: sourceMaster,
                maskAnalysisImage: maskAnalysisImage,
                productID: product.id,
                mode: product.enhancementMode,
                strength: product.studioAIStrength
            )
        } else {
            let pipeline = ImageProcessor.processHighResolutionExport(
                sourceMaster: sourceMaster,
                maskAnalysisImage: maskAnalysisImage,
                productID: product.id,
                removeBackground: removeBackground,
                canvasWidth: target.width,
                canvasHeight: target.height,
                rotationDegrees: product.rotationDegrees,
                fillRatio: product.fillRatio,
                polishEnabled: product.polishEnabled,
                enhancementMode: product.enhancementMode,
                studioAIStrength: product.studioAIStrength,
                backgroundColor: product.backgroundColor,
                secondaryBackgroundColor: product.secondaryBackgroundColor,
                backgroundStyle: product.backgroundStyle,
                gradientColorHexes: product.gradientColorHexes,
                backgroundFillSpec: fillSpec,
                smartColorAccuracy: session.smartColorAccuracyEnabled,
                flipHorizontal: product.flipHorizontal,
                flipVertical: product.flipVertical,
                photoFilter: product.photoFilter,
                photoFilterIntensity: product.photoFilterIntensity,
                adjustAutoEnhance: product.adjustAutoEnhance,
                toneAdjustments: product.toneAdjustments,
                studioShadow: resolvedShadow,
                applyBrandMark: !product.suppressBrandMark,
                imageNameText: session.imageNameText
            )
            rendered = pipeline?.image
        }

        #if DEBUG
        if let rendered {
            HighResExportMemory.log(
                stage: .compositeDone,
                productID: product.id,
                requestSize: target,
                foregroundSize: ImageProcessor.normalizedPixelSize(of: rendered)
            )
        }
        #endif

        guard var image = rendered, ImageProcessor.isValidExportBitmap(image) else {
            return legacyFallback(
                product: product,
                target: target,
                transparentPNG: transparentPNG,
                sourceDimensions: sourceDimensions,
                processingDimensions: processingDimensions,
                previewDimensions: previewDimensions,
                eligibility: HighResExportEligibility.Decision(eligible: false, reason: .renderFailed),
                effectScaleFactor: effectScaleFactor,
                renderStart: renderStart
            )
        }

        if product.hasLoupes, !transparentPNG {
            image = LoupeRenderer.composite(base: image, layout: product.loupeLayout)
            #if DEBUG
            ExportPerf.markActive("LOUPE")
            HighResExportMemory.log(
                stage: .loupeDone,
                productID: product.id,
                requestSize: target,
                foregroundSize: ImageProcessor.normalizedPixelSize(of: image)
            )
            #endif
        }

        let actual = ImageProcessor.normalizedPixelSize(of: image)
        let renderMs = renderMilliseconds(since: renderStart)
        let telemetry = Telemetry(
            sourceDimensions: sourceDimensions,
            processingDimensions: processingDimensions,
            previewDimensions: previewDimensions,
            exportRequest: ImageAssetPipeline.formatDimensions(target.width, target.height),
            exportActual: ImageAssetPipeline.formatDimensions(
                Int(actual.width.rounded()),
                Int(actual.height.rounded())
            ),
            path: .highResolutionSourceRender,
            maskAnalysisDimensions: maskLabel,
            eligibility: eligibility,
            effectScaleFactor: effectScaleFactor,
            renderMilliseconds: renderMs
        )
        logProductionExport(telemetry, productID: product.id)

        #if DEBUG
        HighResExportMemory.log(
            stage: .complete,
            productID: product.id,
            requestSize: target,
            elapsedMs: renderMs
        )
        #endif

        return Result(
            image: image,
            path: .highResolutionSourceRender,
            targetPixelSize: CGSize(width: target.width, height: target.height),
            actualPixelSize: actual,
            telemetry: telemetry
        )
    }

    // MARK: - Legacy fallback

    private static func legacyFallback(
        product: CapturedProduct,
        target: (width: Int, height: Int),
        transparentPNG: Bool,
        sourceDimensions: String?,
        processingDimensions: String?,
        previewDimensions: String?,
        eligibility: HighResExportEligibility.Decision,
        effectScaleFactor: CGFloat,
        renderStart: CFAbsoluteTime
    ) -> Result? {
        let image: UIImage?
        if transparentPNG, product.backgroundRemoved {
            image = ExportManager.transparentCutoutImage(for: product)
        } else {
            image = QueueImageResolver.processedDisplay(for: product)
        }
        guard let base = image, ImageProcessor.isValidExportBitmap(base) else { return nil }

        let actual = ImageProcessor.normalizedPixelSize(of: base)
        let renderMs = renderMilliseconds(since: renderStart)
        let telemetry = Telemetry(
            sourceDimensions: sourceDimensions,
            processingDimensions: processingDimensions,
            previewDimensions: previewDimensions,
            exportRequest: ImageAssetPipeline.formatDimensions(target.width, target.height),
            exportActual: ImageAssetPipeline.formatDimensions(
                Int(actual.width.rounded()),
                Int(actual.height.rounded())
            ),
            path: .legacyProcessedFallback,
            maskAnalysisDimensions: nil,
            eligibility: eligibility,
            effectScaleFactor: effectScaleFactor,
            renderMilliseconds: renderMs
        )
        logProductionExport(telemetry, productID: product.id)

        return Result(
            image: base,
            path: .legacyProcessedFallback,
            targetPixelSize: CGSize(width: target.width, height: target.height),
            actualPixelSize: actual,
            telemetry: telemetry
        )
    }

    // MARK: - Labels / logging

    private static func sourceDimensionsLabel(for product: CapturedProduct) -> String? {
        if let profile = product.imagePipelineProfile,
           let w = profile.sourceMasterPixelWidth,
           let h = profile.sourceMasterPixelHeight {
            return ImageAssetPipeline.formatDimensions(w, h)
        }
        if let size = QueueImageResolver.sourceMasterPixelSize(for: product) {
            return ImageAssetPipeline.formatDimensions(
                Int(size.width.rounded()),
                Int(size.height.rounded())
            )
        }
        return nil
    }

    private static func processingDimensionsLabel(for product: CapturedProduct) -> String? {
        if let profile = product.imagePipelineProfile {
            return ImageAssetPipeline.formatDimensions(
                profile.processingOriginalPixelWidth,
                profile.processingOriginalPixelHeight
            )
        }
        let size = QueueImageResolver.sourcePixelSize(for: product)
        return ImageAssetPipeline.formatDimensions(
            Int(size.width.rounded()),
            Int(size.height.rounded())
        )
    }

    private static func previewDimensionsLabel(for product: CapturedProduct) -> String {
        if let profile = product.imagePipelineProfile {
            return ImageAssetPipeline.formatDimensions(
                profile.previewRenderPixelWidth,
                profile.previewRenderPixelHeight
            )
        }
        return ImageAssetPipeline.formatDimensions(product.canvasWidth, product.canvasHeight)
    }

    private static func renderMilliseconds(since start: CFAbsoluteTime) -> Int {
        Int(((CFAbsoluteTimeGetCurrent() - start) * 1000).rounded())
    }

    private static func logProductionExport(_ telemetry: Telemetry, productID: UUID) {
        #if DEBUG
        let short = String(productID.uuidString.prefix(8))
        let eligible = telemetry.eligibility.isEligible ? "YES" : "NO"
        let fallback = telemetry.eligibility.isEligible ? "—" : telemetry.eligibility.reason.rawValue
        let renderMs = telemetry.renderMilliseconds.map(String.init) ?? "—"
        let scale = String(format: "%.3f", telemetry.effectScaleFactor)
        print(
            """
            [ProductionExport] PRODUCT=\(short) UUID=\(productID.uuidString)
            SOURCE: \(telemetry.sourceDimensions ?? "—")
            PROCESSING: \(telemetry.processingDimensions ?? "—")
            PREVIEW: \(telemetry.previewDimensions ?? "—")
            REQUEST: \(telemetry.exportRequest)
            ACTUAL: \(telemetry.exportActual)
            PATH: \(telemetry.path.rawValue)
            ELIGIBLE: \(eligible)
            FALLBACK_REASON: \(fallback)
            RENDER_MS: \(renderMs)
            EFFECT_SCALE_FACTOR: \(scale)
            """
        )
        #endif
    }
}
