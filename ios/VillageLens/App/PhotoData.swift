import ImageIO
import UIKit

enum PhotoData {
    private static let maxImportBytes = 50 * 1024 * 1024

    static func readFile(_ url: URL) throws -> Data {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        var coordinationError: NSError?
        var result: Result<Data, Error>?
        NSFileCoordinator().coordinate(
            readingItemAt: url, options: .withoutChanges, error: &coordinationError
        ) { file in
            result = Result {
                let handle = try FileHandle(forReadingFrom: file)
                defer { try? handle.close() }
                guard let data = try handle.read(upToCount: maxImportBytes + 1), !data.isEmpty else {
                    throw VillageError.invalidImage
                }
                guard data.count <= maxImportBytes else {
                    throw CocoaError(.fileReadTooLarge)
                }
                return data
            }
        }
        if let result { return try result.get() }
        if let coordinationError { throw coordinationError }
        throw VillageError.invalidImage
    }

    static func preview(_ data: Data, maxPixelSize: Int = 2400) throws -> UIImage {
        try preview(CGImageSourceCreateWithData(data as CFData, nil), maxPixelSize: maxPixelSize)
    }

    static func sharedJPEG(from url: URL, maxPixelSize: Int) throws -> Data {
        try jpeg(preview(CGImageSourceCreateWithURL(url as CFURL, nil), maxPixelSize: maxPixelSize))
    }

    private static func preview(_ source: CGImageSource?, maxPixelSize: Int) throws -> UIImage {
        guard let source,
            let thumbnail = CGImageSourceCreateThumbnailAtIndex(
                source, 0,
                [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
                    kCGImageSourceShouldCacheImmediately: true,
                ] as CFDictionary)
        else {
            throw VillageError.invalidImage
        }
        let image = UIImage(cgImage: thumbnail)
        switch thumbnail.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return image
        default: break
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let bounds = CGRect(origin: .zero, size: image.size)
        return UIGraphicsImageRenderer(size: image.size, format: format).image { context in
            UIColor.white.setFill()
            context.fill(bounds)
            image.draw(in: bounds)
        }
    }

    static func jpeg(_ image: UIImage) throws -> Data {
        guard let data = image.jpegData(compressionQuality: 0.86) else {
            throw VillageError.invalidImage
        }
        return data
    }
}
