import Observation
import os
import SwiftData
import SwiftUI
import UIKit
import UserNotifications

/// Payments and receipts until the app can show them. Payments from the shortcut
/// are also kept in the queue until their editor is closed, so they survive the
/// app being ended in between.
@MainActor
@Observable
final class PaymentInbox {
    static let shared = PaymentInbox(queue: .standard)
    /// Set by tests, so the running app does not take their payments.
    @TaskLocal nonisolated static var override: PaymentInbox?

    private(set) var pending: [PaymentPrefill] = []
    /// Shared receipts being read right now.
    var reading = 0
    /// Receipts already taken from the inbox in this run of the app.
    @ObservationIgnored var takenReceipts: Set<String> = []
    @ObservationIgnored private let editors = NSHashTable<UIViewController>.weakObjects()
    @ObservationIgnored private let queue: PaymentQueue?
    /// Queued payments already taken in this run of the app.
    @ObservationIgnored private var takenPayments: Set<UUID> = []

    init(queue: PaymentQueue? = nil) {
        self.queue = queue
        loadQueued()
    }

    /// While a payment waits or its editor is open. SwiftUI cannot open a sheet
    /// of its own then, so automatic ones have to wait.
    var isBusy: Bool {
        !pending.isEmpty || reading > 0 || editors.allObjects.contains { $0.presentingViewController != nil }
    }

    func track(_ editor: UIViewController) {
        editors.add(editor)
    }

    func add(_ payment: PaymentPrefill) {
        pending.append(payment)
    }

    /// Keeps a payment from the shortcut. Throws if it could not be stored, so
    /// the shortcut reports it instead of losing it. False for a repeat.
    @discardableResult
    func record(_ entry: PaymentQueue.Entry) throws -> Bool {
        guard let queue else {
            add(PaymentPrefill(entry: entry))
            return true
        }
        let added = try queue.append(entry)
        loadQueued()
        return added
    }

    /// Takes over what waits in the queue, also from an earlier run of the app.
    func loadQueued() {
        guard let queue else { return }
        do {
            for entry in try queue.entries() where takenPayments.insert(entry.id).inserted {
                add(PaymentPrefill(entry: entry))
            }
        } catch {
            AppLogger.persistence.error("Vorgemerkte Zahlungen nicht lesbar: \(error)")
        }
    }

    /// Its editor was closed, saved or not.
    func finished(_ id: UUID) {
        UNUserNotificationCenter.current()
            .removeDeliveredNotifications(withIdentifiers: [PaymentNotification.identifier(for: id)])
        do {
            try queue?.remove(id)
        } catch {
            AppLogger.persistence.error("Vorgemerkte Zahlung nicht entfernt: \(error)")
        }
    }

    /// Reads new receipts from the share extension. Each stays in the inbox
    /// until its editor is closed, so it comes back after a crash or a quit.
    func collectReceipts(from inbox: SharedReceiptInbox? = SharedReceiptInbox()) async {
        guard let inbox else { return }
        let new = inbox.files().filter { !takenReceipts.contains($0.path) }
        takenReceipts.formUnion(new.map(\.path))
        if !new.isEmpty {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["shared-receipt"])
        }
        for file in new {
            reading += 1
            let facts = await ReceiptRecognizer.facts(of: file)
            add(PaymentPrefill(receipt: file, facts: facts))
            reading -= 1
        }
    }

    func takeNext() -> PaymentPrefill? {
        pending.isEmpty ? nil : pending.removeFirst()
    }
}

extension View {
    /// Opens a booking editor for each payment from a shortcut. Tests hand in
    /// their own inbox and window; without one it is the shared inbox, taken
    /// here on the main actor, because a default value could not reach it.
    @MainActor
    func paymentCapture(
        ready: Bool,
        selectedGroup: BudgetGroup?,
        accent: Color,
        colorScheme: ColorScheme?,
        inbox: PaymentInbox? = nil,
        presenter: (@MainActor () -> UIViewController?)? = nil
    ) -> some View {
        modifier(PaymentCaptureModifier(
            ready: ready,
            selectedGroup: selectedGroup,
            accent: accent,
            colorScheme: colorScheme,
            inbox: inbox ?? .shared,
            presenter: presenter
        ))
    }
}

