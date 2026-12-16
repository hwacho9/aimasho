import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct PhotoDraft: Sendable {
    let source: String
    let minute: Int
    let person: Int
}

/// A selection is kept in memory until the user confirms the import.
struct PreparedPhoto: Sendable {
    let jpeg: Data
    let minute: Int?
    let thumbnail: CGImage
}

enum PhotoFiles {
    private enum Resolution: Int, CaseIterable {
        case full = 1800
        case preview = 420

        func key(_ source: String) -> NSString {
            "\(rawValue):\(source)" as NSString
        }
    }

    private static let cache: NSCache<NSString, CGImage> = {
        let cache = NSCache<NSString, CGImage>()
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()

    private static var folder: URL {
        URL.applicationSupportDirectory
            .appending(path: "Aimasho", directoryHint: .isDirectory)
            .appending(path: "Photos", directoryHint: .isDirectory)
    }

    private static func importedFile(_ name: String) -> URL? {
        guard name.hasSuffix(".jpg"), UUID(uuidString: String(name.dropLast(4))) != nil else { return nil }
        return folder.appendingPathComponent(name)
    }

    static func image(_ source: String) -> Image? {
        image(source, size: .full)
    }

    /// Calendar cells and album covers should not decode a full diary spread.
    static func preview(_ source: String) -> Image? {
        image(source, size: .preview)
    }

    private static func image(_ source: String, size: Resolution) -> Image? {
        let key = size.key(source)
        if let cached = cache.object(forKey: key) {
            return Image(decorative: cached, scale: 1)
        }
        guard let url = importedFile(source) ?? Resources.url(source, "jpg"),
              let file = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = thumbnail(from: file, size: size.rawValue) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return Image(decorative: image, scale: 1)
    }

    /// Return only the normalized JPEG kept by this app, never an arbitrary file URL.
    static func storedJPEG(_ source: String) throws -> Data {
        guard let url = importedFile(source) else { throw CocoaError(.fileReadNoSuchFile) }
        return try Data(contentsOf: url)
    }

    static func write(_ photo: PreparedPhoto) throws -> String {
        let name = UUID().uuidString + ".jpg"
        let directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try photo.jpeg.write(to: directory.appendingPathComponent(name), options: .atomic)
        return name
    }

    static func remove(_ source: String) {
        guard let url = importedFile(source) else { return }
        for size in Resolution.allCases { cache.removeObject(forKey: size.key(source)) }
        try? FileManager.default.removeItem(at: url)
    }

    static func prepare(_ data: Data) throws -> PreparedPhoto {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil),
              let photo = thumbnail(from: file, size: Resolution.full.rawValue),
              let preview = thumbnail(from: file, size: 180) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        // Drawing a new raster strips source metadata, including location, before JPEG encoding.
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: photo.width, height: photo.height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw CocoaError(.fileReadCorruptFile) }
        let bounds = CGRect(x: 0, y: 0, width: photo.width, height: photo.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        context.draw(photo, in: bounds)
        let output = NSMutableData()
        guard let raster = context.makeImage(),
              let writer = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw CocoaError(.fileWriteUnknown) }
        let options = [kCGImageDestinationLossyCompressionQuality: 0.89] as CFDictionary
        CGImageDestinationAddImage(writer, raster, options)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        return PreparedPhoto(jpeg: output as Data, minute: captureMinute(from: file), thumbnail: preview)
    }

    private static func thumbnail(from file: CGImageSource, size: Int) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: size,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(file, 0, options as CFDictionary)
    }

    // Preserve the camera's wall clock irrespective of the user's current time zone.
    private static func captureMinute(from file: CGImageSource) -> Int? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return nil }
        let parts = original.split(separator: " ")
        guard parts.count == 2 else { return nil }
        let time = parts[1].split(separator: ":")
        guard time.count == 3, let h = Int(time[0]), let m = Int(time[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return nil }
        return h * 60 + m
    }
}

extension PhotoFiles {
    /// Bound the network copy without replacing the high-resolution image on the sender.
    static func sharingJPEG(_ source: String) throws -> Data {
        let jpeg = try storedJPEG(source)
        if jpeg.count <= 700_000 { return jpeg }
        guard let file = CGImageSourceCreateWithData(jpeg as CFData, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for size in [1400, 1080, 800, 560] {
            guard let image = thumbnail(from: file, size: size) else { break }
            let output = NSMutableData()
            guard let writer = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
            ) else { break }
            CGImageDestinationAddImage(writer, image, [kCGImageDestinationLossyCompressionQuality: 0.78] as CFDictionary)
            if CGImageDestinationFinalize(writer), output.length <= 700_000 { return output as Data }
        }
        throw DiaryServiceError.limit
    }
}
