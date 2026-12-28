import Foundation
import Observation
import Supabase
import SwiftData
import os
#if os(iOS)
import UIKit
#endif

/// Runs the sync, never twice at the same time.
@MainActor
@Observable
final class SyncCoordinator {
    static let shared = SyncCoordinator()
    /// Off by default while the sync is being built.
    static let automaticKey = "elyraBudget.debug.automaticSync"

    private(set) var isRunning = false
    private(set) var lastSummary: String?
    /// What the last run could not sync, in words for the account page.
    private(set) var problems: [String] = []
    private(set) var lostAreas: [SyncLostArea] = []
    /// Areas whose upload waits because it would delete a lot at once.
    private(set) var heldDeletions: [SyncHeldDeletions] = []
    private(set) var lastSuccess = UserDefaults.standard.object(forKey: SyncCoordinator.lastSuccessKey) as? Date
    private static let lastSuccessKey = "elyraBudget.sync.lastSuccess"
    private var runAgain = false
    /// What the next run has to look at; see `SyncRunPlan`.
    private var plan = SyncRunPlan()
    /// Whether the last finished run reached the server and sent everything.
    private var lastRunSucceeded = false
    /// The areas that did not get through in that run although it succeeded.
    private var failedAreas: Set<UUID> = []
    /// Changes made here that gave way to a newer version in the account. Stays
    /// over later syncs until the person has seen it.
    private(set) var superseded = 0

    func supersededSeen() {
        superseded = 0
    }

    /// The account the shown results belong to.
    private var resultsUser: UUID?

    /// After the account is gone, nothing of its sync stays on screen.
    func forgetLastRun() {
        lastSummary = nil
        problems = []
        lostAreas = []
        heldDeletions = []
        superseded = 0
        resultsUser = nil
        lastSuccess = nil
        UserDefaults.standard.removeObject(forKey: Self.lastSuccessKey)
    }

    /// Results of one account are not shown, nor acted on, for another.
    private func showResults(of user: UUID) {
        guard resultsUser != user else { return }
        if resultsUser != nil { forgetLastRun() }
        resultsUser = user
    }

    /// The person confirmed the deletions held back in `area`; the next sync
    /// sends them.
    func allowDeletions(in area: UUID, count: Int, context: ModelContext) async throws {
        try await changeState { store in
            var state = store.load()
            state.allowDeletions(in: area, count: count)
            try store.save(state)
        }
        heldDeletions.removeAll { $0.id == area }
        await sync(context)
    }

    /// The held deletions were not wanted: what is missing here comes back.
    func restoreMissing(in area: UUID, context: ModelContext) async throws {
        try await changeState { store in
            try SyncEngine(
                context: context,
                backend: SupabaseSyncBackend(),
                loadState: store.load,
                saveState: store.save
            ).restoreMissing(in: area)
        }
        heldDeletions.removeAll { $0.id == area }
        await sync(context)
    }

    private func changeState(_ change: (SyncStateStore) throws -> Void) async throws {
        let store = SyncStateStore(user: try await BackendClient.shared.auth.session.user.id)
        // A running sync would write its own memory back.
        try await exclusively { try change(store) }
    }

    /// Dates local changes without a network call, see `SyncEngine.noteChanges`.
    func noteChanges(_ context: ModelContext) {
        // Only once the first sign-in is done.
        guard !isRunning, AccountState.isCompleted,
              let user = BackendClient.shared.auth.currentSession?.user.id,
              !AccountTakeover.isPending(for: user) else { return }
        let store = SyncStateStore(user: user)
        // Only areas synced before are dated, so a first sign-in writes nothing.
        guard FileManager.default.fileExists(atPath: store.url.path) else { return }
        do {
            try SyncEngine(
                context: context,
                backend: SupabaseSyncBackend(),
                loadState: store.load,
                saveState: store.save
            ).noteChanges()
        } catch {
            AppLogger.persistence.error("Änderungen nicht vermerkt: \(error.localizedDescription)")
        }
    }

