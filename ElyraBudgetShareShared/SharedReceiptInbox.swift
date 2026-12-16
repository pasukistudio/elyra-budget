import Foundation

/// Receipts handed over by the share extension, in the app group of app and
/// extension. Each one lies in a folder of its own, so its name stays as it was.
nonisolated struct SharedReceiptInbox {
    let directory: URL

    init(directory: URL) {
        self.directory = directory
    }

    /// The group is named after the app: "group." and its bundle ID, which the
    /// extension's ID extends by ".share". So the DEV variant has its own.
    init?(bundleID: String? = Bundle.main.bundleIdentifier) {
        guard var id = bundleID else { return nil }
        if id.hasSuffix(".share") { id.removeLast(".share".count) }
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: "group.\(id)"
        ) else { return nil }
        directory = container.appendingPathComponent("ReceiptInbox", isDirectory: true)
    }

    /// Puts a receipt in. It appears complete or not at all.
    func add(_ data: Data, filename: String) throws {
        let manager = FileManager.default
        // The time in front keeps the order without asking for file dates.
        let id = String(format: "%015.3f-", Date().timeIntervalSince1970) + UUID().uuidString
        let partial = directory.appendingPathComponent(".\(id)", isDirectory: true)
        try manager.createDirectory(at: partial, withIntermediateDirectories: true)
        do {
            try data.write(to: partial.appendingPathComponent(filename))
            try manager.moveItem(at: partial, to: directory.appendingPathComponent(id, isDirectory: true))
        } catch {
            try? manager.removeItem(at: partial)
            throw error
        }
    }

    /// The waiting receipts, oldest first.
    func files() -> [URL] {
        let manager = FileManager.default
        let folders = (try? manager.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil, options: .skipsHiddenFiles
        )) ?? []
        return folders.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap {
            try? manager.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil).first
        }
    }

    /// Removes a receipt that `files()` returned.
    func remove(_ file: URL) {
        let folder = file.deletingLastPathComponent()
        guard folder.deletingLastPathComponent().lastPathComponent == directory.lastPathComponent
        else { return }
        try? FileManager.default.removeItem(at: folder)
    }

    /// A file name with the right ending, whatever the sharing app suggested.
    static func filename(suggested: String?, fileExtension: String) -> String {
        var name = (suggested ?? "")
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if (name as NSString).pathExtension.lowercased() == fileExtension.lowercased() {
            name = (name as NSString).deletingPathExtension
        }
        // The stored name gets an ID in front, and file names end at 255 bytes.
        while name.utf8.count > 80 { name.removeLast() }
        return "\(name.isEmpty ? "Beleg" : name).\(fileExtension)"
    }
}
