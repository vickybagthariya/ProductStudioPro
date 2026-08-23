#if DEBUG
import XCTest
@testable import ProductStudioPro

final class ProductCameraAdaptiveExportTests: XCTestCase {
    override func tearDown() {
        ProductCameraAdaptiveBracketStore.deleteAll()
        ProductCameraFocusPlaneStore.deleteAll()
        super.tearDown()
    }

    @MainActor
    func testAdaptiveOnlyCompletedSequenceEnablesSaveWithZeroRegularItems() throws {
        let id = try seedExportableAdaptive()
        XCTAssertEqual(ProductCameraFocusPlaneStore.currentRecords().count, 0)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), id)
        let eligibility = ProductCameraExportEligibility.current(regularItemCount: 0)
        XCTAssertTrue(eligibility.adaptiveReady)
        XCTAssertEqual(eligibility.sourceType, .adaptiveOnly)
        XCTAssertTrue(eligibility.hasExportableData)
        let model = ProductCameraFoundationModel()
        XCTAssertTrue(model.canShareTestSet)
        XCTAssertEqual(model.saveControlTitle, "Save Adaptive Test ZIP")
        XCTAssertEqual(model.saveControlStatus, "Save Adaptive Test ZIP")
        let decision = model.requestExport()
        guard case .ready = decision else {
            return XCTFail("Adaptive-only export must be ready, got \(decision)")
        }
    }

    func testAdaptiveOnlyZipContainsEveryExpectedFile() throws {
        let id = try seedExportableAdaptive(roles: [
            .baseline, .nearerFocusPlane, .fartherFocusPlane, .optionalFartherFocusPlane
        ])
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        let extracted = try ProductCameraStoredZip.extract(result.url)
        XCTAssertNotNil(extracted["adaptive-bracket/baseline.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/nearer-1.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/farther-1.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/optional-farther-2.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/bracket-analysis.json"])
        XCTAssertNotNil(extracted["adaptive-bracket/proxy-contact-sheet.jpg"])
        XCTAssertNotNil(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            ProductCameraFocusPlaneShareManifest.self,
            from: try XCTUnwrap(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        )
        XCTAssertEqual(manifest.testSetKind, ProductCameraExportSourceType.adaptiveOnly.rawValue)
        XCTAssertEqual(manifest.adaptiveSequenceID, id)
        XCTAssertEqual(manifest.itemCount, 0)
        XCTAssertEqual(manifest.items.count, 0)
        XCTAssertFalse(manifest.checklist.values.contains(true))
    }

    @MainActor
    func testEmptyRegularStoreAndNoAdaptiveSequenceRemainsUnavailable() {
        let eligibility = ProductCameraExportEligibility.current(regularItemCount: 0)
        XCTAssertFalse(eligibility.hasExportableData)
        let model = ProductCameraFoundationModel()
        XCTAssertFalse(model.canShareTestSet)
        XCTAssertEqual(model.saveControlStatus, "No test captures available")
        XCTAssertEqual(model.requestExport(), .empty)
        XCTAssertEqual(model.lastExportError, "No test captures available.")
    }

    @MainActor
    func testDiagnosticsPendingAdaptiveSequenceShowsPreparingState() {
        let id = UUID()
        ProductCameraAdaptiveBracketStore.setDiagnosticsPackaging(true, sequenceID: id)
        let model = ProductCameraFoundationModel()
        XCTAssertFalse(model.canShareTestSet)
        XCTAssertEqual(model.saveControlStatus, "Preparing fusion…")
        XCTAssertEqual(model.requestExport(), .preparingDiagnostics)
        XCTAssertEqual(model.statusText, "Preparing fusion…")
    }

    func testSequenceBStartDoesNotDestroyPackagingSequenceA() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.coordinator.runsDiagnosticsInline = false
        let started = XCTestExpectation(description: "a-packaging")
        let finished = XCTestExpectation(description: "a-finished")
        let release = DispatchSemaphore(value: 0)
        engine.coordinator.testingHoldDiagnostics = {
            started.fulfill()
            release.wait()
        }
        engine.runThreeFrameSequence()
        wait(for: [started], timeout: 1)
        let a = engine.coordinator.sequenceID
        engine.onDiagnosticsFinished = { id in
            XCTAssertEqual(id, a)
            finished.fulfill()
        }
        XCTAssertTrue(engine.beginAdaptive())
        XCTAssertNotEqual(engine.coordinator.sequenceID, a)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(a).path))
        XCTAssertTrue(ProductCameraAdaptiveBracketStore.shouldContinuePackaging(a))
        release.signal()
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), a)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(a).path))
        engine.close()
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), a)
    }

    func testLatestCompletedSequenceWins() throws {
        let first = try seedExportableAdaptive(roles: [.baseline, .nearerFocusPlane])
        let second = try seedExportableAdaptive(roles: [.baseline, .fartherFocusPlane])
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(first).path))
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        let extracted = try ProductCameraStoredZip.extract(result.url)
        XCTAssertNotNil(extracted["adaptive-bracket/farther-1.jpg"])
        XCTAssertNil(extracted["adaptive-bracket/nearer-1.jpg"])
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            ProductCameraFocusPlaneShareManifest.self,
            from: try XCTUnwrap(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        )
        XCTAssertEqual(manifest.adaptiveSequenceID, second)
    }

    func testFailedCancelledSequenceDoesNotReplacePreviousValidSequence() {
        let engine = ProductCameraAdaptiveBracketEngine()
        engine.runThreeFrameSequence()
        let valid = engine.coordinator.sequenceID
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), valid)
        XCTAssertTrue(engine.beginAdaptive())
        engine.close()
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), valid)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(valid).path))
    }

    func testStaleCallbackCannotReplaceOrDeleteLatestBundle() throws {
        let first = try seedExportableAdaptive(roles: [.baseline])
        let second = try seedExportableAdaptive(roles: [.baseline, .fartherFocusPlane])
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), second)
        try ProductCameraAdaptiveBracketStore.writeContactSheet(
            sequenceID: first,
            data: ProductCameraBracketFixture.sharpJPEG()
        )
        ProductCameraAdaptiveBracketStore.finishPackaging(first, completed: true)
        XCTAssertEqual(ProductCameraAdaptiveBracketStore.exportableSequenceID(), second)
        XCTAssertTrue(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.sequenceURL(second).path))
    }

    func testMissingAdaptiveFileProducesPreciseExportError() throws {
        let id = try seedExportableAdaptive()
        try FileManager.default.removeItem(
            at: ProductCameraAdaptiveBracketStore.sequenceURL(id)
                .appendingPathComponent(ProductCameraAdaptiveBracketStore.contactSheetFileName)
        )
        XCTAssertThrowsError(try ProductCameraFocusPlaneStore.makeShareZip()) { error in
            guard let zipError = error as? ProductCameraShareZipError else {
                return XCTFail("expected ProductCameraShareZipError")
            }
            XCTAssertEqual(
                zipError,
                .missingAdaptiveFile("adaptive-bracket/proxy-contact-sheet.jpg")
            )
            XCTAssertEqual(
                zipError.debugMessage,
                "Adaptive export is missing adaptive-bracket/proxy-contact-sheet.jpg."
            )
        }
    }

    @MainActor
    func testCombinedRegularAndAdaptiveExportStillWorks() throws {
        try appendRegular(mode: .tap, payload: "tap-bytes")
        let adaptiveID = try seedExportableAdaptive(roles: [.baseline, .nearerFocusPlane])
        let result = try ProductCameraFocusPlaneStore.makeShareZip()
        let extracted = try ProductCameraStoredZip.extract(result.url)
        XCTAssertNotNil(extracted["adaptive-bracket/baseline.jpg"])
        XCTAssertNotNil(extracted["adaptive-bracket/bracket-analysis.json"])
        XCTAssertNotNil(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        XCTAssertEqual(extracted.keys.filter { $0.hasSuffix(".jpg") && !$0.contains("adaptive-bracket") }.count, 1)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let manifest = try decoder.decode(
            ProductCameraFocusPlaneShareManifest.self,
            from: try XCTUnwrap(extracted[ProductCameraFocusPlaneStore.shareManifestFileName])
        )
        XCTAssertEqual(manifest.testSetKind, ProductCameraExportSourceType.combined.rawValue)
        XCTAssertEqual(manifest.adaptiveSequenceID, adaptiveID)
        XCTAssertEqual(manifest.itemCount, 1)
        let model = ProductCameraFoundationModel()
        XCTAssertEqual(model.saveControlTitle, "Save Partial Test ZIP (1/5)")
        guard case .needsConfirmation = model.requestExport() else {
            return XCTFail("combined incomplete checklist still confirms")
        }
    }

    func testCloseCleansRetainedDebugBundles() async {
        _ = try? seedExportableAdaptive()
        XCTAssertNotNil(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        let model = await MainActor.run { ProductCameraFoundationModel() }
        await model.closeLab()
        XCTAssertNil(ProductCameraAdaptiveBracketStore.exportableSequenceID())
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraAdaptiveBracketStore.rootURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: ProductCameraFocusPlaneStore.directoryURL.path))
    }

    func testProductionPickerUnchanged() {
        XCTAssertTrue(SystemCameraViewController.self is UIImagePickerControllerDelegate.Type)
        XCTAssertTrue(SystemCameraViewController.self is UINavigationControllerDelegate.Type)
    }

    private func seedExportableAdaptive(
        roles: [ProductCameraBracketRole] = [.baseline, .nearerFocusPlane, .fartherFocusPlane]
    ) throws -> UUID {
        let jpeg = ProductCameraBracketFixture.sharpJPEG()
        let id = UUID()
        try ProductCameraAdaptiveBracketStore.prepareSequence(id)
        var frames: [ProductCameraBracketFrameRecord] = []
        for role in roles {
            _ = try ProductCameraAdaptiveBracketStore.writeFrame(sequenceID: id, role: role, data: jpeg)
            frames.append(frameRecord(role: role, data: jpeg))
        }
        try ProductCameraAdaptiveBracketStore.writeContactSheet(sequenceID: id, data: jpeg)
        try ProductCameraAdaptiveBracketStore.writeAnalysis(
            analysisDocument(id: id, frames: frames, completed: true)
        )
        ProductCameraAdaptiveBracketStore.finishPackaging(id, completed: true)
        return id
    }

    private func frameRecord(role: ProductCameraBracketRole, data: Data) -> ProductCameraBracketFrameRecord {
        ProductCameraBracketFrameRecord(
            captureID: UUID(),
            role: role,
            requestedLensPosition: 0.4,
            actualLensPosition: 0.4,
            settleResult: "settled",
            settleElapsedMs: 1,
            settleStableMs: 1,
            focusLockElapsedMs: 1,
            exposure: ProductCameraBracketExposureSample(
                iso: 64,
                exposureDurationSeconds: 0.01,
                exposureBias: 0,
                whiteBalanceRed: 1,
                whiteBalanceGreen: 1,
                whiteBalanceBlue: 1,
                exposureMode: "locked",
                whiteBalanceMode: "locked"
            ),
            encodedPixelWidth: 96,
            encodedPixelHeight: 72,
            encodedByteSize: data.count,
            sha256: ProductCameraFocusHash.sha256Hex(data),
            fileName: role.fileName,
            metrics: nil,
            motion: nil,
            classification: role == .baseline ? .baseline : .usefulComplement,
            classificationReasons: []
        )
    }

    private func analysisDocument(
        id: UUID,
        frames: [ProductCameraBracketFrameRecord],
        completed: Bool
    ) -> ProductCameraBracketAnalysisDocument {
        ProductCameraBracketAnalysisDocument(
            schemaVersion: ProductCameraBracketAnalysisDocument.currentSchemaVersion,
            policyVersion: 1,
            planningPolicyVersion: 2,
            sequenceID: id,
            deviceIdentifier: "test",
            deviceType: "builtInWideAngleCamera",
            baselineSource: .auto,
            baselinePosition: 0.4,
            focusPoint: "0.50,0.50",
            plannedPositions: frames.map(\.requestedLensPosition),
            actualPositions: frames.map(\.actualLensPosition),
            frames: frames,
            bestSingleCaptureID: frames.first?.captureID,
            bestSingleReason: "baseline",
            beginResidentMB: 200,
            peakResidentMB: 210,
            preCleanupResidentMB: 210,
            postCleanupResidentMB: 205,
            endingResidentMB: 205,
            residentDeltaFromBeginMB: 10,
            userVisibleDurationMs: 4000,
            diagnosticCompletionDurationMs: 200,
            totalDurationMs: 4200,
            cancellationReason: nil,
            fallbackReason: nil,
            completed: completed
        )
    }

    private func appendRegular(mode: ProductCameraCaptureMode, payload: String) throws {
        let data = Data(payload.utf8)
        let photo = ProductEncodedPhoto(
            id: UUID(),
            data: data,
            pixelWidth: 64,
            pixelHeight: 48,
            processingElapsedMs: 1,
            captureElapsedMs: 1
        )
        _ = try ProductCameraFocusPlaneStore.append(
            data: data,
            diagnostics: ProductCameraCaptureDiagnostics(
                captureMode: mode,
                requestedLensPosition: nil,
                actualLensPosition: 0.3,
                settleResult: .settled,
                settleElapsedMs: 1,
                settleStableMs: 1,
                aeLockRequested: false,
                actualExposureMode: "continuousAutoExposure",
                actualWhiteBalanceMode: "continuousAutoWhiteBalance",
                iso: 64,
                exposureDurationSeconds: 0.01,
                whiteBalanceRed: 1,
                whiteBalanceGreen: 1,
                whiteBalanceBlue: 1,
                exposureBias: 0,
                focusMode: "continuousAutoFocus",
                encodedPixelWidth: 64,
                encodedPixelHeight: 48,
                encodedByteSize: data.count,
                sha256: ProductCameraFocusHash.sha256Hex(data)
            ),
            photo: photo
        )
    }
}
#endif