/// The copy of a shared receipt that an editor made among the receipts.
@MainActor
final class SharedReceiptCopy {
    var filename: String?

    /// Cancelled, removed or refused as too large: then nothing points to it.
    func removeIfUnused(in context: ModelContext) {
        guard let filename else { return }
        TransactionReceiptService.removeFileIfUnused(named: filename, in: context)
    }
}

/// Reports once its editor is closed, saved or not.
private final class PaymentHost: UIHostingController<AnyView> {
    var closed: (() -> Void)?

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isBeingDismissed else { return }
        closed?()
    }
}

/// Presents on top of whatever is open. A sheet of the root view could not do
/// that without closing an editor with unsaved input first.
private struct PaymentCaptureModifier: ViewModifier {
    let ready: Bool
    let selectedGroup: BudgetGroup?
    let accent: Color
    let colorScheme: ColorScheme?
    let inbox: PaymentInbox
    let presenter: (@MainActor () -> UIViewController?)?

    @Environment(\.modelContext) private var modelContext
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.scenePhase) private var scenePhase
    @Query(sort: [SortDescriptor<BudgetGroup>(\.sortOrder), SortDescriptor<BudgetGroup>(\.createdAt)])
    private var groups: [BudgetGroup]

    private struct Trigger: Equatable {
        let ready: Bool
        let waiting: Int
    }

    func body(content: Content) -> some View {
        content
        // On its own task: reading must not be cut off by the next change.
        .onChange(of: ready && scenePhase == .active, initial: true) { _, collect in
            guard collect else { return }
            inbox.loadQueued()
            Task { await inbox.collectReceipts() }
        }
        .task(id: Trigger(
            ready: ready,
            waiting: inbox.pending.count
        )) {
            await showPending()
        }
    }

    private func showPending() async {
        guard ready else { return }
        while !inbox.pending.isEmpty, !Task.isCancelled {
            // Waits while the app is not in front, something else is on its way
            // in or out, or an alert is up.
            guard let presenter = presenter.map({ $0() }) ?? UIApplication.shared.topPresenter,
                  !presenter.isBeingPresented, !presenter.isBeingDismissed,
                  !(presenter is UIAlertController) else {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            guard let payment = inbox.takeNext() else { return }
            show(payment, on: presenter)
        }
    }

    private func show(_ payment: PaymentPrefill, on presenter: UIViewController) {
        let group = payment.area(selected: selectedGroup, among: groups)
        let transactions = (try? modelContext.fetch(FetchDescriptor<Transaction>())) ?? []
        let copy = SharedReceiptCopy()
        let editor = TransactionEditorView(
            payment: payment,
            sharedReceiptCopy: copy,
            suggestedBudget: payment.budget(in: group, from: transactions),
            group: group
        )
        .environment(\.appCurrencyCode, group?.currencyRawValue ?? AppCurrency.eur.rawValue)
        .environment(proAccess)
        .modelContainer(modelContext.container)
        .tint(accent)

        let host = PaymentHost(rootView: AnyView(editor))
        let context = modelContext.container.mainContext
        host.closed = { [inbox] in
            if let receipt = payment.receipt {
                SharedReceiptInbox()?.remove(receipt)
                copy.removeIfUnused(in: context)
            }
            if let id = payment.queueID {
                inbox.finished(id)
            }
        }
        host.overrideUserInterfaceStyle = switch colorScheme {
        case .dark: .dark
        case .light: .light
        default: .unspecified
        }
        // A swipe must not throw the payment away.
        host.isModalInPresentation = true
        inbox.track(host)
        presenter.present(host, animated: true)
    }
}

extension UIApplication {
    /// The view controller on top, to present over whatever is open.
    var topPresenter: UIViewController? {
        let scenes = connectedScenes.compactMap { $0 as? UIWindowScene }
        // Inactive still counts: a system prompt on top must not hold it back.
        let scene = scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.activationState == .foregroundInactive }
        var controller = scene?.keyWindow?.rootViewController
        while let presented = controller?.presentedViewController {
            controller = presented
        }
        return controller
    }
}
