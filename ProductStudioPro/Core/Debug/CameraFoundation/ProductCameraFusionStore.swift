#if DEBUG
import Foundation
import UIKit

enum ProductCameraFusionStore {
    static let folderName = "fusion"
    static let bestSingleFileName = "best-single.jpg"
    static let fusedFileName = "fused.jpg"
    static let rejectedFileName = "fused-candidate-rejected.jpg"
    static let noGainFileName = "fused-candidate-no-gain.jpg"
    static let planeMapFileName = "focus-plane-map.png"
    static let alignmentFileName = "alignment.json"
    static let analysisFileName = "fusion-analysis.json"
    static let contactSheetFileName = "comparison-contact-sheet.jpg"
    static let subjectMaskFileName = "subject-mask.png"
    static let qualityFolderName = "quality"
    static let debugFolderName = "debug"
    static let qualityMapFileName = "quality-map.png"
    static let bestWorkingFileName = "best-working.jpg"
    static let rendererBaselineFileName = "renderer-baseline-working.jpg"
    static let effectivenessFolderName = ProductCameraFusionEffectiveness.folderName
    static let abFolderName = ProductCameraFusionRegisteredFocusMap.folderName
    static let maskABFolderName = ProductCameraFusionSubjectMaskAB.folderName
    static let sharpnessLossFolderName = ProductCameraFusionSharpnessLoss.folderName

    static func directoryURL(sequenceID: UUID) -> URL {
        ProductCameraAdaptiveBracketStore.sequenceURL(sequenceID)
            .appendingPathComponent(folderName, isDirectory: true)
    }

    static func zipPrefix(path: String) -> String {
        "\(ProductCameraAdaptiveBracketStore.zipFolderName)/\(folderName)/\(path)"
    }

    static func prepare(sequenceID: UUID) throws {
        try FileManager.default.createDirectory(at: directoryURL(sequenceID: sequenceID), withIntermediateDirectories: true)
    }

    static func writeBestSingle(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(to: directoryURL(sequenceID: sequenceID).appendingPathComponent(bestSingleFileName), options: .atomic)
    }

    static func writeFused(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(to: directoryURL(sequenceID: sequenceID).appendingPathComponent(fusedFileName), options: .atomic)
    }

    static func writeRejectedCandidate(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(to: directoryURL(sequenceID: sequenceID).appendingPathComponent(rejectedFileName), options: .atomic)
    }

    static func writeNoGainCandidate(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(to: directoryURL(sequenceID: sequenceID).appendingPathComponent(noGainFileName), options: .atomic)
    }

    static func deleteFused(sequenceID: UUID) {
        let url = directoryURL(sequenceID: sequenceID).appendingPathComponent(fusedFileName)
        try? FileManager.default.removeItem(at: url)
    }

    static func writePlaneMap(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(to: directoryURL(sequenceID: sequenceID).appendingPathComponent(planeMapFileName), options: .atomic)
    }

    static func writeSubjectMask(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(
            to: directoryURL(sequenceID: sequenceID).appendingPathComponent(subjectMaskFileName),
            options: .atomic
        )
    }

