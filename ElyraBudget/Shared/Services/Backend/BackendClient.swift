import Foundation
import Supabase

/// Connection to the Supabase project that holds the accounts.
/// The publishable key is meant to ship with the app; access is limited by
/// row level security. A secret key must never be added here.
enum BackendClient {
    static let shared = SupabaseClient(
        supabaseURL: url,
        supabaseKey: "sb_publishable_16orqtxhf0ZZpMjrUS9hdg_kZnoFbIj",
        options: options
    )

    private static let projectURL = URL(string: "https://kebnrmyeyirwlpepqgxu.supabase.co")!

    // Unit tests run inside the app. They must neither use the session of a
    // signed-in simulator nor reach the real server.
    #if DEBUG
    static var url: URL {
        AppRuntimeConfiguration.isRunningUnderXCTest()
            ? URL(string: "https://tests.invalid")!
            : projectURL
    }

    private static var options: SupabaseClientOptions {
        AppRuntimeConfiguration.isRunningUnderXCTest()
            ? SupabaseClientOptions(auth: .init(storage: NoSessionStorage()))
            : SupabaseClientOptions()
    }

    private struct NoSessionStorage: AuthLocalStorage {
        func store(key: String, value: Data) throws {}
        func retrieve(key: String) throws -> Data? { nil }
        func remove(key: String) throws {}
    }
    #else
    static var url: URL { projectURL }
    private static var options: SupabaseClientOptions { SupabaseClientOptions() }
    #endif
}
