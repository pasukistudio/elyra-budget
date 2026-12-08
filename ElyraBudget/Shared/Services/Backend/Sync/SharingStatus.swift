import Foundation
import Observation
import Supabase

/// What the server says about sharing one area (`sharing_status`).
struct SharingStatus: Equatable {
    enum State: String {
        case active, grace, paused
    }

    var state: State
    var shared: Bool
    /// Whether the lock is switched on at all. As long as it is not, the person
    /// sees nothing of any of this.
    var enforced: Bool
    /// Whether this account may sync the area now; its owner always may.
    var canSync: Bool
    var openUntil: Date?
    var daysLeft: Int?
    /// The latest "Pro until" of all members; `.distantFuture` for lifetime.
    var proUntil: Date?
    var myProUntil: Date?

    init(
        state: State,
        shared: Bool = true,
        enforced: Bool = true,
        canSync: Bool = true,
        openUntil: Date? = nil,
        daysLeft: Int? = nil,
        proUntil: Date? = nil,
        myProUntil: Date? = nil
    ) {
        self.state = state
        self.shared = shared
        self.enforced = enforced
        self.canSync = canSync
        self.openUntil = openUntil
        self.daysLeft = daysLeft
        self.proUntil = proUntil
        self.myProUntil = myProUntil
    }

    init?(row: SyncRow) {
        guard let state = row.string("state").flatMap(State.init(rawValue:)),
              let shared = row.bool("shared"),
              let enforced = row.bool("enforced"),
              let canSync = row.bool("can_sync") else { return nil }
        self.init(
            state: state,
            shared: shared,
            enforced: enforced,
            canSync: canSync,
            openUntil: Self.date(row.string("open_until")),
            daysLeft: row.int("days_left"),
            proUntil: Self.date(row.string("pro_until")),
            myProUntil: Self.date(row.string("my_pro_until"))
        )
    }

    private static func date(_ text: String?) -> Date? {
        switch text {
        case "infinity": .distantFuture
        case "-infinity": .distantPast
        default: SyncFormat.date(fromTimestamp: text)
        }
    }

    /// The server refuses new invitations from an owner without Pro.
    func refusesInvitations(now: Date = .now) -> Bool {
        enforced && (myProUntil ?? .distantPast) <= now
    }

    /// Nil for someone who is no member.
    static func fetch(_ household: UUID) async throws -> SharingStatus? {
        let rows: [SyncRow] = try await BackendClient.shared
            .rpc("sharing_status", params: ["household": SyncFormat.key(household)])
            .execute()
            .value
        return rows.first.flatMap(SharingStatus.init(row:))
    }
}

/// What to tell the members of a shared area.
enum SharingNotice: Equatable {
    case grace(daysLeft: Int, hadPro: Bool)
    case paused(canSync: Bool)
    /// It was paused when this device last looked.
    case resumed

    static func of(_ status: SharingStatus, wasPaused: Bool) -> SharingNotice? {
        guard status.enforced, status.shared else { return nil }
        switch status.state {
        case .paused: return .paused(canSync: status.canSync)
        case .grace: return .grace(daysLeft: status.daysLeft ?? 0, hadPro: status.proUntil != nil)
        case .active: return wasPaused ? .resumed : nil
        }
    }

    var text: String {
        switch self {
        case .grace(let days, let hadPro):
            if days <= 1 {
                hadPro
                    ? String(localized: "Pro ist abgelaufen, das Teilen pausiert spätestens morgen.")
                    : String(localized: "Niemand im Bereich hat Pro, das Teilen pausiert spätestens morgen.")
            } else {
                hadPro
                    ? String(localized: "Pro ist abgelaufen, das Teilen pausiert in \(days) Tagen.")
                    : String(localized: "Niemand im Bereich hat Pro, das Teilen pausiert in \(days) Tagen.")
            }
        case .paused:
            String(localized: "Teilen pausiert. Deine Daten sind sicher.")
        case .resumed:
            String(localized: "Das Teilen läuft wieder.")
        }
    }

    var detail: String? {
        switch self {
        case .grace:
            String(localized: "Mit Pro bei einer Person im Bereich läuft es für alle weiter.")
        case .paused(canSync: true):
            String(localized: "Deine Geräte gleichen weiter ab. Mit den anderen geht es weiter, sobald eine Person im Bereich Pro hat.")
        case .paused(canSync: false):
            String(localized: "Deine Änderungen bleiben auf diesem Gerät und werden nachgeholt, sobald eine Person im Bereich Pro hat.")
        case .resumed:
            nil
        }
    }

    var offersPro: Bool { self != .resumed }
}

