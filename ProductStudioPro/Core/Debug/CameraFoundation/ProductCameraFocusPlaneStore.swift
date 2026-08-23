#if DEBUG
import CryptoKit
import Foundation
import os
import UIKit

enum ProductCameraFocusHash {
    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}

struct ProductCameraFocusPlaneShareManifest: Equatable, Codable {
    var schemaVersion: Int
    var generatedAt: Date
    var itemCount: Int
    var checklist: [String: Bool]
    var items: [ProductCameraFocusPlaneRecord]
    var legacyChecklistSemantics: String?
    var testSetKind: String
    var adaptiveSequenceID: UUID?

    static let currentSchemaVersion = 3
    static let legacyReversedChecklistKey = "gate2ReversedFarNearLabels"
}

struct ProductCameraFocusPlaneRecord: Equatable, Codable, Sendable {
    var captureID: UUID
    var timestamp: Date
    var pixelWidth: Int
    var pixelHeight: Int
    var captureMode: String
    var requestedLensPosition: Float?
    var actualLensPosition: Float?
    var settleResult: String
    var settleElapsedMs: Int
    var settleStableMs: Int
    var aeLockRequested: Bool
    var actualExposureMode: String
    var actualWhiteBalanceMode: String
    var iso: Float
    var exposureDurationSeconds: Double
    var whiteBalanceRed: Float
    var whiteBalanceGreen: Float
    var whiteBalanceBlue: Float
    var exposureBias: Float
    var encodedByteSize: Int
    var sha256: String
    var fileName: String
    var legacyCaptureMode: String?
    var legacyFocusSemantics: String?
}

struct ProductCameraShareZipResult: Equatable {
    var url: URL
    var fileCount: Int
    var bytes: Int
    var hashesVerified: Bool
}

enum ProductCameraShareZipError: Error, Equatable {
    case noCaptures
    case sourceHashMismatch(String)
    case zipFailed
    case zipVerifyFailed(String)
    case missingAdaptiveFile(String)

    var debugMessage: String {
        switch self {
        case .noCaptures:
            return "No test captures available."
        case .sourceHashMismatch(let file):
            return "Source hash mismatch for \(file)."
        case .zipFailed:
            return "ZIP creation failed."
        case .zipVerifyFailed(let entry):
            return "ZIP verify failed for \(entry)."
        case .missingAdaptiveFile(let file):
            return "Adaptive export is missing \(file)."
        }
    }
}

/// DEBUG-only rolling set of at most six encoded JPEGs. Never retains decoded full-resolution images.
enum ProductCameraFocusPlaneStore {
    static let maxCount = 6
    static let directoryName = "FocusPlanes"
    static let indexFileName = "index.json"
    static let shareManifestFileName = "camera-foundation-testset.json"
    static let shareZipFileName = "camera-foundation-testset.zip"

    private struct IndexState: Sendable {
        var records: [ProductCameraFocusPlaneRecord] = []
        var loaded = false
    }

    private static let state = OSAllocatedUnfairLock(initialState: IndexState())

    static var directoryURL: URL {
        ProductCameraFoundationStore.directoryURL.appendingPathComponent(directoryName, isDirectory: true)
    }

    static var indexURL: URL {
        directoryURL.appendingPathComponent(indexFileName)
    }

