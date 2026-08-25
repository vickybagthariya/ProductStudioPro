import Foundation
import ImageIO
import UIKit

struct ProductCameraSourceImage: Equatable {
    var image: UIImage
    var encodedByteCount: Int
    var encodedPixelWidth: Int
    var encodedPixelHeight: Int
    var jpegOrientation: CGImagePropertyOrientation?

    var pixelSize: CGSize {
        CGSize(width: encodedPixelWidth, height: encodedPixelHeight)
    }

    static func == (lhs: ProductCameraSourceImage, rhs: ProductCameraSourceImage) -> Bool {
        lhs.encodedByteCount == rhs.encodedByteCount
            && lhs.encodedPixelWidth == rhs.encodedPixelWidth
            && lhs.encodedPixelHeight == rhs.encodedPixelHeight
            && lhs.jpegOrientation == rhs.jpegOrientation
            && lhs.image.size == rhs.image.size
            && lhs.image.imageOrientation == rhs.image.imageOrientation
    }
}

enum ProductCameraFoundationImageIO {
    static let thumbnailMaxLongEdge = 512
    static let analysisProxyMaxLongEdge = 1024
    static let contactSheetMaxLongEdge = 256

    struct EncodedInfo: Equatable {
        var pixelWidth: Int
        var pixelHeight: Int
        var byteCount: Int
    }

    /// Production source contract: `UIImage` with EXIF orientation applied.
    /// No extra rotation, mirror, or resize is applied here.
    static func sourceImage(from data: Data) -> UIImage? {
        UIImage(data: data)
    }

    static func sourceImageContract(from data: Data) -> ProductCameraSourceImage? {
        guard let image = sourceImage(from: data) else { return nil }
        let info = encodedInfo(from: data)
        return ProductCameraSourceImage(
            image: image,
            encodedByteCount: data.count,
            encodedPixelWidth: info?.pixelWidth ?? Int(image.size.width * image.scale),
            encodedPixelHeight: info?.pixelHeight ?? Int(image.size.height * image.scale),
            jpegOrientation: jpegOrientation(from: data)
        )
    }

    /// Reads encoded pixel size without a full-resolution decode.
    static func encodedInfo(from data: Data) -> EncodedInfo? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        guard width > 0, height > 0 else { return nil }
        return EncodedInfo(pixelWidth: width, pixelHeight: height, byteCount: data.count)
    }

    /// ImageIO thumbnail only. Does not retain a full-resolution UIImage/CGImage/CIImage.
    static func boundedThumbnail(from data: Data, maxLongEdge: Int = thumbnailMaxLongEdge) -> UIImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            let longest = max(width, height, 1)
            let maxPL = min(max(maxLongEdge, 1), longest)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPL
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cg, scale: 1, orientation: .up)
        }
    }

    /// Bounded ImageIO proxy for Gate 3A analysis. Does not decode the full-resolution JPEG.
    static func analysisProxyCGImage(from data: Data, maxLongEdge: Int = analysisProxyMaxLongEdge) -> CGImage? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
                return nil
            }
            let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let width = (props?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
            let height = (props?[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
            let longest = max(width, height, 1)
            let maxPL = min(max(maxLongEdge, 1), longest)
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPL
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
    }

    /// Gate 3B working decode. ImageIO JPEG has no efficient region decode that also
    /// applies `CreateThumbnailWithTransform`, so fusion never calls
    /// `CGImageSourceCreateImageAtIndex` on a full 4032×3024 frame. The bounded
    /// alternative is this thumbnail (max long edge 3072 for render, 512 for registration).
    static func workingProxyCGImage(from data: Data, maxLongEdge: Int) -> CGImage? {
        analysisProxyCGImage(from: data, maxLongEdge: maxLongEdge)
    }

    static func jpegOrientation(from data: Data) -> CGImagePropertyOrientation? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else {
            return nil
        }
        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        guard let raw = (props?[kCGImagePropertyOrientation] as? NSNumber)?.intValue,
              let orientation = CGImagePropertyOrientation(rawValue: UInt32(raw)) else {
            return nil
        }
        return orientation
    }

    static func encodeJPEG(
        cgImage: CGImage,
        quality: Double = 0.9,
        orientation: CGImagePropertyOrientation? = nil
    ) -> Data? {
        encode(cgImage: cgImage, uti: "public.jpeg" as CFString, quality: quality, orientation: orientation)
    }

    static func encodePNG(cgImage: CGImage) -> Data? {
        encode(cgImage: cgImage, uti: "public.png" as CFString, quality: nil)
    }

    private static func encode(
        cgImage: CGImage,
        uti: CFString,
        quality: Double?,
        orientation: CGImagePropertyOrientation? = nil
    ) -> Data? {
        let dest = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(dest, uti, 1, nil) else { return nil }
        var options: [CFString: Any] = [:]
        if let quality {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        if let orientation {
            options[kCGImagePropertyOrientation] = orientation.rawValue
        }
        CGImageDestinationAddImage(destination, cgImage, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return dest as Data
    }
}
