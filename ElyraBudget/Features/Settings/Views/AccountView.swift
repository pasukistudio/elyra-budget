// Not released yet: available in debug builds only.
#if DEBUG
import AuthenticationServices
import SwiftData
import SwiftUI

struct AccountView: View {
    @State private var account = AccountService()
    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.modelContext) private var modelContext

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        Form {
            if account.isSignedIn {
                signedInSection
                syncSection
            } else {
                appleSection
                emailSection
            }

            if let message = account.errorMessage {
                Section {
                    Text(message)
                        .foregroundStyle(.red)
                }
            }
        }
        .disabled(account.isWorking)
        .navigationTitle("Konto (Test)")
        .task {
            await account.observeSession()
        }
    }

    private var signedInSection: some View {
        Section {
            LabeledContent("Angemeldet als", value: account.email ?? "Apple-Konto")
            Button("Abmelden", role: .destructive) {
                Task {
                    await account.signOut()
                    codeSent = false
                    code = ""
                }
            }
        }
    }

    private var syncSection: some View {
        Section {
            Button("Jetzt abgleichen") {
                Task { await account.sync(modelContext) }
            }
            if let summary = account.syncSummary {
                Text(summary)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text("Abgleich (Test)")
        } footer: {
            Text("Lädt alle Bereiche dieser Test-App in dein Supabase-Projekt. Nur mit Testdaten verwenden.")
        }
    }

    private var appleSection: some View {
        Section {
            SignInWithAppleButton(.signIn) { request in
                account.prepare(request)
            } onCompletion: { result in
                Task { await account.completeAppleSignIn(result) }
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 44)
        }
    }

    private var emailSection: some View {
        Section {
            TextField("E-Mail-Adresse", text: $email)
                .textContentType(.emailAddress)
                .autocorrectionDisabled()
                #if os(iOS)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                #endif

            if codeSent {
                TextField("Code aus der E-Mail", text: $code)
                    .textContentType(.oneTimeCode)
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                Button("Anmelden") {
                    Task { await account.verify(code: code, email: cleanedEmail) }
                }
                .disabled(code.isEmpty)
            }

            Button(codeSent ? "Code erneut senden" : "Code senden") {
                Task { codeSent = await account.sendCode(to: cleanedEmail) }
            }
            .disabled(!cleanedEmail.contains("@"))
        } header: {
            Text("Mit E-Mail")
        }
    }
}
#endif