    @discardableResult
    static func append(data: Data, diagnostics: ProductCameraCaptureDiagnostics, photo: ProductEncodedPhoto) throws -> [ProductCameraFocusPlaneRecord] {
        try mutateRecords { records in
            try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
            while records.count >= maxCount, let oldest = records.first {
                let url = directoryURL.appendingPathComponent(oldest.fileName)
                try? FileManager.default.removeItem(at: url)
                records.removeFirst()
            }
            let fileName = "\(photo.id.uuidString).jpg"
            let url = directoryURL.appendingPathComponent(fileName)
            try data.write(to: url, options: .atomic)
            let record = ProductCameraFocusPlaneRecord(
                captureID: photo.id,
                timestamp: Date(),
                pixelWidth: photo.pixelWidth,
                pixelHeight: photo.pixelHeight,
                captureMode: diagnostics.captureMode.rawValue,
                requestedLensPosition: diagnostics.requestedLensPosition,
                actualLensPosition: diagnostics.actualLensPosition,
                settleResult: diagnostics.settleResult.rawValue,
                settleElapsedMs: diagnostics.settleElapsedMs,
                settleStableMs: diagnostics.settleStableMs,
                aeLockRequested: diagnostics.aeLockRequested,
                actualExposureMode: diagnostics.actualExposureMode,
                actualWhiteBalanceMode: diagnostics.actualWhiteBalanceMode,
                iso: diagnostics.iso,
                exposureDurationSeconds: diagnostics.exposureDurationSeconds,
                whiteBalanceRed: diagnostics.whiteBalanceRed,
                whiteBalanceGreen: diagnostics.whiteBalanceGreen,
                whiteBalanceBlue: diagnostics.whiteBalanceBlue,
                exposureBias: diagnostics.exposureBias,
                encodedByteSize: data.count,
                sha256: ProductCameraFocusHash.sha256Hex(data),
                fileName: fileName,
                legacyCaptureMode: nil,
                legacyFocusSemantics: nil
            )
            records.append(record)
            try persistIndex(records)
            if records.count == maxCount {
                ProductCameraFoundationTelemetry.logMemory("AFTER_SIX_COMPARISON_CAPTURES", "count=\(records.count)")
            }
            return records
        }
    }

    static func currentRecords() -> [ProductCameraFocusPlaneRecord] {
        mutateRecords { $0 }
    }

    static func deleteAll() {
        state.withLock { box in
            box.records.removeAll()
            box.loaded = true
        }
        try? FileManager.default.removeItem(at: directoryURL)
    }

    static func capturedModes() -> Set<String> {
        Set(currentRecords().map(\.captureMode))
    }

    static func isFocusComparisonComplete() -> Bool {
        let modes = capturedModes()
        return ProductCameraCaptureMode.checklistModes.allSatisfy { modes.contains($0.rawValue) }
    }

    static func checklistCapturedCount() -> Int {
        let modes = capturedModes()
        return ProductCameraCaptureMode.checklistModes.filter { modes.contains($0.rawValue) }.count
    }

    static func missingChecklistNames() -> [String] {
        let modes = capturedModes()
        return ProductCameraCaptureMode.checklistModes
            .filter { !modes.contains($0.rawValue) }
            .map(\.missingChecklistTitle)
    }

    static func shareChecklist(from modes: Set<String>) -> [String: Bool] {
        Dictionary(uniqueKeysWithValues: ProductCameraCaptureMode.checklistModes.compactMap { mode in
            guard let key = mode.shareChecklistKey else { return nil }
            return (key, modes.contains(mode.rawValue))
        })
    }

