import Foundation
import SwiftData

/// What the server said to writing the currency of an area.
enum AreaCurrencyWrite: Equatable {
    case saved
    /// The server only lets the owner change it.
    case notOwner
    /// The server has no column for it yet, or could not be asked now.
    case unavailable
}

extension SyncBackend {
    /// For backends without the column. Servers before the currency column say nothing, and the app keeps what
    /// it has.
    func areaCurrencies() async throws -> [String: String]? { nil }

    func saveAreaCurrency(_ code: String, household: UUID) async throws -> AreaCurrencyWrite {
        .unavailable
    }
}

extension SyncEngine {
    /// After a server without the column has said so, this long no new request.
    private static var areaCurrencyPause: TimeInterval { 3_600 }

    /// The currency of an area belongs to the area, and only its owner may
    /// change it. It does not travel with the other columns of the area: a
    /// member must never send it, and a server without the column must not
    /// break the upload of everything else.
    ///
    /// A change made here since the last sync is sent; the server refuses it
    /// for a member, who then takes the area's value. Otherwise the area's
    /// value is taken. At the first contact a currency chosen here, one that is
    /// not the euro, is sent if the server still has its default; in every
    /// other case the server's value wins. A code this version does not know
    /// stays untouched on both sides.
    func syncAreaCurrencies(remote: [UUID], state: inout SyncState) async throws {
        if let retry = state.areaCurrencyRetry, now() < retry { return }
        guard let theirs = try await backend.areaCurrencies() else {
            state.areaCurrencyRetry = now().addingTimeInterval(Self.areaCurrencyPause)
            try saveState(state)
            return
        }
        state.areaCurrencyRetry = nil

        var known = state.areaCurrencies ?? [:]
        var changed = false
        for group in try SyncMapping(context: context).groups() {
            let key = SyncFormat.key(group.id)
            guard remote.contains(group.id),
                  let household = state.households[key], household.detached != true,
                  let server = theirs[key], AppCurrency(rawValue: server) != nil else { continue }
            let local = group.currencyRawValue
            let last = known[key]

            /// What is left after the server's word: its value is taken.
            func take() {
                if local != server {
                    group.currencyRawValue = server
                    changed = true
                }
                known[key] = server
            }
            func send() async throws {
                switch try await backend.saveAreaCurrency(local, household: group.id) {
                case .saved: known[key] = local
                case .notOwner: take()
                case .unavailable: break
                }
            }

            if let last {
                if local != last {
                    try await send()
                } else if server != last {
                    take()
                }
            } else if local == server {
                known[key] = server
            } else if local == AppCurrency.eur.rawValue || server != AppCurrency.eur.rawValue {
                take()
            } else {
                try await send()
            }
        }
        if changed { try context.save() }
        state.areaCurrencies = known
        try saveState(state)
    }
}