    static func qualityDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(qualityFolderName, isDirectory: true)
    }

    static func prepareQuality(sequenceID: UUID) throws {
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: qualityDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
    }

    static func qualityCropFileName(index: Int, side: String) -> String {
        String(format: "crop-%02d-%@.jpg", index, side)
    }

    static func writeQualityCrop(sequenceID: UUID, index: Int, side: String, data: Data) throws {
        try prepareQuality(sequenceID: sequenceID)
        try data.write(
            to: qualityDirectoryURL(sequenceID: sequenceID).appendingPathComponent(qualityCropFileName(index: index, side: side)),
            options: .atomic
        )
    }

    static func writeBestWorking(sequenceID: UUID, data: Data) throws {
        try prepareQuality(sequenceID: sequenceID)
        try data.write(
            to: qualityDirectoryURL(sequenceID: sequenceID).appendingPathComponent(bestWorkingFileName),
            options: .atomic
        )
    }

    static func debugDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(debugFolderName, isDirectory: true)
    }

    static func prepareDebug(sequenceID: UUID) throws {
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: debugDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
    }

    static func writeRendererBaseline(sequenceID: UUID, data: Data) throws {
        try prepareDebug(sequenceID: sequenceID)
        try data.write(
            to: debugDirectoryURL(sequenceID: sequenceID).appendingPathComponent(rendererBaselineFileName),
            options: .atomic
        )
    }

    static func hasBestWorking(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: qualityDirectoryURL(sequenceID: sequenceID).appendingPathComponent(bestWorkingFileName).path
        )
    }

    static func writeQualityMap(sequenceID: UUID, data: Data) throws {
        try prepareQuality(sequenceID: sequenceID)
        try data.write(
            to: qualityDirectoryURL(sequenceID: sequenceID).appendingPathComponent(qualityMapFileName),
            options: .atomic
        )
    }

    static func writeAlignment(sequenceID: UUID, transforms: [UUID: ProductCameraFusionTransform]) throws {
        try prepare(sequenceID: sequenceID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let payload = transforms.map { key, value in
            AlignmentRecord(
                captureID: key,
                method: value.method,
                translationProxyX: value.translationProxyX,
                translationProxyY: value.translationProxyY,
                translationWorkingX: value.translationWorkingX,
                translationWorkingY: value.translationWorkingY,
                residualBefore: value.residualBefore,
                residualAfter: value.residualAfter,
                edgeAgreement: value.edgeAgreement,
                inlierCoverage: value.inlierCoverage,
                confidence: value.confidence,
                accepted: value.accepted,
                rejectionReason: value.rejectionReason
            )
        }.sorted { $0.captureID.uuidString < $1.captureID.uuidString }
        let data = try encoder.encode(payload)
        try data.write(
            to: directoryURL(sequenceID: sequenceID).appendingPathComponent(alignmentFileName),
            options: .atomic
        )
    }

    static func hasRequiredFallbackFiles(sequenceID: UUID) -> Bool {
        let root = directoryURL(sequenceID: sequenceID)
        let names = [bestSingleFileName, alignmentFileName, analysisFileName]
        return names.allSatisfy { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
    }

    static func requiredFallbackFileCount(sequenceID: UUID) -> (required: Int, found: Int) {
        let root = directoryURL(sequenceID: sequenceID)
        let names = [bestSingleFileName, alignmentFileName, analysisFileName]
        let found = names.filter { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }.count
        return (names.count, found)
    }

    static func writeAnalysis(_ document: ProductCameraFusionAnalysisDocument) throws {
        try prepare(sequenceID: document.sequenceID)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        try data.write(
            to: directoryURL(sequenceID: document.sequenceID).appendingPathComponent(analysisFileName),
            options: .atomic
        )
    }

    static func writeContactSheet(sequenceID: UUID, data: Data) throws {
        try prepare(sequenceID: sequenceID)
        try data.write(
            to: directoryURL(sequenceID: sequenceID).appendingPathComponent(contactSheetFileName),
            options: .atomic
        )
    }

    static func hasBestSingleJPEG(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: directoryURL(sequenceID: sequenceID).appendingPathComponent(bestSingleFileName).path
        )
    }

    static func hasAlignment(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: directoryURL(sequenceID: sequenceID).appendingPathComponent(alignmentFileName).path
        )
    }

    static func hasFusedJPEG(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: directoryURL(sequenceID: sequenceID).appendingPathComponent(fusedFileName).path
        )
    }

    static func hasRejectedCandidateJPEG(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: directoryURL(sequenceID: sequenceID).appendingPathComponent(rejectedFileName).path
        )
    }

    static func hasNoGainCandidateJPEG(_ sequenceID: UUID) -> Bool {
        FileManager.default.fileExists(
            atPath: directoryURL(sequenceID: sequenceID).appendingPathComponent(noGainFileName).path
        )
    }

    static func loadAnalysis(sequenceID: UUID) -> ProductCameraFusionAnalysisDocument? {
        let url = directoryURL(sequenceID: sequenceID).appendingPathComponent(analysisFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProductCameraFusionAnalysisDocument.self, from: data)
    }

    static func loadCompare(sequenceID: UUID) -> ProductCameraFusionCompareState? {
        let analysis = loadAnalysis(sequenceID: sequenceID)
        let root = directoryURL(sequenceID: sequenceID)
        func thumb(_ name: String) -> UIImage? {
            guard let data = try? Data(contentsOf: root.appendingPathComponent(name)) else { return nil }
            return ProductCameraFoundationImageIO.boundedThumbnail(from: data, maxLongEdge: 512)
        }
        func qualityThumb(_ name: String) -> UIImage? {
            let url = qualityDirectoryURL(sequenceID: sequenceID).appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ProductCameraFoundationImageIO.boundedThumbnail(from: data, maxLongEdge: 512)
        }
        guard analysis != nil || FileManager.default.fileExists(atPath: root.path) else { return nil }
        let candidate = thumb(fusedFileName) ?? thumb(noGainFileName) ?? thumb(rejectedFileName)
        let canonicalBest = qualityThumb(bestWorkingFileName) ?? thumb(bestSingleFileName)
        return ProductCameraFusionCompareState(
            sequenceID: sequenceID,
            classification: analysis?.classification ?? .fusionUnavailable,
            fallbackReason: analysis?.fallbackReason,
            bestSingle: canonicalBest,
            candidate: candidate,
            planeMap: thumb(planeMapFileName),
            candidateRendered: analysis?.candidateRendered ?? (candidate != nil),
            candidateAccepted: analysis?.candidateAccepted ?? hasFusedJPEG(sequenceID),
            subjectMask: thumb(subjectMaskFileName)
        )
    }

    static func zipEntries(sequenceID: UUID) -> [ProductCameraAdaptiveBracketStoreEntry] {
        let root = directoryURL(sequenceID: sequenceID)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let names = [
            bestSingleFileName,
            fusedFileName,
            rejectedFileName,
            noGainFileName,
            planeMapFileName,
            alignmentFileName,
            analysisFileName,
            contactSheetFileName,
            subjectMaskFileName
        ]
        return names.compactMap { name in
            let url = root.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ProductCameraAdaptiveBracketStoreEntry(path: zipPrefix(path: name), data: data)
        } + qualityZipEntries(sequenceID: sequenceID)
            + debugZipEntries(sequenceID: sequenceID)
            + folderZipEntries(sequenceID: sequenceID, folder: effectivenessFolderName)
            + folderZipEntries(sequenceID: sequenceID, folder: abFolderName)
            + folderZipEntries(sequenceID: sequenceID, folder: maskABFolderName)
            + folderZipEntries(sequenceID: sequenceID, folder: sharpnessLossFolderName)
    }

    static func effectivenessDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(effectivenessFolderName, isDirectory: true)
    }

    static func abDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(abFolderName, isDirectory: true)
    }

    static func maskABDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(maskABFolderName, isDirectory: true)
    }

    static func sharpnessLossDirectoryURL(sequenceID: UUID) -> URL {
        directoryURL(sequenceID: sequenceID).appendingPathComponent(sharpnessLossFolderName, isDirectory: true)
    }

    static func writeSharpnessLossFile(sequenceID: UUID, name: String, data: Data) throws {
        guard !data.isEmpty else { return }
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: sharpnessLossDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
        try data.write(
            to: sharpnessLossDirectoryURL(sequenceID: sequenceID).appendingPathComponent(name),
            options: .atomic
        )
    }

    static func writeMaskABFile(sequenceID: UUID, name: String, data: Data) throws {
        guard !data.isEmpty else { return }
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: maskABDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
        try data.write(
            to: maskABDirectoryURL(sequenceID: sequenceID).appendingPathComponent(name),
            options: .atomic
        )
    }

    static func writeABFile(sequenceID: UUID, name: String, data: Data) throws {
        guard !data.isEmpty else { return }
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: abDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
        try data.write(
            to: abDirectoryURL(sequenceID: sequenceID).appendingPathComponent(name),
            options: .atomic
        )
    }

    static func writeEffectivenessFile(sequenceID: UUID, name: String, data: Data) throws {
        guard !data.isEmpty else { return }
        try prepare(sequenceID: sequenceID)
        try FileManager.default.createDirectory(
            at: effectivenessDirectoryURL(sequenceID: sequenceID),
            withIntermediateDirectories: true
        )
        try data.write(
            to: effectivenessDirectoryURL(sequenceID: sequenceID).appendingPathComponent(name),
            options: .atomic
        )
    }

    private static func folderZipEntries(sequenceID: UUID, folder: String) -> [ProductCameraAdaptiveBracketStoreEntry] {
        let root = directoryURL(sequenceID: sequenceID).appendingPathComponent(folder, isDirectory: true)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return [] }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ProductCameraAdaptiveBracketStoreEntry(
                path: zipPrefix(path: "\(folder)/\(url.lastPathComponent)"),
                data: data
            )
        }
    }

    private static func debugZipEntries(sequenceID: UUID) -> [ProductCameraAdaptiveBracketStoreEntry] {
        let root = debugDirectoryURL(sequenceID: sequenceID)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return [] }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ProductCameraAdaptiveBracketStoreEntry(
                path: zipPrefix(path: "\(debugFolderName)/\(url.lastPathComponent)"),
                data: data
            )
        }
    }

    private static func qualityZipEntries(sequenceID: UUID) -> [ProductCameraAdaptiveBracketStoreEntry] {
        let root = qualityDirectoryURL(sequenceID: sequenceID)
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: root,
            includingPropertiesForKeys: nil
        ) else { return [] }
        return files.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let data = try? Data(contentsOf: url) else { return nil }
            return ProductCameraAdaptiveBracketStoreEntry(
                path: zipPrefix(path: "\(qualityFolderName)/\(url.lastPathComponent)"),
                data: data
            )
        }
    }

    static func expectedZipPaths(producedFusedJPEG _: Bool, hasAnalysis: Bool) -> [String] {
        guard hasAnalysis else { return [] }
        return [
            zipPrefix(path: bestSingleFileName),
            zipPrefix(path: alignmentFileName),
            zipPrefix(path: analysisFileName)
        ]
    }

    private struct AlignmentRecord: Codable {
        var captureID: UUID
        var method: String
        var translationProxyX: Double
        var translationProxyY: Double
        var translationWorkingX: Double
        var translationWorkingY: Double
        var residualBefore: Double
        var residualAfter: Double
        var edgeAgreement: Double
        var inlierCoverage: Double
        var confidence: Double
        var accepted: Bool
        var rejectionReason: String?
    }
}
#endif