    /// Builds a ZIP of exact encoded JPEG bytes plus metadata. Does not decode/re-encode.
    static func makeShareZip() throws -> ProductCameraShareZipResult {
        let records = currentRecords()
        let eligibility = ProductCameraExportEligibility.current(regularItemCount: records.count)
        ProductCameraFoundationTelemetry.logExport("ELIGIBILITY", eligibility.eligibilityLogFields)
        guard eligibility.hasExportableData else {
            ProductCameraFoundationTelemetry.logExport("EXPORT_FAILED", "stage=zip message=No test captures available.")
            throw ProductCameraShareZipError.noCaptures
        }
        ProductCameraFoundationTelemetry.logExport("SOURCE", eligibility.sourceLogFields)
        return try mutateRecords { stored in
        _ = stored
        ProductCameraFoundationTelemetry.logShare("ZIP_BEGIN", "itemCount=\(records.count)")
        var entries: [(path: String, data: Data)] = []
        var hashedRecords: [ProductCameraFocusPlaneRecord] = []
        for record in records {
            let url = directoryURL.appendingPathComponent(record.fileName)
            let data = try Data(contentsOf: url)
            let hash = ProductCameraFocusHash.sha256Hex(data)
            guard data.count == record.encodedByteSize, hash == record.sha256 else {
                ProductCameraFoundationTelemetry.logShare("ZIP_END", "error=source_hash_mismatch file=\(record.fileName)")
                throw ProductCameraShareZipError.sourceHashMismatch(record.fileName)
            }
            var next = record
            next.sha256 = hash
            next.encodedByteSize = data.count
            hashedRecords.append(next)
            entries.append((record.fileName, data))
        }
        let adaptiveID = eligibility.adaptiveSequenceID
        let adaptiveEntries = ProductCameraAdaptiveBracketStore.zipEntries(for: adaptiveID)
        if let adaptiveID {
            let validation = ProductCameraAdaptiveBracketStore.fileValidation(
                sequenceID: adaptiveID,
                entries: adaptiveEntries
            )
            ProductCameraFoundationTelemetry.logExport(
                "FILE_VALIDATION",
                "expected=\(validation.expected) found=\(validation.found) missing=[\(validation.missing.joined(separator: ","))]"
            )
            if let missing = validation.missing.first {
                throw ProductCameraShareZipError.missingAdaptiveFile(missing)
            }
        }
        for entry in adaptiveEntries {
            entries.append((entry.path, entry.data))
        }
        let sourceType = eligibility.sourceType ?? .regularOnly
        let modes = Set(hashedRecords.map(\.captureMode))
        let manifest = ProductCameraFocusPlaneShareManifest(
            schemaVersion: ProductCameraFocusPlaneShareManifest.currentSchemaVersion,
            generatedAt: Date(),
            itemCount: hashedRecords.count,
            checklist: shareChecklist(from: modes),
            items: hashedRecords,
            legacyChecklistSemantics: nil,
            testSetKind: sourceType.rawValue,
            adaptiveSequenceID: adaptiveID
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let manifestData = try encoder.encode(manifest)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let manifestURL = directoryURL.appendingPathComponent(shareManifestFileName)
        try manifestData.write(to: manifestURL, options: .atomic)
        entries.append((shareManifestFileName, manifestData))
        let zipURL = directoryURL.appendingPathComponent(shareZipFileName)
        try? FileManager.default.removeItem(at: zipURL)
        guard ZipArchiveWriter.makeZip(entries: entries, zipDestination: zipURL) else {
            ProductCameraFoundationTelemetry.logShare("ZIP_END", "error=zip_failed")
            throw ProductCameraShareZipError.zipFailed
        }
        let extracted = try ProductCameraStoredZip.extract(zipURL)
        for (path, data) in entries {
            guard let copied = extracted[path], copied == data else {
                ProductCameraFoundationTelemetry.logShare("ZIP_END", "error=zip_verify_failed entry=\(path)")
                throw ProductCameraShareZipError.zipVerifyFailed(path)
            }
            if path.hasSuffix(".jpg"), let record = hashedRecords.first(where: { $0.fileName == path }) {
                let hash = ProductCameraFocusHash.sha256Hex(copied)
                guard hash == record.sha256, copied.count == record.encodedByteSize else {
                    ProductCameraFoundationTelemetry.logShare("ZIP_END", "error=zip_hash_mismatch entry=\(path)")
                    throw ProductCameraShareZipError.zipVerifyFailed(path)
                }
            }
        }
        let bytes = (try? FileManager.default.attributesOfItem(atPath: zipURL.path)[.size] as? Int) ?? 0
        ProductCameraFoundationTelemetry.logShare(
            "ZIP_END",
            "files=\(entries.count) bytes=\(bytes) hashesVerified=true"
        )
        return ProductCameraShareZipResult(url: zipURL, fileCount: entries.count, bytes: bytes, hashesVerified: true)
        }
    }

    static var exportDirectoryURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("CameraFoundationExports", isDirectory: true)
    }