    /// Syncs and returns only once a sync started after this call has ended,
    /// also when one was already running.
    /// True when the run that was waited for went through. A run that failed,
    /// or that waits for the person to decide about another account, is false.
    @discardableResult
    func syncAndWait(_ context: ModelContext) async -> Bool {
        while isRunning { try? await Task.sleep(for: .milliseconds(200)) }
        await sync(context)
        while isRunning { try? await Task.sleep(for: .milliseconds(200)) }
        return lastRunSucceeded
    }

    /// As `syncAndWait`, and also false when this one area did not get through:
    /// a run with problems in single areas succeeds as a whole.
    func syncAndWait(_ context: ModelContext, sending area: UUID) async -> Bool {
        await syncAndWait(context) && !failedAreas.contains(area)
    }

    /// The area stays here as it is and is no longer synced or reported.
    func keepOnThisDevice(_ area: UUID) async throws {
        try await changeState { store in
            var state = store.load()
            state.households[SyncFormat.key(area)]?.detached = true
            try store.save(state)
        }
        lostAreas.removeAll { $0.id == area }
    }

    /// The caller removed the local copy.
    func dropLostArea(_ area: UUID) {
        lostAreas.removeAll { $0.id == area }
    }

    /// For when nobody waits in front of the app: leaving it, or a booking
    /// from the watch in the background. True when a run went through.
    @discardableResult
    func syncAutomatically(_ context: ModelContext) async -> Bool {
        guard UserDefaults.standard.bool(forKey: Self.automaticKey) else { return false }
        var synced = false
        // Leaving the app must not cut off the last upload. When iOS ends the
        // extra time early, the sync stops (each finished step is remembered)
        // and the time is handed back, or iOS would end the app.
        await BackgroundTime.run(
            begin: { expired in
                UIApplication.shared.beginBackgroundTask(withName: "backend-sync", expirationHandler: expired).rawValue
            },
            end: { UIApplication.shared.endBackgroundTask(UIBackgroundTaskIdentifier(rawValue: $0)) },
            work: {
                // The session may be renewed over the network: within the time.
                guard (try? await BackendClient.shared.auth.session) != nil else { return }
                await self.sync(context)
                // Another run took the request over: hold the time until it is
                // done. A cancelled sleep returns at once, so stop then.
                while self.isRunning, !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(200))
                }
                synced = self.lastRunSucceeded && !self.isRunning
            }
        )
        return synced
    }

    /// Runs `operation` while no sync does, and keeps one from starting.
    func exclusively(_ operation: () async throws -> Void) async throws {
        while isRunning { try await Task.sleep(for: .milliseconds(200)) }
        isRunning = true
        defer {
            isRunning = false
            // The next trigger catches up.
            runAgain = false
        }
        try await operation()
    }

    /// Changes made here that gave way to a newer version in the account.
    static func supersededNote(_ count: Int) -> [String] {
        switch count {
        case ..<1: []
        case 1: [String(localized: "Eine Änderung von diesem Gerät wurde nicht übernommen, weil es im Konto einen neueren Stand gab.")]
        default: [String(localized: "\(count) Änderungen von diesem Gerät wurden nicht übernommen, weil es im Konto einen neueren Stand gab.")]
        }
    }

    /// `localChanges` false is the idle interval: only the server is asked for
    /// news. Everything else (manual, after a save, leaving the app) is full.
    func sync(_ context: ModelContext, localChanges: Bool = true) async {
        plan.ask(localChanges: localChanges)
        if isRunning {
            runAgain = true
            return
        }
        isRunning = true
        defer { isRunning = false }
        repeat {
            runAgain = false
            let full = plan.take()
            lastRunSucceeded = false
            failedAreas = []
            do {
                let user = try await BackendClient.shared.auth.session.user.id
                showResults(of: user)
                let store = SyncStateStore(user: user)
                try context.save()
                // Another account than before: the person decides first.
                if try AccountTakeover.holdsSync(user: user, context: context) {
                    plan.retry()
                    return
                }
                // Older versions could leave duplicate records behind.
                if full { try DuplicateRecordCleaner.run(in: context) }
                let report = try await SyncEngine(
                    context: context,
                    backend: SupabaseSyncBackend(),
                    loadState: store.load,
                    saveState: store.save,
                    account: user,
                    otherStates: { AccountTakeover.otherAccountStates(besides: user) }
                ).sync(localChanges: full)
                // An unfinished run must not delay the upload to the next
                // full run: the next idle one is full again.
                if SyncRunPlan.needsRetry(report) { plan.retry() }
                lastSuccess = .now
                lastRunSucceeded = true
                failedAreas = report.failedAreas
                UserDefaults.standard.set(lastSuccess, forKey: Self.lastSuccessKey)
                superseded += report.supersededLocally
                let replaced = Self.supersededNote(report.supersededLocally)
                problems = (report.skippedReceipts > 0
                    ? [String(localized: "\(report.skippedReceipts) Belege sind zu groß oder der Speicher ist voll.")]
                    : []) + report.problems
                lostAreas = report.lostAreas
                SharingStatusStore.shared.note(report.pausedAreas)
                // Rarely asks; see there. The sync does not wait for it.
                Task { await SharingStatusStore.shared.refresh() }
                heldDeletions = report.heldDeletions
                let time = Date.now.formatted(date: .omitted, time: .standard)
                lastSummary = ([String(localized: "\(time): hochgeladen \(report.uploaded), gelöscht \(report.deletedRemotely), empfangen \(report.received)")]
                    + (report.skippedReceipts > 0 ? [String(localized: "Nicht abgeglichen (zu groß oder Speicher voll): \(report.skippedReceipts) Belege")] : [])
                    + report.problems
                    + replaced
                    + report.lostAreas.map { String(localized: "„\($0.name)“ ist nicht mehr im Konto.") })
                    .joined(separator: "\n")
            } catch {
                plan.retry()
                // The extra time ran out: not a failure to report, the next
                // run takes it up again.
                if Task.isCancelled { return }
                AppLogger.persistence.error("Abgleich fehlgeschlagen: \(error.localizedDescription)")
                lastSummary = String(localized: "Abgleich fehlgeschlagen: \(ServerMessage.german(error))")
                problems = [String(localized: "Der Abgleich ist fehlgeschlagen. Prüfe deine Internetverbindung.")]
            }
        } while runAgain
    }
}

