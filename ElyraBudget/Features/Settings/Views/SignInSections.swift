// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import AuthenticationServices
import SwiftUI

/// Sign-in with Apple or an e-mail code, for use inside a `Form`.
struct SignInSections: View {
    let account: AccountService

    @State private var email = ""
    @State private var code = ""
    @State private var codeSent = false
    @Environment(\.colorScheme) private var colorScheme

    private var cleanedEmail: String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    var body: some View {
        appleSection
        emailSection
            .onChange(of: account.isSignedIn) { _, signedIn in
                if !signedIn { reset() }
            }
    }

    /// Nothing typed for an earlier sign-in stays in the form.
    private func reset() {
        email = ""
        code = ""
        codeSent = false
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