    /// Copies verified ZIP bytes into a stable Documents URL. Closes all handles before return.
    static func stageZipForDocumentExport(_ zipURL: URL) throws -> ProductCameraStagedExport {
        let sourceData = try Data(contentsOf: zipURL)
        guard !sourceData.isEmpty else {
            throw ProductCameraShareZipError.zipFailed
        }
        let sourceHash = ProductCameraFocusHash.sha256Hex(sourceData)
        try FileManager.default.createDirectory(at: exportDirectoryURL, withIntermediateDirectories: true)
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        let dest = exportDirectoryURL.appendingPathComponent("camera-foundation-testset-\(stamp).zip")
        try sourceData.write(to: dest, options: .atomic)
        guard FileManager.default.fileExists(atPath: dest.path),
              FileManager.default.isReadableFile(atPath: dest.path) else {
            throw ProductCameraShareZipError.zipFailed
        }
        let stagedData = try Data(contentsOf: dest)
        let stagedHash = ProductCameraFocusHash.sha256Hex(stagedData)
        let bytes = stagedData.count
        guard bytes == sourceData.count, bytes > 0, stagedHash == sourceHash else {
            ProductCameraFoundationTelemetry.logExport(
                "EXPORT_FAILED",
                "stage=stage domain=ProductCameraShareZipError code=hash message=staged_hash_mismatch"
            )
            throw ProductCameraShareZipError.zipVerifyFailed(dest.lastPathComponent)
        }
        ProductCameraFoundationTelemetry.logExport(
            "STAGED",
            "path=\(dest.path) bytes=\(bytes) readable=true hashVerified=true"
        )
        return ProductCameraStagedExport(url: dest, bytes: bytes, sha256: stagedHash)
    }

    static func stagedExportIsValid(_ staged: ProductCameraStagedExport) -> Bool {
        guard FileManager.default.fileExists(atPath: staged.url.path),
              FileManager.default.isReadableFile(atPath: staged.url.path) else {
            return false
        }
        guard let data = try? Data(contentsOf: staged.url), data.count == staged.bytes, data.count > 0 else {
            return false
        }
        return ProductCameraFocusHash.sha256Hex(data) == staged.sha256
    }

    static func deleteStagedExport(_ staged: ProductCameraStagedExport) {
        try? FileManager.default.removeItem(at: staged.url)
    }

    static func clearStagedExports() {
        try? FileManager.default.removeItem(at: exportDirectoryURL)
    }

    static func clearStagedExportZip() {
        clearStagedExports()
    }

    /// File URLs only. Does not decode JPEG pixel data.
    static func shareFileURLs() -> [URL] {
        guard let result = try? makeShareZip() else { return [] }
        return [result.url]
    }

    static func encodedData(for record: ProductCameraFocusPlaneRecord) -> Data? {
        try? Data(contentsOf: directoryURL.appendingPathComponent(record.fileName))
    }

    static func boundedThumbnail(for record: ProductCameraFocusPlaneRecord) -> UIImage? {
        guard let data = encodedData(for: record) else { return nil }
        return ProductCameraFoundationImageIO.boundedThumbnail(from: data)
    }

    private static func mutateRecords<T: Sendable>(_ body: @Sendable (inout [ProductCameraFocusPlaneRecord]) throws -> T) rethrows -> T {
        try state.withLock { box in
            if !box.loaded {
                let loaded = readIndex()
                box.records = loaded.records
                box.loaded = true
                if loaded.didMigrate {
                    try? persistIndex(box.records)
                }
            }
            return try body(&box.records)
        }
    }

    private static func readIndex() -> (records: [ProductCameraFocusPlaneRecord], didMigrate: Bool) {
        guard FileManager.default.fileExists(atPath: indexURL.path),
              let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([ProductCameraFocusPlaneRecord].self, from: data)
        else {
            return ([], false)
        }
        return (decoded, decoded.contains { $0.legacyCaptureMode != nil })
    }

    private static func persistIndex(_ records: [ProductCameraFocusPlaneRecord]) throws {
        let data = try JSONEncoder().encode(records)
        try data.write(to: indexURL, options: .atomic)
    }
}

