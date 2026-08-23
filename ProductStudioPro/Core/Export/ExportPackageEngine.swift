import Foundation
import UIKit

struct ExportPackageContext {
    let projectName: String
    let exportConfiguration: ExportConfiguration
    let brandName: String
    let namingMode: ImageNamingMode
    var imageProvider: ((CapturedProduct) -> UIImage)? = nil
    var csvColumns: [CSVExportColumn] = CSVExportColumn.packageDefault
    var metadataSnapshot: MetadataExportSnapshot? = nil

    var jpegQuality: Double { exportConfiguration.jpegQuality }
}

struct ExportPackageImageResult {
    let archivePath: String
    let data: Data
    let exportWidth: Int
    let exportHeight: Int
    let rowContext: CSVExportRowContext
}

/// Assembles marketplace-ready ZIP packages: `Images/`, `products.csv`, and `manifest.json`.
enum ExportPackageEngine {
    static func exportPackageURL(
        products: [CapturedProduct],
        context: ExportPackageContext
    ) -> URL? {
        guard !products.isEmpty else { return nil }

        let exportDate = Date()
        let quality = context.jpegQuality

        var zipEntries: [ZipExporter.Entry] = []
        var csvRows: [CSVExportRowContext] = []

        for product in products {
            guard let packaged = packageImage(
                for: product,
                context: context,
                quality: quality,
                exportDate: exportDate
            ) else { continue }

            zipEntries.append(.init(archivePath: packaged.archivePath, data: packaged.data))
            csvRows.append(packaged.rowContext)
        }

        guard !zipEntries.isEmpty else { return nil }

        if let csvData = CSVExporter.csvData(rows: csvRows, columns: context.csvColumns) {
            zipEntries.append(.init(archivePath: CSVExporter.packageFilename, data: csvData))
        }

        let manifest = ManifestGenerator.generate(
            projectName: context.projectName,
            configuration: context.exportConfiguration,
            products: products,
            exportDate: exportDate
        )
        if let manifestData = ManifestGenerator.jsonData(for: manifest) {
            zipEntries.append(.init(archivePath: ZipExporter.manifestFilename, data: manifestData))
        }

        let zipName = ZipExporter.legacyExportZipFilename(productCount: products.count)
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(zipName)
        guard ZipExporter.makePackageZip(entries: zipEntries, zipDestination: zipURL) else { return nil }
        return zipURL
    }

    private static func packageImage(
        for product: CapturedProduct,
        context: ExportPackageContext,
        quality: Double,
        exportDate: Date
    ) -> ExportPackageImageResult? {
        let source = context.imageProvider?(product) ?? QueueImageResolver.processedDisplay(for: product)
        guard ImageProcessor.isValidExportBitmap(source) else { return nil }
        guard let data = imageData(for: source, format: .jpg, quality: quality) else { return nil }

        let filename = product.filename(for: context.namingMode, format: .jpg)
        let archivePath = "\(ZipExporter.imagesFolderName)/\(filename)"
        let width = max(1, Int(round(source.size.width * source.scale)))
        let height = max(1, Int(round(source.size.height * source.scale)))

        let row = CSVExportRowContext(
            product: product,
            namingMode: context.namingMode,
            format: .jpg,
            archivePath: archivePath,
            byteCount: data.count,
            exportWidth: width,
            exportHeight: height,
            marketplaceProfile: .custom,
            exportPresetName: context.exportConfiguration.resolutionPreset.displayName,
            brandName: context.brandName,
            exportDate: exportDate
        )
        let enrichedRow = context.metadataSnapshot.map {
            CSVExporter.rowContext(row, snapshot: $0)
        } ?? row

        return ExportPackageImageResult(
            archivePath: archivePath,
            data: data,
            exportWidth: width,
            exportHeight: height,
            rowContext: enrichedRow
        )
    }

