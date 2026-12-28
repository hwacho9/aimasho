import ImageIO
import SwiftUI
import UniformTypeIdentifiers
import XCTest
@testable import Aimasho

final class PhotoImportTests: XCTestCase {
    func testCropKeepsCameraCalendarDayEvenAfterRemovingOriginalMetadata() throws {
        let data = try jpeg(properties: [
            kCGImagePropertyExifDictionary: [
                kCGImagePropertyExifDateTimeOriginal: "2026:12:29 00:32:05",
                kCGImagePropertyExifOffsetTimeOriginal: "+09:00"
            ]
        ])
        let photo = try PhotoFiles.prepare(data)
        let cropped = try PhotoFiles.cropped(photo, using: PhotoCrop(aspect: .square))
        XCTAssertEqual(cropped.minute, 32)
        XCTAssertEqual(try XCTUnwrap(cropped.captureDay), ISO8601DateFormatter().date(from: "2026-12-29T00:00:00Z"))
        XCTAssertNil(try PhotoFiles.prepare(cropped.jpeg).captureDay)
        XCTAssertNil(try PhotoFiles.prepare(jpeg()).captureDay)
    }

    func testSelectedPhotoProvidesOnlyARoundedLocationHintAndKeepsItThroughCrop() throws {
        let input = try jpeg(width: 260, height: 160, properties: [
            kCGImagePropertyGPSDictionary: [
                kCGImagePropertyGPSLatitude: 33.8647, kCGImagePropertyGPSLatitudeRef: "S",
                kCGImagePropertyGPSLongitude: 151.2068, kCGImagePropertyGPSLongitudeRef: "E"
            ]
        ])
        XCTAssertNil(try PhotoFiles.prepare(input).placeHint)
        let photo = try PhotoFiles.prepare(input, includePlaceHint: true)
        let hint = try XCTUnwrap(photo.placeHint)
        XCTAssertEqual(hint.latitude, -33.86, accuracy: 0.0001)
        XCTAssertEqual(hint.longitude, 151.21, accuracy: 0.0001)
        let cropped = try PhotoFiles.cropped(photo, using: PhotoCrop(aspect: .square))
        XCTAssertEqual(cropped.placeHint, hint)
        XCTAssertNil(try metadata(photo.jpeg)[kCGImagePropertyGPSDictionary])
        XCTAssertNil(try metadata(cropped.jpeg)[kCGImagePropertyGPSDictionary])
        let source = try PhotoFiles.write(cropped)
        defer { PhotoFiles.remove(source) }
        XCTAssertNil(try metadata(PhotoFiles.sharingJPEG(source))[kCGImagePropertyGPSDictionary])
        XCTAssertNil(try PhotoFiles.prepare(PhotoFiles.storedJPEG(source), includePlaceHint: true).placeHint)
    }

    func testPhotoPlaceHintsIgnoreIncompleteInvalidAndMissingGPS() throws {
        XCTAssertNil(try PhotoFiles.prepare(jpeg(), includePlaceHint: true).placeHint)
        var gps: [CFString: Any] = [
            kCGImagePropertyGPSLatitude: 40.7128, kCGImagePropertyGPSLatitudeRef: "N",
            kCGImagePropertyGPSLongitude: 74.006, kCGImagePropertyGPSLongitudeRef: "W"
        ]
        let hint = try XCTUnwrap(PhotoPlaceHint(gps: gps))
        XCTAssertEqual(hint.latitude, 40.71, accuracy: 0.0001)
        XCTAssertEqual(hint.longitude, -74.01, accuracy: 0.0001)
        gps[kCGImagePropertyGPSLongitude] = 74.009
        XCTAssertEqual(PhotoPlaceHint(gps: gps), hint)
        gps[kCGImagePropertyGPSLongitude] = 181
        XCTAssertNil(PhotoPlaceHint(gps: gps))
        gps[kCGImagePropertyGPSLongitude] = 0
        gps[kCGImagePropertyGPSLatitude] = 0
        XCTAssertNil(PhotoPlaceHint(gps: gps))
        gps[kCGImagePropertyGPSLatitude] = 12
        gps[kCGImagePropertyGPSLatitudeRef] = "E"
        XCTAssertNil(PhotoPlaceHint(gps: gps))
        gps[kCGImagePropertyGPSLatitudeRef] = "S"
        gps[kCGImagePropertyGPSLongitudeRef] = nil
        XCTAssertNil(PhotoPlaceHint(gps: gps))
    }