extension ProductCameraFocusPlaneRecord {
    enum CodingKeys: String, CodingKey {
        case captureID, timestamp, pixelWidth, pixelHeight, captureMode
        case requestedLensPosition, actualLensPosition, settleResult
        case settleElapsedMs, settleStableMs, aeLockRequested
        case actualExposureMode, actualWhiteBalanceMode, iso, exposureDurationSeconds
        case whiteBalanceRed, whiteBalanceGreen, whiteBalanceBlue, exposureBias
        case encodedByteSize, sha256, fileName
        case legacyCaptureMode, legacyFocusSemantics
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        captureID = try container.decode(UUID.self, forKey: .captureID)
        timestamp = try container.decode(Date.self, forKey: .timestamp)
        pixelWidth = try container.decode(Int.self, forKey: .pixelWidth)
        pixelHeight = try container.decode(Int.self, forKey: .pixelHeight)
        let storedMode = try container.decode(String.self, forKey: .captureMode)
        requestedLensPosition = try container.decodeIfPresent(Float.self, forKey: .requestedLensPosition)
        actualLensPosition = try container.decodeIfPresent(Float.self, forKey: .actualLensPosition)
        settleResult = try container.decode(String.self, forKey: .settleResult)
        settleElapsedMs = try container.decode(Int.self, forKey: .settleElapsedMs)
        settleStableMs = try container.decode(Int.self, forKey: .settleStableMs)
        aeLockRequested = try container.decode(Bool.self, forKey: .aeLockRequested)
        actualExposureMode = try container.decode(String.self, forKey: .actualExposureMode)
        actualWhiteBalanceMode = try container.decode(String.self, forKey: .actualWhiteBalanceMode)
        iso = try container.decode(Float.self, forKey: .iso)
        exposureDurationSeconds = try container.decode(Double.self, forKey: .exposureDurationSeconds)
        whiteBalanceRed = try container.decode(Float.self, forKey: .whiteBalanceRed)
        whiteBalanceGreen = try container.decode(Float.self, forKey: .whiteBalanceGreen)
        whiteBalanceBlue = try container.decode(Float.self, forKey: .whiteBalanceBlue)
        exposureBias = try container.decode(Float.self, forKey: .exposureBias)
        encodedByteSize = try container.decode(Int.self, forKey: .encodedByteSize)
        sha256 = try container.decode(String.self, forKey: .sha256)
        fileName = try container.decode(String.self, forKey: .fileName)
        let storedLegacyMode = try container.decodeIfPresent(String.self, forKey: .legacyCaptureMode)
        let storedLegacySemantics = try container.decodeIfPresent(String.self, forKey: .legacyFocusSemantics)
        let migration = ProductCameraFocusMath.migrateStoredCaptureMode(
            stored: storedMode,
            requestedLensPosition: requestedLensPosition,
            actualLensPosition: actualLensPosition
        )
        captureMode = migration.canonicalMode?.rawValue ?? storedMode
        legacyCaptureMode = storedLegacyMode ?? migration.legacyCaptureMode
        legacyFocusSemantics = storedLegacySemantics ?? migration.legacyFocusSemantics?.rawValue
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(captureID, forKey: .captureID)
        try container.encode(timestamp, forKey: .timestamp)
        try container.encode(pixelWidth, forKey: .pixelWidth)
        try container.encode(pixelHeight, forKey: .pixelHeight)
        try container.encode(captureMode, forKey: .captureMode)
        try container.encodeIfPresent(requestedLensPosition, forKey: .requestedLensPosition)
        try container.encodeIfPresent(actualLensPosition, forKey: .actualLensPosition)
        try container.encode(settleResult, forKey: .settleResult)
        try container.encode(settleElapsedMs, forKey: .settleElapsedMs)
        try container.encode(settleStableMs, forKey: .settleStableMs)
        try container.encode(aeLockRequested, forKey: .aeLockRequested)
        try container.encode(actualExposureMode, forKey: .actualExposureMode)
        try container.encode(actualWhiteBalanceMode, forKey: .actualWhiteBalanceMode)
        try container.encode(iso, forKey: .iso)
        try container.encode(exposureDurationSeconds, forKey: .exposureDurationSeconds)
        try container.encode(whiteBalanceRed, forKey: .whiteBalanceRed)
        try container.encode(whiteBalanceGreen, forKey: .whiteBalanceGreen)
        try container.encode(whiteBalanceBlue, forKey: .whiteBalanceBlue)
        try container.encode(exposureBias, forKey: .exposureBias)
        try container.encode(encodedByteSize, forKey: .encodedByteSize)
        try container.encode(sha256, forKey: .sha256)
        try container.encode(fileName, forKey: .fileName)
        try container.encodeIfPresent(legacyCaptureMode, forKey: .legacyCaptureMode)
        try container.encodeIfPresent(legacyFocusSemantics, forKey: .legacyFocusSemantics)
    }
}

