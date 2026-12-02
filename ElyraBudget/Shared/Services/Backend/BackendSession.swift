// Account feature: built where ACCOUNT is set (see the project settings).
#if ACCOUNT
import Foundation
import Observation
import Supabase

/// Whether a sign-in is stored on this device. An expired one that cannot be
/// renewed for lack of a connection still counts: offline is not signed out.
@MainActor
@Observable
final class BackendSession {
    static let shared = BackendSession()

    private(set) var isSignedOut = BackendClient.shared.auth.currentSession == nil

    private init() {
        Task { [weak self] in
            for await _ in BackendClient.shared.auth.authStateChanges {
                self?.isSignedOut = BackendClient.shared.auth.currentSession == nil
            }
        }
    }
}
#endif
