import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

/// Takes a shared PDF or image over to the app. Reading it and booking it
/// happens there; nothing is saved here.
final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        let view = ShareView(model: model) { [weak self] in
            self?.extensionContext?.completeRequest(returningItems: nil)
        }
        let host = UIHostingController(rootView: view)
        addChild(host)
        host.view.frame = self.view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        self.view.addSubview(host.view)
        host.didMove(toParent: self)

        let items = extensionContext?.inputItems as? [NSExtensionItem] ?? []
        Task { await model.take(items.flatMap { $0.attachments ?? [] }) }
    }
}

@Observable
final class ShareModel {
    enum State {
        case working, done, failed
    }

    private(set) var state = State.working

    func take(_ providers: [NSItemProvider]) async {
        do {
            guard let inbox = SharedReceiptInbox(),
                  let (provider, type) = Self.receipt(in: providers) else {
                state = .failed
                return
            }
            let data = try await Self.data(from: provider, type: type)
            try inbox.add(data, filename: SharedReceiptInbox.filename(
                suggested: provider.suggestedName,
                fileExtension: type.preferredFilenameExtension ?? "jpg"
            ))
            state = .done
            await notify()
        } catch {
            state = .failed
        }
    }

    /// The first PDF, otherwise the first image.
    private static func receipt(in providers: [NSItemProvider]) -> (NSItemProvider, UTType)? {
        for wanted in [UTType.pdf, .image] {
            for provider in providers {
                if let type = provider.registeredContentTypes.first(where: { $0.conforms(to: wanted) }) {
                    return (provider, type)
                }
            }
        }
        return nil
    }

    private static func data(from provider: NSItemProvider, type: UTType) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadDataRepresentation(for: type) { data, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else {
                    continuation.resume(throwing: error ?? CocoaError(.fileReadUnknown))
                }
            }
        }
    }

    /// An extension cannot open its app. A notification leads there with one
    /// tap, if the app may send one; it never asks for that here.
    private func notify() async {
        let center = UNUserNotificationCenter.current()
        let status = await center.notificationSettings().authorizationStatus
        guard status == .authorized || status == .provisional else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Beleg bereit")
        content.body = String(localized: "Tippen, um die Buchung zu prüfen und zu speichern.")
        try? await center.add(UNNotificationRequest(identifier: "shared-receipt", content: content, trigger: nil))
    }
}

private struct ShareView: View {
    let model: ShareModel
    let close: () -> Void

    var body: some View {
        NavigationStack {
            Group {
                switch model.state {
                case .working:
                    ProgressView()
                case .done:
                    ContentUnavailableView(
                        "Beleg übernommen",
                        systemImage: "checkmark.circle",
                        description: Text("Öffne Elyra Budget, um die Buchung zu prüfen. Gespeichert wird erst dort.")
                    )
                case .failed:
                    ContentUnavailableView(
                        "Beleg nicht übernommen",
                        systemImage: "exclamationmark.triangle",
                        description: Text("Teile ein PDF oder ein Bild.")
                    )
                }
            }
            .navigationTitle("Elyra Budget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig", action: close)
                        .disabled(model.state == .working)
                }
            }
        }
    }
}
