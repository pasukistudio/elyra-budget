import Foundation
import PDFKit
import UIKit
import Vision

/// The text of a PDF or image, read on the device.
nonisolated enum ReceiptRecognizer {
    @concurrent
    static func facts(of url: URL) async -> ReceiptFacts {
        guard let data = try? Data(contentsOf: url) else { return ReceiptFacts() }
        if url.pathExtension.lowercased() != "pdf" {
            return ReceiptParser.parse(lines(VNImageRequestHandler(data: data)))
        }
        guard let document = PDFDocument(data: data) else { return ReceiptFacts() }
        // A receipt has few pages; a long document is not read to the end.
        let pages = (0..<min(document.pageCount, 3)).compactMap(document.page(at:))
        let text = pages.compactMap(\.string).joined(separator: "\n")
        let facts = ReceiptParser.parse(text.components(separatedBy: .newlines))
        if facts.total != nil { return facts }
        // A scan has no text, and some layouts keep labels and amounts apart:
        // then the pages are read as pictures.
        let read = pages.flatMap { page -> [String] in
            guard let image = image(of: page) else { return [] }
            return lines(VNImageRequestHandler(cgImage: image))
        }
        let seen = ReceiptParser.parse(read)
        return seen.total != nil || text.isEmpty ? seen : facts
    }

    private static func image(of page: PDFPage) -> CGImage? {
        let size = page.bounds(for: .mediaBox).size
        guard size.width > 0, size.height > 0 else { return nil }
        let scale = min(3, 5_000 / max(size.width, size.height))
        return page.thumbnail(of: CGSize(width: size.width * scale, height: size.height * scale), for: .mediaBox)
            .cgImage
    }

    private static func lines(_ handler: VNImageRequestHandler) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["de-DE", "en-US"]
        request.usesLanguageCorrection = false
        guard (try? handler.perform([request])) != nil else { return [] }
        let results = request.results ?? []
        // A photo is rarely straight. The long pieces show how far it is tilted.
        let slopes = results
            .filter { $0.topRight.x - $0.topLeft.x > 0.1 }
            .map { ($0.topRight.y - $0.topLeft.y) / ($0.topRight.x - $0.topLeft.x) }
            .sorted()
        let slope = slopes.isEmpty ? 0 : slopes[slopes.count / 2]
        return rows(results.compactMap { observation in
            observation.topCandidates(1).first.map { candidate in
                // The box of a tilted piece is taller than its text.
                let box = observation.boundingBox
                let height = max(box.height - abs(slope) * box.width, box.height / 3)
                return (candidate.string, CGRect(
                    x: box.minX, y: box.midY - slope * box.midX - height / 2, width: box.width, height: height
                ))
            }
        })
    }

    /// Joins the pieces at the same height: a label and its amount on the other
    /// side of the receipt come as two. The origin is at the bottom.
    static func rows(_ pieces: [(text: String, box: CGRect)]) -> [String] {
        var rows: [[(text: String, box: CGRect)]] = []
        for piece in pieces.sorted(by: { $0.box.midY > $1.box.midY }) {
            if let first = rows.last?.first,
               abs(first.box.midY - piece.box.midY) < min(first.box.height, piece.box.height) / 2 {
                rows[rows.count - 1].append(piece)
            } else {
                rows.append([piece])
            }
        }
        return rows.map { row in
            row.sorted { $0.box.minX < $1.box.minX }.map(\.text).joined(separator: " ")
        }
    }
}
