import Foundation
import Supabase

/// Connection to the Supabase project that will replace the iCloud sync.
/// The publishable key is meant to ship with the app; access is limited by
/// row level security. A secret key must never be added here.
enum BackendClient {
    static let shared = SupabaseClient(
        supabaseURL: URL(string: "https://kebnrmyeyirwlpepqgxu.supabase.co")!,
        supabaseKey: "sb_publishable_16orqtxhf0ZZpMjrUS9hdg_kZnoFbIj"
    )
}
