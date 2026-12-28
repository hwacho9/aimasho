import ImageIO
import SwiftUI
import UniformTypeIdentifiers

struct PhotoDraft: Sendable {
    let source: String
    let minute: Int
    let person: Int
    var place: String?
    var day: Date?
}

/// Only a coarse grid cell survives the picker read. Neither the draft nor its JPEG stores coordinates.
struct PhotoPlaceHint: Hashable, Sendable {
    let latitude: Double
    let longitude: Double

    init?(gps: [CFString: Any]) {
        guard let lat = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
              let lon = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue,
              (0...90).contains(lat), (0...180).contains(lon), lat != 0 || lon != 0,
              let north = gps[kCGImagePropertyGPSLatitudeRef] as? String, north == "N" || north == "S",
              let east = gps[kCGImagePropertyGPSLongitudeRef] as? String, east == "E" || east == "W",
              gps[kCGImagePropertyGPSStatus] as? String != "V" else { return nil }
        latitude = (lat * 100).rounded() / (north == "N" ? 100 : -100)
        longitude = (lon * 100).rounded() / (east == "E" ? 100 : -100)
    }
}

/// A selection is kept in memory until the user confirms the import.
struct PreparedPhoto: Sendable {
    let jpeg: Data
    let minute: Int?
    let thumbnail: CGImage
    let placeHint: PhotoPlaceHint?
    var captureDay: Date?
}

/// The focus is relative to the upright photo, so rotating the device doesn't change the crop.
struct PhotoCrop: Equatable, Sendable {
    enum Aspect: CaseIterable, Sendable { case original, square, landscape, portrait }
    static let maxZoom: CGFloat = 5
    var aspect = Aspect.original
    var zoom: CGFloat = 1
    private(set) var focus = CGPoint(x: 0.5, y: 0.5)

    func rect(in size: CGSize) -> CGRect {
        let ratio: CGFloat = switch aspect {
        case .original: size.width / size.height
        case .square: 1
        case .landscape: 4 / 3
        case .portrait: 3 / 4
        }
        let width = max(1, (min(size.width, size.height * ratio) / zoom).rounded())
        let height = max(1, (min(size.height, size.width / ratio) / zoom).rounded())
        let x = min(size.width - width, max(0, (focus.x * size.width - width / 2).rounded()))
        let y = min(size.height - height, max(0, (focus.y * size.height - height / 2).rounded()))
        return CGRect(x: x, y: y, width: width, height: height)
    }

    // Translation is measured in fractions of the crop frame, not in screen points.
    func moved(in size: CGSize, by translation: CGSize = .zero, magnification: CGFloat = 1) -> Self {
        var next = self
        next.zoom = min(Self.maxZoom, max(1, zoom * magnification))
        let bounds = next.rect(in: size)
        next.focus.x -= translation.width * bounds.width / size.width
        next.focus.y -= translation.height * bounds.height / size.height
        let clamped = next.rect(in: size)
        next.focus = CGPoint(x: clamped.midX / size.width, y: clamped.midY / size.height)
        return next
    }