/// The status of the shared areas, for the notices. Asked now and then, not
/// with every sync; a failure leaves what was known.
@MainActor
@Observable
final class SharingStatusStore {
    static let shared = SharingStatusStore()
    /// Areas this device has shown as paused, to say when it goes on.
    static let pausedKey = "elyraBudget.sharing.paused"
    /// Area to the grace notice that was closed.
    static let dismissedKey = "elyraBudget.sharing.dismissed"

    private(set) var statuses: [UUID: SharingStatus] = [:]
    private var user: UUID?
    private var checked: Date?

    @ObservationIgnored private let account: @MainActor () -> UUID?
    @ObservationIgnored private let sharedHouseholds: () async throws -> Set<UUID>
    @ObservationIgnored private let status: (UUID) async throws -> SharingStatus?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let now: () -> Date

    /// Observed copies of what the defaults keep.
    private var paused: Set<String>
    private var dismissed: [String: String]

    private static func signedInAccount() -> UUID? {
        BackendClient.shared.auth.currentSession?.user.id
    }

    private static func sharedAreas() async throws -> Set<UUID> {
        try await SupabaseSyncBackend().sharedHouseholdIDs()
    }

    init(
        account: @escaping @MainActor () -> UUID? = SharingStatusStore.signedInAccount,
        sharedHouseholds: @escaping () async throws -> Set<UUID> = SharingStatusStore.sharedAreas,
        status: @escaping (UUID) async throws -> SharingStatus? = SharingStatus.fetch,
        defaults: UserDefaults = .standard,
        now: @escaping () -> Date = { .now }
    ) {
        self.account = account
        self.sharedHouseholds = sharedHouseholds
        self.status = status
        self.defaults = defaults
        self.now = now
        paused = Set(defaults.stringArray(forKey: Self.pausedKey) ?? [])
        dismissed = defaults.dictionary(forKey: Self.dismissedKey) as? [String: String] ?? [:]
    }

    /// Once an hour is enough while there is nothing to tell.
    private var interval: TimeInterval {
        statuses.values.contains { SharingNotice.of($0, wasPaused: false) != nil } ? 600 : 3_600
    }

    func refresh(force: Bool = false) async {
        guard let account = account() else {
            clear()
            return
        }
        if user != account { clear() }
        user = account
        if !force, let checked, now().timeIntervalSince(checked) < interval { return }
        let before = checked
        // Set before the requests, so several callers ask once.
        checked = now()
        do {
            var result: [UUID: SharingStatus] = [:]
            for household in try await sharedHouseholds() {
                result[household] = try await status(household)
            }
            // Signed out or switched meanwhile: not this account's answer.
            guard self.account() == account else { return }
            statuses = result
            for (household, status) in result { remember(status, of: household) }
        } catch {
            checked = before
        }
    }

    /// What a sync has just found out.
    func note(_ found: [UUID: SharingStatus]) {
        // An area that was paused for this account has just synced: ask again.
        if statuses.contains(where: { !$0.value.canSync && found[$0.key] == nil }) { checked = nil }
        for (household, status) in found {
            statuses[household] = status
            remember(status, of: household)
        }
    }

    func clear() {
        statuses = [:]
        checked = nil
        user = nil
    }

    private func remember(_ status: SharingStatus, of household: UUID) {
        let key = SyncFormat.key(household)
        if !status.enforced || !status.shared {
            paused.remove(key)
        } else if status.state == .paused {
            paused.insert(key)
        }
        defaults.set(paused.sorted(), forKey: Self.pausedKey)
    }

    func notice(for household: UUID) -> SharingNotice? {
        statuses[household].flatMap {
            SharingNotice.of($0, wasPaused: paused.contains(SyncFormat.key(household)))
        }
    }

    /// The hint on the overview: when the grace period starts, once more when
    /// five of its seven days are over, and when sharing goes on again. The
    /// pause itself is told on the area's page and the account page only.
    func overviewNotice(for household: UUID) -> SharingNotice? {
        guard let notice = notice(for: household) else { return nil }
        switch notice {
        case .paused: return nil
        case .resumed: return notice
        case .grace:
            return dismissed[SyncFormat.key(household)] == graceMark(of: household) ? nil : notice
        }
    }

    func dismiss(_ household: UUID) {
        let key = SyncFormat.key(household)
        switch notice(for: household) {
        case .grace:
            dismissed[key] = graceMark(of: household)
            defaults.set(dismissed, forKey: Self.dismissedKey)
        case .resumed:
            paused.remove(key)
            defaults.set(paused.sorted(), forKey: Self.pausedKey)
        case .paused, nil:
            break
        }
    }

    /// Another end date is another grace period; the last two days count anew.
    private func graceMark(of household: UUID) -> String {
        let status = statuses[household]
        let late = (status?.daysLeft ?? 0) <= 2
        return "\(Int(status?.openUntil?.timeIntervalSince1970 ?? 0))|\(late ? 2 : 1)"
    }
}
