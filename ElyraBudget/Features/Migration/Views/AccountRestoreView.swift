import Supabase
import SwiftData
import SwiftUI

/// Stands in front of the app on an empty device that had switched before.
struct AccountRestoreGate<Content: View>: View {
    @ViewBuilder var content: Content
    @AppStorage(SwitchMemory.restorePendingKey) private var pending = false

    var body: some View {
        if pending {
            AccountRestoreView()
        } else {
            content
        }
    }
}

struct AccountRestoreView: View {
    /// The note behind this page survives a deleted account, so the text must
    /// not promise that there is data to get.
    static let intro = String(localized: "Du hast Elyra Budget schon früher genutzt. Liegen Daten in deinem Konto, melde dich an, dann holt die App sie. Sonst kannst du unten neu anfangen.")

    @Environment(\.modelContext) private var modelContext
    @State private var account = AccountService()
    @State private var isLoading = false
    @State private var messages: [String] = []
    @State private var confirmingFreshStart = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(Self.intro)
                }

                if account.isSignedIn {
                    Section {
                        LabeledContent("Angemeldet als", value: account.email ?? String(localized: "Apple-Konto"))
                        Button(isLoading ? String(localized: "Wird geholt …") : String(localized: "Daten holen")) {
                            Task { await restore() }
                        }
                        Button("Anderes Konto") {
                            messages = []
                            Task { await account.signOut() }
                        }
                    }
                } else {
                    SignInSections(account: account)
                }

                if let message = account.errorMessage {
                    warning(message)
                }
                ForEach(messages, id: \.self) { message in
                    warning(message)
                }

                Section {
                    Button("Ohne meine Daten neu anfangen", role: .destructive) {
                        confirmingFreshStart = true
                    }
                }
            }
            .disabled(isLoading || account.isWorking)
            .navigationTitle("Willkommen zurück")
            .alert("Neu anfangen?", isPresented: $confirmingFreshStart) {
                Button("Neu anfangen", role: .destructive) { Task { await startFresh() } }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Die App startet leer. Im Konto wird nichts gelöscht.")
            }
            .task { await account.observeSession() }
        }
    }

    private func warning(_ text: String) -> some View {
        Section {
            Label(text, systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
    }

    private func startFresh() async {
        // Still signed in, the automatic sync would fetch the account's data
        // at once, and the app is to start empty. Only this device signs out.
        // Always: `account.isSignedIn` is false for a moment while it loads.
        try? await BackendClient.shared.auth.signOut(scope: .local)
        SwitchMemory.startFresh()
    }

    private func restore() async {
        isLoading = true
        defer { isLoading = false }
        messages = []
        do {
            let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
            // No other sync may write the memory while the data comes.
            var outcome = AccountRestore.Outcome.empty
            try await SyncCoordinator.shared.exclusively {
                outcome = try await AccountRestore.run(
                    context: modelContext,
                    backend: SupabaseSyncBackend(),
                    loadState: store.load,
                    saveState: store.save,
                    defaults: .standard
                )
            }
            switch outcome {
            case .restored: break
            case .empty: messages = [String(localized: "In diesem Konto liegen keine Daten. Du kannst unten neu anfangen.")]
            case .failed(let problems): messages = problems
            }
        } catch {
            messages = [ServerMessage.german(error)]
        }
    }
}