    /// Packages an already-rendered export bitmap — used by sequential ZIP export.
    static func packageRenderedImage(
        product: CapturedProduct,
        image: UIImage,
        context: ExportPackageContext,
        quality: Double,
        exportDate: Date = Date()
    ) -> ExportPackageImageResult? {
        guard ImageProcessor.isValidExportBitmap(image) else { return nil }
        guard let data = imageData(for: image, format: .jpg, quality: quality) else { return nil }

        let filename = product.filename(for: context.namingMode, format: .jpg)
        let archivePath = "\(ZipExporter.imagesFolderName)/\(filename)"
        let width = max(1, Int(round(image.size.width * image.scale)))
        let height = max(1, Int(round(image.size.height * image.scale)))

        let row = CSVExportRowContext(
            product: product,
            namingMode: context.namingMode,
            format: .jpg,
            archivePath: archivePath,
            byteCount: data.count,
            exportWidth: width,
            exportHeight: height,
            marketplaceProfile: .custom,
            exportPresetName: context.exportConfiguration.resolutionPreset.displayName,
            brandName: context.brandName,
            exportDate: exportDate
        )
        let enrichedRow = context.metadataSnapshot.map {
            CSVExporter.rowContext(row, snapshot: $0)
        } ?? row

        return ExportPackageImageResult(
            archivePath: archivePath,
            data: data,
            exportWidth: width,
            exportHeight: height,
            rowContext: enrichedRow
        )
    }

    static func finalizePackage(
        products: [CapturedProduct],
        zipEntries: [ZipExporter.Entry],
        csvRows: [CSVExportRowContext],
        context: ExportPackageContext,
        exportDate: Date = Date()
    ) -> URL? {
        guard !zipEntries.isEmpty else { return nil }

        var entries = zipEntries
        if let csvData = CSVExporter.csvData(rows: csvRows, columns: context.csvColumns) {
            entries.append(.init(archivePath: CSVExporter.packageFilename, data: csvData))
        }

        let manifest = ManifestGenerator.generate(
            projectName: context.projectName,
            configuration: context.exportConfiguration,
            products: products,
            exportDate: exportDate
        )
        if let manifestData = ManifestGenerator.jsonData(for: manifest) {
            entries.append(.init(archivePath: ZipExporter.manifestFilename, data: manifestData))
        }

        let zipName = ZipExporter.legacyExportZipFilename(productCount: products.count)
        let zipURL = FileManager.default.temporaryDirectory.appendingPathComponent(zipName)
        guard ZipExporter.makePackageZip(entries: entries, zipDestination: zipURL) else { return nil }
        return zipURL
    }

    private static func optimizedImage(_ image: UIImage, profile: MarketplaceExportProfile) -> UIImage {
        guard profile.resizesImages,
              let width = profile.targetCanvasWidth,
              let height = profile.targetCanvasHeight else {
            return image
        }
        return resize(image, canvasWidth: width, canvasHeight: height)
    }

    private static func resize(_ image: UIImage, canvasWidth: Int, canvasHeight: Int) -> UIImage {
        let target = CGSize(width: canvasWidth, height: canvasHeight)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: target, format: format)
        return renderer.image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: target))
            let source = CGSize(width: image.size.width * image.scale, height: image.size.height * image.scale)
            let scale = min(target.width / max(source.width, 1), target.height / max(source.height, 1))
            let drawSize = CGSize(width: source.width * scale, height: source.height * scale)
            let origin = CGPoint(
                x: (target.width - drawSize.width) / 2,
                y: (target.height - drawSize.height) / 2
            )
            image.draw(in: CGRect(origin: origin, size: drawSize))
        }
    }

    private static func imageData(for image: UIImage, format: ExportImageFormat, quality: Double) -> Data? {
        switch format {
        case .jpg:
            return image.jpegDataForOpaqueExport(compressionQuality: CGFloat(quality))
        case .png:
            return image.pngDataForExport()
        }
    }

}
