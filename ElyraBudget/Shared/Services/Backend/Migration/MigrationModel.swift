#if ACCOUNT
import Foundation
import Observation
import SwiftData
import os

enum MigrationSituation: String, CaseIterable, Identifiable {
    case oneDevice
    case moreDevices
    case sharedOwner
    case invited

    var id: String { rawValue }

    var title: String {
        switch self {
        case .oneDevice: return "Nur dieses Gerät"
        case .moreDevices: return "Mehrere eigene Geräte"
        case .sharedOwner: return "Gemeinsamer Haushalt, ich habe ihn angelegt"
        case .invited: return "Ich wurde eingeladen"
        }
    }
}

/// The steps of the assistant. Local entries are only removed after the
/// transfer has been verified, so stopping at any point and starting again is
/// safe.
@MainActor
@Observable
final class MigrationModel {
    enum Step: Equatable {
        case intro
        case situation
        case signIn
        case backup
        case join
        case review([MigrationCheck.LocalOnly])
        case transfer
        case done(MigrationCheck.Counts)
        case failed([String])
    }

    struct Dependencies {
        var backend: any SyncBackend
        var loadState: () throws -> SyncState
        var saveState: (SyncState) throws -> Void
        var join: (String) async throws -> Void
        var backupDirectory: URL
        var defaults: UserDefaults
    }

    private(set) var step = Step.intro
    private(set) var isWorking = false
    private(set) var backupURL: URL?
    /// What the automatic repair before the transfer changed, if anything.
    private(set) var repairSummary: String?
    var situation = MigrationSituation.oneDevice
    var errorMessage: String?
    /// Duplicate bookings the transfer will remove from this device.
    private(set) var duplicateCount = 0

    /// In a shared household entries must not stay on one device only, or the
    /// two would show different figures for good.
    var removesLocalOnly: Bool { situation == .sharedOwner || situation == .invited }

    private let context: ModelContext
    private let dependencies: Dependencies

    init(context: ModelContext, dependencies: Dependencies) {
        self.context = context
        self.dependencies = dependencies
    }

    func start() {
        step = .situation
    }

    func chooseSituation(signedIn: Bool) {
        step = .signIn
        if signedIn { didSignIn() }
    }

    func didSignIn() {
        guard step == .signIn else { return }
        step = .backup
    }

    /// Writes the backup and looks for data that could not be transferred.
    func backUpAndCheck() async {
        await work {
            try context.save()
            let data = try ElyraBudgetBackupService.exportData(from: context)
            try FileManager.default.createDirectory(
                at: dependencies.backupDirectory, withIntermediateDirectories: true
            )
            let stamp = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
            let url = dependencies.backupDirectory
                .appending(path: "ElyraBudget-vor-Umstellung-\(stamp).json")
            try data.write(to: url, options: .atomic)
            AccountTakeover.pruneBackups(in: dependencies.backupDirectory, keeping: AccountTakeover.backupsKept)
            backupURL = url

            // The backup holds the state before; what the server would reject is
            // repaired now, and only what is left stops the switch.
            if let summary = try TransferRepair.run(context).summary { repairSummary = summary }
            let problems = try TransferCheck.run(context).problems
            if !problems.isEmpty {
                step = .failed(problems)
            } else if situation == .invited {
                step = .join
            } else {
                try await reviewOrTransfer()
            }
        }
    }

    /// Joining comes first, so the shared area is not created a second time.
    func join(code: String) async {
        await work {
            try await dependencies.join(code)
            try await reviewOrTransfer()
        }
    }

    /// For people who already joined the shared area earlier.
    func skipJoin() async {
        await work {
            try await reviewOrTransfer()
        }
    }

    /// `upload` false takes the listed entries off this device in a shared
    /// household and otherwise keeps them on this device only.
    func resolve(upload: Bool) async {
        guard case .review(let entries) = step else { return }
        await work {
            if !upload {
                try setAside(entries, remove: removesLocalOnly)
            }
            try await transfer()
        }
    }

    /// Set aside entries are not uploaded. Those to remove stay until the end.
    private func setAside(_ entries: [MigrationCheck.LocalOnly], remove: Bool) throws {
        guard !entries.isEmpty else { return }
        var state = try dependencies.loadState()
        state.held = (state.held ?? []).union(entries.map(\.id))
        if remove {
            state.obsolete = (state.obsolete ?? []).union(entries.map(\.id))
        }
        try dependencies.saveState(state)
    }

    func retry() {
        errorMessage = nil
        step = .backup
    }

    private func reviewOrTransfer() async throws {
        let check = MigrationCheck(context: context, backend: dependencies.backend)
        let entries = try await check.localOnly(state: dependencies.loadState())
        let duplicates = entries.filter(\.isDuplicate)
        let others = entries.filter { !$0.isDuplicate }
        // Remembered in the state, so a failed transfer does not forget them.
        try setAside(duplicates, remove: true)
        duplicateCount = try dependencies.loadState().obsolete?.count ?? 0
        if others.isEmpty {
            try await transfer()
        } else {
            step = .review(others)
        }
    }

    private func transfer() async throws {
        step = .transfer
        // The automatic sync must not run beside the assistant.
        dependencies.defaults.set(false, forKey: SyncCoordinator.automaticKey)
        while SyncCoordinator.shared.isRunning {
            try await Task.sleep(for: .milliseconds(200))
        }
        try context.save()
        let state = try dependencies.loadState()
        var latest = state
        let report = try await SyncEngine(
            context: context,
            backend: dependencies.backend,
            loadState: { state },
            saveState: { [dependencies] value in
                latest = value
                try dependencies.saveState(value)
            }
        ).sync()
        guard report.problems.isEmpty else {
            step = .failed(report.problems)
            return
        }
        let check = MigrationCheck(context: context, backend: dependencies.backend)
        let verification = try await check.verify(held: latest.held ?? [])
        guard verification.problems.isEmpty else {
            step = .failed(verification.problems)
            return
        }
        // From here on the earlier sync is off and cannot bring entries back.
        SwitchStage.markCompleted(dependencies.defaults)
        var counts = verification.counts
        if let obsolete = latest.obsolete, !obsolete.isEmpty {
            counts.removed = try check.removeLocally(obsolete)
            latest.held?.subtract(obsolete)
            latest.obsolete = nil
            try dependencies.saveState(latest)
        }
        dependencies.defaults.set(true, forKey: SyncCoordinator.automaticKey)
        step = .done(counts)
    }

    private func work(_ operation: () async throws -> Void) async {
        guard !isWorking else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await operation()
        } catch {
            AppLogger.persistence.error("Umstellung fehlgeschlagen: \(error.localizedDescription)")
            errorMessage = ServerMessage.german(error)
            if step == .transfer { step = .failed([ServerMessage.german(error)]) }
        }
    }
}
#endif