extension ProductCameraFocusPlaneShareManifest {
    enum CodingKeys: String, CodingKey {
        case schemaVersion, generatedAt, itemCount, checklist, items, legacyChecklistSemantics
        case testSetKind, adaptiveSequenceID
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        generatedAt = try container.decode(Date.self, forKey: .generatedAt)
        itemCount = try container.decode(Int.self, forKey: .itemCount)
        items = try container.decode([ProductCameraFocusPlaneRecord].self, forKey: .items)
        let storedChecklist = try container.decode([String: Bool].self, forKey: .checklist)
        let storedLegacy = try container.decodeIfPresent(String.self, forKey: .legacyChecklistSemantics)
        adaptiveSequenceID = try container.decodeIfPresent(UUID.self, forKey: .adaptiveSequenceID)
        if decodedVersion < 2 {
            schemaVersion = Self.currentSchemaVersion
            checklist = ProductCameraFocusPlaneStore.shareChecklist(from: Set(items.map(\.captureMode)))
            let usedReversedKeys = storedChecklist["far"] != nil || storedChecklist["near"] != nil
            legacyChecklistSemantics = storedLegacy
                ?? (usedReversedKeys ? Self.legacyReversedChecklistKey : nil)
        } else {
            schemaVersion = max(decodedVersion, Self.currentSchemaVersion)
            checklist = storedChecklist
            legacyChecklistSemantics = storedLegacy
        }
        if let kind = try container.decodeIfPresent(String.self, forKey: .testSetKind) {
            testSetKind = kind
        } else if items.isEmpty {
            testSetKind = ProductCameraExportSourceType.adaptiveOnly.rawValue
        } else if adaptiveSequenceID != nil {
            testSetKind = ProductCameraExportSourceType.combined.rawValue
        } else {
            testSetKind = ProductCameraExportSourceType.regularOnly.rawValue
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(generatedAt, forKey: .generatedAt)
        try container.encode(itemCount, forKey: .itemCount)
        try container.encode(checklist, forKey: .checklist)
        try container.encode(items, forKey: .items)
        try container.encodeIfPresent(legacyChecklistSemantics, forKey: .legacyChecklistSemantics)
        try container.encode(testSetKind, forKey: .testSetKind)
        try container.encodeIfPresent(adaptiveSequenceID, forKey: .adaptiveSequenceID)
    }
}

enum ProductCameraStoredZip {
    static func extract(_ zipURL: URL) throws -> [String: Data] {
        let data = try Data(contentsOf: zipURL)
        var offset = 0
        var result: [String: Data] = [:]
        while offset + 30 <= data.count {
            let signature = readUInt32(data, offset)
            guard signature == 0x04034b50 else { break }
            let method = readUInt16(data, offset + 8)
            let compressedSize = Int(readUInt32(data, offset + 18))
            let nameLength = Int(readUInt16(data, offset + 26))
            let extraLength = Int(readUInt16(data, offset + 28))
            let nameStart = offset + 30
            let nameEnd = nameStart + nameLength
            guard nameEnd + extraLength + compressedSize <= data.count else { break }
            let name = String(data: data.subdata(in: nameStart..<nameEnd), encoding: .utf8) ?? ""
            let payloadStart = nameEnd + extraLength
            let payloadEnd = payloadStart + compressedSize
            guard method == 0 else { break }
            result[name] = data.subdata(in: payloadStart..<payloadEnd)
            offset = payloadEnd
        }
        return result
    }

    private static func readUInt16(_ data: Data, _ offset: Int) -> UInt16 {
        UInt16(data[offset]) | UInt16(data[offset + 1]) << 8
    }

    private static func readUInt32(_ data: Data, _ offset: Int) -> UInt32 {
        UInt32(data[offset])
            | UInt32(data[offset + 1]) << 8
            | UInt32(data[offset + 2]) << 16
            | UInt32(data[offset + 3]) << 24
    }
}
#endif
