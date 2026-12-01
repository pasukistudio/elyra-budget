// Not released yet: available in debug builds only.
#if DEBUG
import SwiftData
import SwiftUI

/// Texts around sharing an area through the account.
enum AccountSharingText {
    static func invitation(area: String, code: String) -> String {
        "Ich lade dich in Elyra Budget zum Bereich „\(area)“ ein. Öffne in der App die Budgetbereiche, tippe auf „Bereich beitreten“ und gib diesen Code ein: \(code) (sieben Tage gültig)."
    }

    /// The database answers in English and with its own terms.
    static func problem(_ message: String) -> String {
        if message.contains("row-level security") {
            return "Einladen kann nur, wer den Bereich angelegt hat."
        }
        if message.contains("invitation invalid or expired") {
            return "Der Code stimmt nicht oder ist abgelaufen. Lass dir einen neuen geben."
        }
        return message
    }
}

/// Creates a code that lets one other person join the area.
struct AccountInviteView: View {
    let group: BudgetGroup

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var account = AccountService()
    @State private var code: String?

    var body: some View {
        NavigationStack {
            Form {
                if !account.isSignedIn {
                    SignInSections(account: account)
                } else if let code {
                    Section {
                        Text(code)
                            .font(.title2.monospaced())
                            .frame(maxWidth: .infinity)
                            .textSelection(.enabled)
                        ShareLink(item: AccountSharingText.invitation(area: group.name, code: code)) {
                            Label("Einladung verschicken", systemImage: "square.and.arrow.up")
                        }
                    } footer: {
                        Text("Der Code gilt sieben Tage und für eine Person.")
                    }
                } else {
                    Section {
                        Text("Wer mit deinem Code beitritt, sieht alles in „\(group.name)“ – Buchungen, Notizen und Belege – und kann es ändern.")
                        Button(account.isWorking ? "Wird erstellt …" : "Einladungscode erstellen") {
                            Task {
                                code = await account.invite(to: group, context: modelContext)
                            }
                        }
                    }
                }

                AccountSharingProblem(message: account.errorMessage)
            }
            .disabled(account.isWorking)
            .navigationTitle("Bereich teilen")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .task { await account.observeSession() }
        }
    }
}

/// Joins an area someone else shared. Joining is free.
struct AccountJoinView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var account = AccountService()
    @State private var code = ""

    var body: some View {
        NavigationStack {
            Form {
                if !account.isSignedIn {
                    SignInSections(account: account)
                } else {
                    Section {
                        TextField("Einladungscode", text: $code)
                            .autocorrectionDisabled()
                            #if os(iOS)
                            .textInputAutocapitalization(.characters)
                            #endif
                        Button(account.isWorking ? "Tritt bei …" : "Beitreten") {
                            Task {
                                if await account.join(code: code, context: modelContext) {
                                    dismiss()
                                }
                            }
                        }
                        .disabled(HouseholdInvitation.normalize(code).count != 12)
                    } footer: {
                        Text("Den Code bekommst du von der Person, die den Bereich angelegt hat.")
                    }
                }

                AccountSharingProblem(message: account.errorMessage)
            }
            .disabled(account.isWorking)
            .navigationTitle("Bereich beitreten")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }
                }
            }
            .task { await account.observeSession() }
        }
    }
}

private struct AccountSharingProblem: View {
    let message: String?

    var body: some View {
        if let message {
            Section {
                Label(AccountSharingText.problem(message), systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
        }
    }
}
#endif
