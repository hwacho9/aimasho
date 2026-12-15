import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Aimasho

final class PhotoImportTests: XCTestCase {
    func testCaptureTimeIsLocalAndImportedPixelsDoNotContainSourceMetadata() throws {
        let input = try jpeg(properties: [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:08:29 15:07:13"
            ],
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 35.2,
                kCGImagePropertyGPSLatitudeRef: "N"
            ]
        ])
        let original = try metadata(input)
        XCTAssertNotNil(original[kCGImagePropertyGPSDictionary], "The fixture must include GPS data")

        let output = try PhotoFiles.prepare(input)
        XCTAssertEqual(output.minute, 15 * 60 + 7)
        let clean = try metadata(output.jpeg)
        XCTAssertNil(clean[kCGImagePropertyGPSDictionary])
        let exif = clean[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
    }

    func testOrientationIsBakedIntoBothResizedImageAndThumbnail() throws {
        let input = try jpeg(width: 2400, height: 1200, properties: [kCGImagePropertyOrientation: 6])
        let output = try PhotoFiles.prepare(input)
        let clean = try metadata(output.jpeg)
        XCTAssertEqual(clean[kCGImagePropertyPixelWidth] as? Int, 900)
        XCTAssertEqual(clean[kCGImagePropertyPixelHeight] as? Int, 1800)
        XCTAssertEqual((clean[kCGImagePropertyOrientation] as? Int) ?? 1, 1)
        XCTAssertLessThan(output.thumbnail.width, output.thumbnail.height)
        XCTAssertLessThanOrEqual(output.thumbnail.height, 180)
    }

    func testPhotosWithoutCaptureTimeAllowManualEntryAndUnreadableDataFails() throws {
        let output = try PhotoFiles.prepare(jpeg())
        XCTAssertNil(output.minute)
        XCTAssertThrowsError(try PhotoFiles.prepare(Data([0x01, 0x02, 0x03])))
    }

    private func jpeg(
        width: Int = 60, height: Int = 40, properties: [CFString: Any] = [:]
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(gray: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(
            data, UTType.jpeg.identifier as CFString, 1, nil
        ))
        CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    private func metadata(_ data: Data) throws -> [CFString: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    }
}
