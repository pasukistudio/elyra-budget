// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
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

private struct AccountRestoreView: View {
    @Environment(\.modelContext) private var modelContext
    @AppStorage(SwitchMemory.restorePendingKey) private var pending = false
    @State private var account = AccountService()
    @State private var isLoading = false
    @State private var messages: [String] = []
    @State private var confirmingFreshStart = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("Du hast schon auf dein Konto umgestellt. Melde dich mit demselben Konto an, dann holt die App deine Daten.")
                }

                if account.isSignedIn {
                    Section {
                        LabeledContent("Angemeldet als", value: account.email ?? "Apple-Konto")
                        Button(isLoading ? "Wird geholt …" : "Daten holen") {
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
                Button("Neu anfangen", role: .destructive) { pending = false }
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

    private func restore() async {
        isLoading = true
        defer { isLoading = false }
        messages = []
        do {
            let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
            let outcome = try await AccountRestore.run(
                context: modelContext,
                backend: SupabaseSyncBackend(),
                loadState: store.load,
                saveState: store.save,
                defaults: .standard
            )
            switch outcome {
            case .restored: break
            case .empty: messages = ["In diesem Konto liegen keine Daten."]
            case .failed(let problems): messages = problems
            }
        } catch {
            messages = [ServerMessage.german(error)]
        }
    }
}
#endif
