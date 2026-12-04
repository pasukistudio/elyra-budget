#if ACCOUNT
import Foundation
import SwiftData

/// The settings that follow a person to every device. Everything else, such as
/// notifications and the app lock, stays on the device.
enum AccountSettingsTable: String, CaseIterable {
    case profiles
    case userSettings = "user_settings"

    /// Server column to the model property it holds.
    var columns: [(column: String, property: ReferenceWritableKeyPath<UserSettings, String>)] {
        switch self {
        case .profiles:
            return [("display_name", \.name)]
        case .userSettings:
            return [
                ("appearance", \.appearanceRawValue),
                ("accent_color", \.accentColorRawValue),
                ("custom_accent_hex", \.customAccentHex),
                // The column exists on the server since the start.
                ("currency", \.currencyRawValue)
            ]
        }
    }
}

extension SyncEngine {
    /// One row each per account. A change made here since the last sync wins,
    /// otherwise the account's value is taken.
    func syncSettings(state: inout SyncState) async throws {
        for table in AccountSettingsTable.allCases {
            let row = try await backend.accountRow(table)
            // Read after the request, so a change made meanwhile is seen.
            let records = try context.fetch(
                FetchDescriptor<UserSettings>(sortBy: [SortDescriptor(\.updatedAt, order: .reverse)])
            )
            let local = records.first.map { record in
                Dictionary(uniqueKeysWithValues: table.columns.map { ($0.column, record[keyPath: $0.property]) })
            }
            let remote = row.map { row in
                Dictionary(uniqueKeysWithValues: table.columns.map { ($0.column, row.string($0.column) ?? "") })
            }
            let untouched = UserSettings()
            var last = state.account?[table.rawValue]
            // A column added after the last sync: a choice made here is sent,
            // a default here takes what the account has.
            if var known = last {
                for (column, property) in table.columns where known[column] == nil {
                    let mine = local?[column]
                    known[column] = mine == untouched[keyPath: property] ? mine : remote?[column] ?? ""
                }
                last = known
            }
            let isDefault = table.columns.allSatisfy {
                local?[$0.column] == untouched[keyPath: $0.property]
            }

            var upload = false
            var take = false
            if let last, let local, local != last {
                upload = true
            } else if let remote, remote != last {
                // At the first contact an account without a name takes this one.
                if last == nil, table == .profiles, remote["display_name"] == "", !isDefault, local != nil {
                    upload = true
                } else {
                    take = true
                }
            } else if remote == nil, local != nil, !isDefault {
                // Defaults say nothing and must not replace another device's choice.
                upload = true
            }

            if upload, let local {
                try await backend.saveAccountRow(local.mapValues { .string($0) }, in: table)
                state.account = (state.account ?? [:]).merging([table.rawValue: local]) { _, new in new }
            } else if take, let remote {
                if local != remote {
                    let targets = records.isEmpty ? [UserSettings()] : records
                    if records.isEmpty { context.insert(targets[0]) }
                    for record in targets {
                        for (column, property) in table.columns {
                            // A currency this app does not know stays as it is.
                            if column == "currency", AppCurrency(rawValue: remote[column] ?? "") == nil { continue }
                            record[keyPath: property] = remote[column] ?? record[keyPath: property]
                        }
                        record.updatedAt = .now
                    }
                    try context.save()
                }
                state.account = (state.account ?? [:]).merging([table.rawValue: remote]) { _, new in new }
            } else {
                continue
            }
            try saveState(state)
        }
    }
}
#endif
