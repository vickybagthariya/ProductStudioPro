#if DEBUG
import Foundation
import os
import UIKit

struct ProductCameraAdaptiveBracketStoreEntry: Equatable, Sendable {
    var path: String
    var data: Data
}

enum ProductCameraExportSourceType: String, Equatable, Sendable {
    case adaptiveOnly
    case regularOnly
    case combined
}

struct ProductCameraExportEligibility: Equatable, Sendable {
    var regularItemCount: Int
    var adaptiveReady: Bool
    var adaptiveSequenceID: UUID?
    var adaptivePackaging: Bool

    var sourceType: ProductCameraExportSourceType? {
        switch (regularItemCount > 0, adaptiveReady) {
        case (true, true): return .combined
        case (false, true): return .adaptiveOnly
        case (true, false): return .regularOnly
        case (false, false): return nil
        }
    }

    var hasExportableData: Bool { regularItemCount > 0 || adaptiveReady }

    /// Block Save only when Adaptive diagnostics are still packing and nothing else is exportable.
    var blocksSaveForPendingDiagnostics: Bool {
        adaptivePackaging && !adaptiveReady && regularItemCount == 0
    }

    var eligibilityLogFields: String {
        "regularItems=\(regularItemCount) adaptiveReady=\(adaptiveReady) adaptiveSequence=\(adaptiveSequenceID?.uuidString ?? "none")"
    }

    var sourceLogFields: String {
        "type=\(sourceType?.rawValue ?? "none") sequence=\(adaptiveSequenceID?.uuidString ?? "none")"
    }

    static func current(regularItemCount: Int, isPreparing: Bool = false) -> ProductCameraExportEligibility {
        let id = ProductCameraAdaptiveBracketStore.exportableSequenceID()
        return ProductCameraExportEligibility(
            regularItemCount: regularItemCount,
            adaptiveReady: id != nil,
            adaptiveSequenceID: id,
            adaptivePackaging: isPreparing || ProductCameraAdaptiveBracketStore.isDiagnosticsPackaging()
        )
    }
}

/// DEBUG-only adaptive sequence files. Encoded JPEGs only — never decoded full-resolution frames.
/// Rolling policy: retain the latest diagnostics-ready exportable sequence plus the in-progress
/// and still-packaging sequences. Starting a new capture must not delete a packaging or exportable predecessor.
enum ProductCameraAdaptiveBracketStore {
    static let directoryName = "AdaptiveBrackets"
    static let zipFolderName = "adaptive-bracket"
    static let analysisFileName = "bracket-analysis.json"
    static let contactSheetFileName = "proxy-contact-sheet.jpg"
    static let tileMapsDirectoryName = "tile-maps"
    static let maxFrames = 5

    private struct SequenceRecord: Sendable {
        var ordinal: UInt64
        var packaging: Bool
    }

    private struct IndexState: Sendable {
        var exportableSequenceID: UUID?
        var exportableOrdinal: UInt64 = 0
        var inProgressSequenceID: UUID?
        var nextOrdinal: UInt64 = 1
        var sequences: [UUID: SequenceRecord] = [:]
        var loaded = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: IndexState())

    static var rootURL: URL {
        ProductCameraFoundationStore.directoryURL.appendingPathComponent(directoryName, isDirectory: true)
    }