/// Extra time after the app is left, handed back exactly once: when the work
/// is done, or at once when the system ends the time early. The work is then
/// cancelled.
@MainActor
enum BackgroundTime {
    @MainActor
    private final class Grant {
        var id: Int?
        var ended = false
    }

    static func run(
        begin: (_ expired: @escaping @MainActor @Sendable () -> Void) -> Int,
        end: @escaping @MainActor @Sendable (Int) -> Void,
        work: @escaping @MainActor () async -> Void
    ) async {
        let grant = Grant()
        let task = Task { @MainActor in await work() }
        let finish: @MainActor @Sendable () -> Void = {
            guard !grant.ended, let id = grant.id else { return }
            grant.ended = true
            end(id)
        }
        grant.id = begin {
            task.cancel()
            finish()
        }
        await task.value
        finish()
    }
}

/// Switches the automatic sync off while something runs that a sync must not
/// disturb, such as deleting the account, and puts the setting back as it
/// was afterwards, whether the work went through or not. The next account
/// then syncs by itself again.
enum AutomaticSyncPause {
    static func during(
        _ defaults: UserDefaults = .standard,
        _ work: () async throws -> Void
    ) async rethrows {
        let before = defaults.bool(forKey: SyncCoordinator.automaticKey)
        defaults.set(false, forKey: SyncCoordinator.automaticKey)
        defer { defaults.set(before, forKey: SyncCoordinator.automaticKey) }
        try await work()
    }
}

/// Whether the next run looks at local changes (upload) or only listens. A
/// run that did not finish its work asks for a full one again.
struct SyncRunPlan: Equatable {
    private(set) var full = false

    /// A caller asks; idle callers do not lower what is already asked for.
    mutating func ask(localChanges: Bool) {
        if localChanges { full = true }
    }

    /// Starts a run: its kind, and nothing is asked for any more.
    mutating func take() -> Bool {
        defer { full = false }
        return full
    }

    /// The run did not do all its work: the next one, also an idle one, is full.
    mutating func retry() { full = true }

    static func needsRetry(_ report: SyncReport) -> Bool {
        !report.problems.isEmpty || !report.pausedAreas.isEmpty
    }
}
