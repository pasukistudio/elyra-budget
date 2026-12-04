#if ACCOUNT
import Foundation

/// Where a receipt lies on the server: "household/transaction/name". The name
/// is the local file name, which is new for every imported receipt, so a
/// changed receipt always has a new path.
enum SyncReceipt {
    static let column = "receipt_path"
    static let bucket = "receipts"
    /// Matches the limit of the storage bucket. Photos are far below it after
    /// being reduced, so in practice it concerns PDFs.
    static let sizeLimit = 2 * 1_024 * 1_024

    /// Older photos may still be stored in full size.
    static func prepared(_ data: Data) -> Data {
        guard data.count > 1_024 * 1_024 else { return data }
        return TransactionReceiptService.reducedImageData(data) ?? data
    }

    static func path(household: UUID, transaction: UUID, filename: String) -> String {
        // Storage paths do not take every character a file name may have.
        let name = Data(filename.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return "\(SyncFormat.key(household))/\(SyncFormat.key(transaction))/\(name)"
    }

    /// A row may only point to a file in its own folder. Anything else would
    /// fetch a file of another booking or area.
    static func belongs(_ path: String, household: UUID, transaction: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 3, let id = UUID(uuidString: transaction) else { return false }
        return parts[0] == SyncFormat.key(household)
            && parts[1] == SyncFormat.key(id)
            && filename(fromPath: path) != nil
    }

    static func filename(fromPath path: String) -> String? {
        guard var text = path.split(separator: "/").last.map(String.init) else { return nil }
        text = text.replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        text += String(repeating: "=", count: (4 - text.count % 4) % 4)
        guard let data = Data(base64Encoded: text),
              let name = String(data: data, encoding: .utf8),
              !name.isEmpty, !name.contains("/"), name != "..", name != "." else { return nil }
        return name
    }

    static func contentType(of data: Data) -> String {
        if data.starts(with: [0xFF, 0xD8]) { return "image/jpeg" }
        if data.starts(with: [0x25, 0x50, 0x44, 0x46]) { return "application/pdf" }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47]) { return "image/png" }
        return "application/octet-stream"
    }
}
#endif