    static func sequenceURL(_ id: UUID) -> URL {
        rootURL.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    static func prepareSequence(_ id: UUID) throws {
        try FileManager.default.createDirectory(at: sequenceURL(id), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: sequenceURL(id).appendingPathComponent(tileMapsDirectoryName, isDirectory: true),
            withIntermediateDirectories: true
        )
        state.withLock { box in
            loadIfNeeded(&box)
            if box.sequences[id] == nil {
                box.sequences[id] = SequenceRecord(ordinal: box.nextOrdinal, packaging: false)
                box.nextOrdinal += 1
            }
            box.inProgressSequenceID = id
        }
        pruneLocked()
    }

    static func writeFrame(sequenceID: UUID, role: ProductCameraBracketRole, data: Data) throws -> URL {
        try prepareSequence(sequenceID)
        let url = sequenceURL(sequenceID).appendingPathComponent(role.fileName)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func writeAnalysis(_ document: ProductCameraBracketAnalysisDocument) throws {
        try FileManager.default.createDirectory(at: sequenceURL(document.sequenceID), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(document)
        let url = sequenceURL(document.sequenceID).appendingPathComponent(analysisFileName)
        try data.write(to: url, options: .atomic)
    }

    static func writeContactSheet(sequenceID: UUID, data: Data) throws {
        try FileManager.default.createDirectory(at: sequenceURL(sequenceID), withIntermediateDirectories: true)
        try data.write(
            to: sequenceURL(sequenceID).appendingPathComponent(contactSheetFileName),
            options: .atomic
        )
    }

    static func writeTileMap(sequenceID: UUID, role: ProductCameraBracketRole, data: Data) throws {
        try FileManager.default.createDirectory(
            at: sequenceURL(sequenceID).appendingPathComponent(tileMapsDirectoryName, isDirectory: true),
            withIntermediateDirectories: true
        )
        try data.write(
            to: sequenceURL(sequenceID)
                .appendingPathComponent(tileMapsDirectoryName, isDirectory: true)
                .appendingPathComponent(role.tileMapName),
            options: .atomic
        )
    }

    static func markCompleted(_ id: UUID) {
        commitExportable(id)
    }

    static func finishPackaging(_ id: UUID, completed: Bool) {
        state.withLock { box in
            loadIfNeeded(&box)
            box.sequences[id]?.packaging = false
            if box.inProgressSequenceID == id {
                box.inProgressSequenceID = nil
            }
        }
        if completed {
            commitExportable(id)
        } else {
            pruneLocked()
        }
    }

    static func setDiagnosticsPackaging(_ packing: Bool, sequenceID: UUID) {
        state.withLock { box in
            loadIfNeeded(&box)
            if box.sequences[sequenceID] == nil {
                box.sequences[sequenceID] = SequenceRecord(ordinal: box.nextOrdinal, packaging: packing)
                box.nextOrdinal += 1
            } else {
                box.sequences[sequenceID]?.packaging = packing
            }
        }
    }

    static func isDiagnosticsPackaging() -> Bool {
        state.withLock { box in
            loadIfNeeded(&box)
            return box.sequences.values.contains(where: \.packaging)
        }
    }

    static func shouldContinuePackaging(_ id: UUID) -> Bool {
        let packaging = state.withLock { box in
            loadIfNeeded(&box)
            return box.sequences[id]?.packaging == true
        }
        return packaging && FileManager.default.fileExists(atPath: sequenceURL(id).path)
    }

    static func exportableSequenceID() -> UUID? {
        state.withLock { box in
            loadIfNeeded(&box)
            return box.exportableSequenceID
        }
    }

    static func completedSequenceID() -> UUID? {
        exportableSequenceID()
    }

    static func deleteSequence(_ id: UUID) {
        try? FileManager.default.removeItem(at: sequenceURL(id))
        state.withLock { box in
            loadIfNeeded(&box)
            box.sequences.removeValue(forKey: id)
            if box.exportableSequenceID == id {
                box.exportableSequenceID = nil
                box.exportableOrdinal = 0
            }
            if box.inProgressSequenceID == id {
                box.inProgressSequenceID = nil
            }
        }
    }

    static func deleteIncomplete(except completed: UUID?) {
        pruneLocked(additionalKeep: completed.map { [$0] } ?? [])
    }

    static func deleteAll() {
        state.withLock { box in
            box.exportableSequenceID = nil
            box.exportableOrdinal = 0
            box.inProgressSequenceID = nil
            box.nextOrdinal = 1
            box.sequences = [:]
            box.loaded = true
        }
        try? FileManager.default.removeItem(at: rootURL)
    }

    static func encodedData(sequenceID: UUID, role: ProductCameraBracketRole) -> Data? {
        try? Data(contentsOf: sequenceURL(sequenceID).appendingPathComponent(role.fileName))
    }

    static func boundedThumbnail(sequenceID: UUID, role: ProductCameraBracketRole) -> UIImage? {
        guard let data = encodedData(sequenceID: sequenceID, role: role) else { return nil }
        return ProductCameraFoundationImageIO.boundedThumbnail(from: data)
    }

    static func zipEntries(for sequenceID: UUID? = nil) -> [ProductCameraAdaptiveBracketStoreEntry] {
        guard let id = sequenceID ?? exportableSequenceID() else { return [] }
        let root = sequenceURL(id)
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        var entries: [ProductCameraAdaptiveBracketStoreEntry] = []
        let roles: [ProductCameraBracketRole] = [
            .baseline,
            .nearerFocusPlane,
            .fartherFocusPlane,
            .optionalNearerFocusPlane,
            .optionalFartherFocusPlane
        ]
        for role in roles {
            let url = root.appendingPathComponent(role.fileName)
            if let data = try? Data(contentsOf: url) {
                entries.append(.init(path: "\(zipFolderName)/\(role.fileName)", data: data))
            }
        }
        let analysisURL = root.appendingPathComponent(analysisFileName)
        if let data = try? Data(contentsOf: analysisURL) {
            entries.append(.init(path: "\(zipFolderName)/\(analysisFileName)", data: data))
        }
        let sheetURL = root.appendingPathComponent(contactSheetFileName)
        if let data = try? Data(contentsOf: sheetURL) {
            entries.append(.init(path: "\(zipFolderName)/\(contactSheetFileName)", data: data))
        }
        let maps = root.appendingPathComponent(tileMapsDirectoryName, isDirectory: true)
        let mapFiles = (try? FileManager.default.contentsOfDirectory(at: maps, includingPropertiesForKeys: nil)) ?? []
        for url in mapFiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            if let data = try? Data(contentsOf: url) {
                entries.append(.init(path: "\(zipFolderName)/\(tileMapsDirectoryName)/\(url.lastPathComponent)", data: data))
            }
        }
        entries.append(contentsOf: ProductCameraFusionStore.zipEntries(sequenceID: id))
        return entries
    }

    static func expectedZipPaths(for document: ProductCameraBracketAnalysisDocument) -> [String] {
        var paths = [
            "\(zipFolderName)/\(analysisFileName)",
            "\(zipFolderName)/\(contactSheetFileName)"
        ]
        for frame in document.frames {
            paths.append("\(zipFolderName)/\(frame.fileName)")
            if frame.metrics != nil {
                paths.append("\(zipFolderName)/\(tileMapsDirectoryName)/\(frame.role.tileMapName)")
            }
        }
        if ProductCameraFusionStore.loadAnalysis(sequenceID: document.sequenceID) != nil {
            paths.append(contentsOf: ProductCameraFusionStore.expectedZipPaths(producedFusedJPEG: false, hasAnalysis: true))
        }
        return paths
    }

    static func fileValidation(
        sequenceID: UUID,
        entries: [ProductCameraAdaptiveBracketStoreEntry]
    ) -> (expected: Int, found: Int, missing: [String]) {
        let analysisURL = sequenceURL(sequenceID).appendingPathComponent(analysisFileName)
        let expected: [String]
        if let data = try? Data(contentsOf: analysisURL),
           let document = try? JSONDecoder().decode(ProductCameraBracketAnalysisDocument.self, from: data) {
            expected = expectedZipPaths(for: document)
        } else {
            expected = ["\(zipFolderName)/\(analysisFileName)"]
        }
        let found = Set(entries.map(\.path))
        let missing = expected.filter { !found.contains($0) }
        return (expected.count, expected.count - missing.count, missing)
    }

    static func loadAnalysis(sequenceID: UUID) -> ProductCameraBracketAnalysisDocument? {
        let url = sequenceURL(sequenceID).appendingPathComponent(analysisFileName)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(ProductCameraBracketAnalysisDocument.self, from: data)
    }

    private static func commitExportable(_ id: UUID) {
        guard isDiagnosticsReady(id) else { return }
        state.withLock { box in
            loadIfNeeded(&box)
            let ordinal = box.sequences[id]?.ordinal ?? 0
            if let current = box.exportableSequenceID, current != id, box.exportableOrdinal >= ordinal {
                return
            }
            box.exportableSequenceID = id
            box.exportableOrdinal = ordinal
            if box.inProgressSequenceID == id {
                box.inProgressSequenceID = nil
            }
        }
        pruneLocked()
    }

    private static func isDiagnosticsReady(_ id: UUID) -> Bool {
        guard let document = loadAnalysis(sequenceID: id), document.completed else { return false }
        let entries = zipEntries(for: id)
        let validation = fileValidation(sequenceID: id, entries: entries)
        return validation.missing.isEmpty
    }

    private static func pruneLocked(additionalKeep: [UUID] = []) {
        let keep: Set<UUID> = state.withLock { box in
            loadIfNeeded(&box)
            var ids = Set(additionalKeep)
            if let exportable = box.exportableSequenceID { ids.insert(exportable) }
            if let inProgress = box.inProgressSequenceID { ids.insert(inProgress) }
            for (id, record) in box.sequences where record.packaging {
                ids.insert(id)
            }
            return ids
        }
        let contents = (try? FileManager.default.contentsOfDirectory(at: rootURL, includingPropertiesForKeys: nil)) ?? []
        for url in contents {
            guard let id = UUID(uuidString: url.lastPathComponent) else { continue }
            if keep.contains(id) { continue }
            try? FileManager.default.removeItem(at: url)
            state.withLock { box in
                box.sequences.removeValue(forKey: id)
                if box.exportableSequenceID == id {
                    box.exportableSequenceID = nil
                    box.exportableOrdinal = 0
                }
                if box.inProgressSequenceID == id {
                    box.inProgressSequenceID = nil
                }
            }
        }
    }

    private static func loadIfNeeded(_ box: inout IndexState) {
        guard !box.loaded else { return }
        box.loaded = true
        if let recovered = newestReadySequenceID() {
            box.exportableSequenceID = recovered
            if box.sequences[recovered] == nil {
                box.sequences[recovered] = SequenceRecord(ordinal: box.nextOrdinal, packaging: false)
                box.nextOrdinal += 1
            }
            box.exportableOrdinal = box.sequences[recovered]?.ordinal ?? 0
        }
    }

    private static func newestReadySequenceID() -> UUID? {
        guard FileManager.default.fileExists(atPath: rootURL.path) else { return nil }
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: rootURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        )) ?? []
        let ranked = contents.compactMap { url -> (UUID, Date)? in
            guard let id = UUID(uuidString: url.lastPathComponent) else { return nil }
            guard isDiagnosticsReady(id) else { return nil }
            let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return (id, date)
        }
        return ranked.max(by: { $0.1 < $1.1 })?.0
    }
}
#endif
