import Foundation
import ImageIO
import SwiftData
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

    /// Stores a photo from the camera or the photo library, already reduced.
    /// It expects JPEG, so the file name matches the content.
    static func importPhoto(_ jpeg: Data, date: Date = .now) throws -> (filename: String, data: Data) {
        let data = reducedImageData(jpeg) ?? jpeg
        let day = date.formatted(.iso8601.year().month().day())
        let filename = "\(UUID().uuidString)-Beleg-\(day).jpg"
        try data.write(to: receiptDirectory().appendingPathComponent(filename), options: .atomic)
        return (filename, data)
    }

    /// The name without the ID that keeps stored files apart.
    nonisolated static func displayName(for filename: String) -> String {
        let parts = filename.split(separator: "-", maxSplits: 5, omittingEmptySubsequences: false)
        guard parts.count == 6, UUID(uuidString: parts[0..<5].joined(separator: "-")) != nil,
              !parts[5].isEmpty else { return filename }
        return String(parts[5])
    }

    /// Whether a stored name stays a plain file name inside the receipt
    /// folder. Names arrive from other devices, shared areas and backups,
    /// so one like `../x` must never reach the file system. Every name the
    /// app has ever written passes: `<UUID>-<original name>` and
    /// `<UUID>-Beleg-<day>.jpg`.
    nonisolated static func isSafeFilename(_ filename: String) -> Bool {
        !filename.isEmpty
            && filename != "."
            && filename != ".."
            && !filename.contains("/")
            && !filename.contains("\0")
    }

    /// A name that can be written to disk. Safe names stay as they are.
    nonisolated static func safeFilename(_ filename: String) -> String {
        guard !isSafeFilename(filename) else { return filename }
        let cleaned = filename
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\0", with: "")
        return isSafeFilename(cleaned) ? cleaned : "Beleg"
    }

    nonisolated static func url(for filename: String) -> URL? {
        guard isSafeFilename(filename), let directory = try? receiptDirectory() else { return nil }
        let url = directory.appendingPathComponent(filename, isDirectory: false)
        // Belt and braces: the result has to sit directly in the folder.
        guard url.standardizedFileURL.deletingLastPathComponent().path
            == directory.standardizedFileURL.path else { return nil }
        return url
    }

    /// Deletes a stored receipt file. Names outside the folder are ignored.
    nonisolated static func removeFile(named filename: String) {
        guard let url = url(for: filename),
              FileManager.default.fileExists(atPath: url.path) else { return }
        try? FileManager.default.removeItem(at: url)
    }

    /// Deletes the stored file when no booking refers to it any more. When in
    /// doubt (the count fails), the file stays.
    static func removeFileIfUnused(named filename: String, in context: ModelContext) {
        let descriptor = FetchDescriptor<Transaction>(
            predicate: #Predicate { $0.receiptFilename == filename }
        )
        guard let count = try? context.fetchCount(descriptor), count == 0 else { return }
        removeFile(named: filename)
    }

    nonisolated static func data(for filename: String) -> Data? {
        guard let url = url(for: filename) else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Receipt bytes that travel to the account. Photos from the camera are
    /// several MB each and count against the storage of the account. Images
    /// are therefore downscaled; PDFs and unreadable files are returned
    /// unchanged.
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
        let url = directory.appendingPathComponent(safeFilename(filename), isDirectory: false)
        // Called while a view is drawn: an equal file is not written again.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == data.count {
            return url
        }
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