    func pixels(from image: CGImage) throws -> CGImage {
        let box = rect(in: CGSize(width: image.width, height: image.height))
        guard let result = image.cropping(to: box) else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }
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
        raster(source).map { Image(decorative: $0, scale: 1) }
    }

    /// Calendar cells and album covers should not decode a full diary spread.
    static func preview(_ source: String) -> Image? {
        raster(source, preview: true).map { Image(decorative: $0, scale: 1) }
    }

    /// The cached pixels already include the user's crop and the camera orientation.
    static func raster(_ source: String, preview: Bool = false) -> CGImage? {
        let size: Resolution = preview ? .preview : .full
        let key = size.key(source)
        if let cached = cache.object(forKey: key) {
            return cached
        }
        guard let url = importedFile(source) ?? Resources.url(source, "jpg"),
              let file = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = thumbnail(from: file, size: size.rawValue) else { return nil }
        cache.setObject(image, forKey: key, cost: image.bytesPerRow * image.height)
        return image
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

    static func prepare(_ data: Data, includePlaceHint: Bool = false) throws -> PreparedPhoto {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil),
              let photo = thumbnail(from: file, size: Resolution.full.rawValue),
              let preview = thumbnail(from: file, size: 180) else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any] ?? [:]
        let gps = includePlaceHint ? properties[kCGImagePropertyGPSDictionary] as? [CFString: Any] : nil
        let raster = try rendered(photo, width: photo.width, height: photo.height)
        let stamp = captureStamp(from: properties)
        return PreparedPhoto(jpeg: try encodeJPEG(raster, quality: 0.89), minute: stamp.minute,
                             thumbnail: preview, placeHint: gps.flatMap(PhotoPlaceHint.init(gps:)), captureDay: stamp.day)
    }

    static func cropSource(_ data: Data) throws -> CGImage {
        guard let file = CGImageSourceCreateWithData(data as CFData, nil),
              let image = thumbnail(from: file, size: Resolution.full.rawValue) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return image
    }

    static func cropped(_ photo: PreparedPhoto, using crop: PhotoCrop) throws -> PreparedPhoto {
        guard crop.aspect != .original || crop.zoom > 1 else { return photo }
        let image = try crop.pixels(from: cropSource(photo.jpeg))
        let raster = try rendered(image, width: image.width, height: image.height)
        let jpeg = try encodeJPEG(raster, quality: 0.89)
        guard let file = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let preview = thumbnail(from: file, size: 180) else { throw CocoaError(.fileReadCorruptFile) }
        return PreparedPhoto(jpeg: jpeg, minute: photo.minute, thumbnail: preview, placeHint: photo.placeHint,
                             captureDay: photo.captureDay)
    }

    // Drawing a new raster strips source metadata, including location, before JPEG encoding.
    private static func rendered(_ photo: CGImage, width: Int, height: Int, circular: Bool = false) throws -> CGImage {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else { throw CocoaError(.fileReadCorruptFile) }
        let bounds = CGRect(x: 0, y: 0, width: width, height: height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(bounds)
        if circular {
            // No pixels outside the visible profile circle should be sent to the group.
            context.addEllipse(in: bounds)
            context.clip()
        }
        context.interpolationQuality = .high
        context.draw(photo, in: bounds)
        guard let raster = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return raster
    }

    private static func encodeJPEG(_ raster: CGImage, quality: Double) throws -> Data {
        let output = NSMutableData()
        guard let writer = CGImageDestinationCreateWithData(
                output as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil
              ) else { throw CocoaError(.fileWriteUnknown) }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(writer, raster, options)
        guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
        return output as Data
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
    private static func captureStamp(from properties: [CFString: Any]) -> (day: Date?, minute: Int?) {
        guard let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let original = exif[kCGImagePropertyExifDateTimeOriginal] as? String else { return (nil, nil) }
        let parts = original.split(separator: " ")
        guard parts.count == 2 else { return (nil, nil) }
        let date = parts[0].split(separator: ":")
        var day: Date?
        if date.count == 3, let year = Int(date[0]), let month = Int(date[1]), let number = Int(date[2]) {
            day = DiaryTimeline.day(year: year, month: month, day: number)
        }
        let time = parts[1].split(separator: ":")
        guard time.count == 3, let h = Int(time[0]), let m = Int(time[1]),
              (0..<24).contains(h), (0..<60).contains(m) else { return (day, nil) }
        return (day, h * 60 + m)
    }
}

extension PhotoFiles {
    private static let avatarEdge = 160
    private static let avatarLimit = 24_000

    static func avatarJPEG(_ data: Data, using crop: PhotoCrop = PhotoCrop(aspect: .square)) throws -> Data {
        var profile = crop
        profile.aspect = .square
        let square = try profile.pixels(from: cropSource(data))
        let raster = try rendered(square, width: avatarEdge, height: avatarEdge, circular: true)
        for quality in [0.88, 0.78, 0.65, 0.45] {
            let jpeg = try encodeJPEG(raster, quality: quality)
            if jpeg.count <= avatarLimit { return jpeg }
        }
        throw DiaryServiceError.limit
    }

    static func isAvatarJPEG(_ data: Data) -> Bool { avatarRaster(data) != nil }

    // Validate dimensions before decoding a profile image received from another account.
    static func avatarRaster(_ data: Data) -> CGImage? {
        guard data.count <= avatarLimit, data.starts(with: [0xff, 0xd8]), data.suffix(2).elementsEqual([0xff, 0xd9]),
              let file = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetType(file) as String? == UTType.jpeg.identifier,
              let properties = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
              properties[kCGImagePropertyPixelWidth] as? Int == avatarEdge,
              properties[kCGImagePropertyPixelHeight] as? Int == avatarEdge,
              let raster = CGImageSourceCreateImageAtIndex(file, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
              CGImageSourceGetStatusAtIndex(file, 0) == .statusComplete else { return nil }
        return raster
    }

    /// Bound the network copy without replacing the high-resolution image on the sender.
    static func sharingJPEG(_ source: String) throws -> Data {
        let jpeg = try storedJPEG(source)
        if jpeg.count <= 700_000 { return jpeg }
        guard let file = CGImageSourceCreateWithData(jpeg as CFData, nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        for size in [1400, 1080, 800, 560] {
            guard let image = thumbnail(from: file, size: size) else { break }
            if let data = try? encodeJPEG(image, quality: 0.78), data.count <= 700_000 { return data }
        }
        throw DiaryServiceError.limit
    }
}
