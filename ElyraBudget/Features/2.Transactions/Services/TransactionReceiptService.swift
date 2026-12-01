import Foundation
import ImageIO
import UniformTypeIdentifiers

enum TransactionReceiptService {
    nonisolated private static let directoryName = "TransactionReceipts"

    static func importFile(from url: URL) throws -> String {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let directory = try receiptDirectory()
        let filename = "\(UUID().uuidString)-\(url.lastPathComponent)"
        try FileManager.default.copyItem(at: url, to: directory.appendingPathComponent(filename))
        return filename
    }

    nonisolated static func url(for filename: String) -> URL? {
        try? receiptDirectory().appendingPathComponent(filename)
    }

    nonisolated static func data(for filename: String) -> Data? {
        guard let url = url(for: filename) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Receipt bytes that travel through iCloud. Photos from the camera are
    /// several MB each and count against the iCloud storage of the account
    /// that owns a shared area (and again against the user's own storage via
    /// the SwiftData mirror). Images are therefore downscaled; PDFs and
    /// unreadable files are returned unchanged.
    nonisolated static func syncableData(for filename: String) -> Data? {
        guard let data = data(for: filename) else { return nil }
        return reducedImageData(data) ?? data
    }

    /// The size receipts are kept in: readable, and small enough to store.
    nonisolated static func reducedImageData(_ data: Data) -> Data? {
        downscaledImageData(data, maxPixelSize: 1_600, quality: 0.5)
    }

    nonisolated static func downscaledImageData(
        _ data: Data,
        maxPixelSize: Int,
        quality: Double
    ) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            return nil
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            UTType.jpeg.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(
            destination,
            image,
            [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        )
        guard CGImageDestinationFinalize(destination) else { return nil }
        // Never make a file larger than it already is.
        return output.length < data.count ? output as Data : nil
    }

    static func temporaryURL(for filename: String, data: Data) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ElyraBudgetReceipts", isDirectory: true)
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        let url = directory.appendingPathComponent(filename)
        try data.write(to: url, options: .atomic)
        return url
    }

    nonisolated private static func receiptDirectory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let directory = base.appendingPathComponent(directoryName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
}