    func testCropClampsPanAndZoomAndDoesNotDriftAfterDraggingPastTheEdge() {
        let size = CGSize(width: 1200, height: 800)
        let crop = PhotoCrop(aspect: .square)
        XCTAssertEqual(crop.rect(in: size), CGRect(x: 200, y: 0, width: 800, height: 800))
        let edge = crop.moved(in: size, by: CGSize(width: -5, height: 5), magnification: 2)
        XCTAssertEqual(edge.rect(in: size), CGRect(x: 800, y: 0, width: 400, height: 400))
        let back = edge.moved(in: size, by: CGSize(width: 0.25, height: -0.25))
        XCTAssertEqual(back.rect(in: size), CGRect(x: 700, y: 100, width: 400, height: 400))
        XCTAssertEqual(back.moved(in: size, magnification: 100).zoom, PhotoCrop.maxZoom)
        XCTAssertEqual(back.moved(in: size, magnification: 0.1).zoom, 1)
    }

    func testDiaryCropUsesUprightPixelsAndKeepsCaptureTimeWithoutMetadata() throws {
        let original = try PhotoFiles.prepare(jpeg(width: 1200, height: 800, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifDateTimeOriginal: "2026:12:19 17:20:10"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 35.2, kCGImagePropertyGPSLatitudeRef: "N"]
        ]))
        XCTAssertEqual(try PhotoFiles.cropped(original, using: PhotoCrop()).jpeg, original.jpeg)
        let photo = try PhotoFiles.cropped(original, using: PhotoCrop(aspect: .landscape, zoom: 2))
        let info = try metadata(photo.jpeg)
        XCTAssertEqual(info[kCGImagePropertyPixelWidth] as? Int, 400)
        XCTAssertEqual(info[kCGImagePropertyPixelHeight] as? Int, 300)
        XCTAssertNil(info[kCGImagePropertyGPSDictionary])
        XCTAssertEqual(photo.minute, 17 * 60 + 20)
        XCTAssertLessThanOrEqual(photo.thumbnail.width, 180)
        XCTAssertGreaterThan(photo.thumbnail.width, photo.thumbnail.height)
    }

    @MainActor
    func testPortraitCropKeepsBothEdgesInWideDiarySlotAndExports() async throws {
        let input = try jpeg(width: 640, height: 480) { context in
            context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 640, height: 48))
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 0, y: 432, width: 640, height: 48))
        }
        let cropped = try PhotoFiles.cropped(PhotoFiles.prepare(input), using: PhotoCrop(aspect: .portrait))
        let portrait = try PhotoFiles.write(cropped)
        defer { PhotoFiles.remove(portrait) }
        let gray = try PhotoFiles.write(PhotoFiles.prepare(jpeg()))
        defer { PhotoFiles.remove(gray) }

        // The first of three pictures occupies the wide slot. Only that picture has colored edges.
        var book = DiaryBook(title: "Day", date: Date(), people: [0])
        book.add([portrait, gray, gray].enumerated().map { DiaryPhoto(source: $0.element, minute: 600 + $0.offset, person: 0) })
        let spread = PhotoSpread(lang: .en, book: book, photos: book.photos, stickers: [],
                                 editing: false, preview: false, drag: nil, action: { _ in })
        let renderer = ImageRenderer(content: spread.frame(width: 360, height: 425))
        try assertBothEdges(XCTUnwrap(renderer.cgImage), "Diary")
        let page = await PrintRecipe.page(lang: .en, book: book, hour: 10).render()
        try assertBothEdges(XCTUnwrap(page?.image), "Page")
        let recap = await PrintRecipe.recap(book: book, frame: .grid).render()
        try assertBothEdges(XCTUnwrap(recap?.image), "Recap")
    }

    @MainActor
    func testPannedZoomKeepsLeftAndRightEdgesInPagePreviewAndTallRecap() async throws {
        // The right half fills the confirmed crop. A reset to the original or a second crop loses an edge.
        let input = try jpeg(width: 1280, height: 960) { context in
            context.setFillColor(red: 1, green: 0, blue: 1, alpha: 1)
            context.fill(CGRect(x: 640, y: 0, width: 64, height: 960))
            context.setFillColor(red: 0, green: 1, blue: 0, alpha: 1)
            context.fill(CGRect(x: 1216, y: 0, width: 64, height: 960))
        }
        let crop = PhotoCrop(aspect: .landscape).moved(in: CGSize(width: 1280, height: 960),
                                                     by: CGSize(width: -1, height: 0), magnification: 2)
        let source = try PhotoFiles.write(PhotoFiles.cropped(PhotoFiles.prepare(input), using: crop))
        defer { PhotoFiles.remove(source) }
        var book = DiaryBook(title: "Day", date: Date(), people: [0])
        book.add([DiaryPhoto(source: source, minute: 600, person: 0)])
        let spread = PhotoSpread(lang: .ko, book: book, photos: book.photos, stickers: [],
                                 editing: false, preview: true, drag: nil, action: { _ in })
        let renderer = ImageRenderer(content: spread.frame(width: 320, height: 249))
        try assertBothEdges(XCTUnwrap(renderer.cgImage), "Page preview")
        let recap = await PrintRecipe.recap(book: book, frame: .film).render()
        try assertBothEdges(XCTUnwrap(recap?.image), "Film recap")
    }

    private func assertBothEdges(_ image: CGImage, _ surface: String) throws {
        // Count saturated pixels instead of relying on exact rotation, tape placement or JPEG values.
        var rgba = [UInt8](repeating: 0, count: 180 * 180 * 4)
        try rgba.withUnsafeMutableBytes { bytes in
            let context = try XCTUnwrap(CGContext(data: bytes.baseAddress, width: 180, height: 180,
                bitsPerComponent: 8, bytesPerRow: 180 * 4, space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue))
            context.draw(image, in: CGRect(x: 0, y: 0, width: 180, height: 180))
        }
        var magenta = 0, green = 0
        for i in stride(from: 0, to: rgba.count, by: 4) {
            let r = rgba[i], g = rgba[i + 1], b = rgba[i + 2]
            if r > 180 && g < 75 && b > 180 { magenta += 1 }
            if r < 75 && g > 180 && b < 75 { green += 1 }
        }
        XCTAssertGreaterThan(magenta, 30, "\(surface) lost the magenta edge")
        XCTAssertGreaterThan(green, 30, "\(surface) lost the green edge")
    }

    func testAvatarCanBeReframedToEitherEndAndStillFitsProfileLimits() throws {
        let input = try jpeg(width: 640, height: 320, split: true)
        let size = CGSize(width: 640, height: 320)
        let crop = PhotoCrop(aspect: .square)
        let left = try PhotoFiles.avatarJPEG(input, using: crop.moved(in: size, by: CGSize(width: 1, height: 0)))
        let right = try PhotoFiles.avatarJPEG(input, using: crop.moved(in: size, by: CGSize(width: -1, height: 0)))
        XCTAssertNotEqual(left, right)
        XCTAssertTrue(PhotoFiles.isAvatarJPEG(left))
        XCTAssertTrue(PhotoFiles.isAvatarJPEG(right))
        XCTAssertThrowsError(try PhotoFiles.avatarJPEG(Data()))
    }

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
        width: Int = 60, height: Int = 40, split: Bool = false, properties: [CFString: Any] = [:],
        draw: ((CGContext) -> Void)? = nil
    ) throws -> Data {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ))
        context.setFillColor(gray: 0.4, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        if split {
            context.setFillColor(gray: 0.9, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        }
        draw?(context)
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
