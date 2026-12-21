import Foundation

/// Payments from the shortcut that no one has looked at yet. A file in the
/// app's own storage: the action also runs while the iPhone is locked, where the
/// file stays writable after the first unlock. Nothing of it is a booking.
struct PaymentQueue {
    /// The values as received; they are read when the editor opens.
    struct Entry: Codable, Equatable {
        var id = UUID()
        let amountText: String?
        let merchant: String?
        let cardName: String?
        /// When the payment was made.
        let date: Date
        let received: Date

        init(amountText: String?, merchant: String?, cardName: String?, date: Date?, now: Date = .now) {
            self.amountText = amountText
            self.merchant = merchant
            self.cardName = cardName
            self.date = date ?? now
            received = now
        }

        /// The automation fired twice for one payment. Two real payments with
        /// the same amount at the same merchant are further apart than this.
        func repeats(_ other: Entry) -> Bool {
            amountText?.isEmpty == false
                && amountText == other.amountText
                && merchant == other.merchant
                && cardName == other.cardName
                && abs(received.timeIntervalSince(other.received)) < 10
        }
    }

    let file: URL

    static var standard: PaymentQueue {
        PaymentQueue(file: .applicationSupportDirectory.appending(path: "PaymentQueue.json"))
    }

    /// Oldest first. Throws if a file is there but cannot be read, so that it is
    /// not written over.
    func entries() throws -> [Entry] {
        guard FileManager.default.fileExists(atPath: file.path) else { return [] }
        return try JSONDecoder().decode([Entry].self, from: Data(contentsOf: file))
    }

    /// False for a repeat, which is not stored.
    @discardableResult
    func append(_ entry: Entry) throws -> Bool {
        var all = try entries()
        guard !all.contains(where: entry.repeats) else { return false }
        all.append(entry)
        try write(all)
        return true
    }

    func remove(_ id: UUID) throws {
        try write(entries().filter { $0.id != id })
    }

    private func write(_ entries: [Entry]) throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(entries).write(
            to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication]
        )
    }
}
