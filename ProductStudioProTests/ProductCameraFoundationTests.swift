#if DEBUG
import AVFoundation
import UIKit
import XCTest
@testable import ProductStudioPro

final class ProductCameraFoundationTests: XCTestCase {

    func testPhotoCaptureCompletesExactlyOnce() {
        let settings = AVCapturePhotoSettings()
        var completions = 0
        var last: Result<ProductEncodedPhoto, ProductPhotoCaptureError>?
        let capture = ProductPhotoCapture(settings: settings) { _, result in
            completions += 1
            last = result
        }
        let photo = ProductEncodedPhoto(
            id: capture.id,
            data: Data([0xFF, 0xD8, 0xFF]),
            pixelWidth: 64,
            pixelHeight: 48,
            processingElapsedMs: 1,
            captureElapsedMs: 2
        )
        capture.completeForTesting(.success(photo))
        capture.completeForTesting(.failure(.missingEncodedData))
        XCTAssertEqual(completions, 1)
        XCTAssertTrue(capture.hasCompleted)
        if case .success(let value) = last {
            XCTAssertEqual(value.pixelWidth, 64)
        } else {
            XCTFail("expected first success to win")
        }
    }

    func testStaleCallbackRejected() {
        let capture = ProductPhotoCapture(settings: AVCapturePhotoSettings()) { _, _ in }
        capture.completeForTesting(.failure(.missingEncodedData))
        XCTAssertTrue(capture.hasCompleted)
        capture.completeForTesting(.failure(.processingFailed("stale")))
        XCTAssertTrue(capture.hasCompleted)
    }

    func testThumbnailIsBoundedAndDoesNotRequireFullDecodeAPI() throws {
        let data = try makeJPEG(width: 1600, height: 1200)
        let info = try XCTUnwrap(ProductCameraFoundationImageIO.encodedInfo(from: data))
        XCTAssertEqual(info.pixelWidth, 1600)
        XCTAssertEqual(info.pixelHeight, 1200)
        let thumb = try XCTUnwrap(ProductCameraFoundationImageIO.boundedThumbnail(from: data, maxLongEdge: 512))
        XCTAssertLessThanOrEqual(max(thumb.size.width, thumb.size.height), 512)
        XCTAssertGreaterThan(min(thumb.size.width, thumb.size.height), 1)
    }

    func testTemporaryCaptureIsReplacedThenDeleted() throws {
        ProductCameraFoundationStore.deleteLatest()
        let first = Data("first".utf8)
        let second = Data("second".utf8)
        let url1 = try ProductCameraFoundationStore.replaceLatest(with: first)
        XCTAssertEqual(try Data(contentsOf: url1), first)
        let url2 = try ProductCameraFoundationStore.replaceLatest(with: second)
        XCTAssertEqual(url1, url2)
        XCTAssertEqual(ProductCameraFoundationStore.latestData(), second)
        ProductCameraFoundationStore.deleteLatest()
        XCTAssertNil(ProductCameraFoundationStore.latestData())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url2.path))
    }

    func testSelects4032x3024WhenSupportedAndNeverPicks48MP() {
        let supported = [
            CMVideoDimensions(width: 8064, height: 6048),
            CMVideoDimensions(width: 4032, height: 3024),
            CMVideoDimensions(width: 1920, height: 1440)
        ]
        let selected = ProductCaptureService.selectSafe12MPDimensions(from: supported)
        XCTAssertEqual(selected.width, 4032)
        XCTAssertEqual(selected.height, 3024)
        XCTAssertLessThanOrEqual(Int(selected.width) * Int(selected.height), 12_200_000)
    }

    private func makeJPEG(width: Int, height: Int) throws -> Data {
        let bytesPerRow = width * 4
        var pixels = [UInt8](repeating: 180, count: height * bytesPerRow)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ), let cg = ctx.makeImage() else {
            throw NSError(domain: "CameraFoundationTests", code: 1)
        }
        let image = UIImage(cgImage: cg)
        guard let data = image.jpegData(compressionQuality: 0.8) else {
            throw NSError(domain: "CameraFoundationTests", code: 2)
        }
        return data
    }
}
#endif
