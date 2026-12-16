import Observation
import SwiftData
import SwiftUI
import UIKit

/// Payments handed over by a shortcut, until the app can show them. In memory
/// only: the shortcut runs in the app's own process.
@MainActor
@Observable
final class PaymentInbox {
    static let shared = PaymentInbox()
    /// Set by tests, so the running app does not take their payments.
    @TaskLocal nonisolated static var override: PaymentInbox?

    private(set) var pending: [PaymentPrefill] = []
    @ObservationIgnored private let editors = NSHashTable<UIViewController>.weakObjects()

    /// While a payment waits or its editor is open. SwiftUI cannot open a sheet
    /// of its own then, so automatic ones have to wait.
    var isBusy: Bool {
        !pending.isEmpty || editors.allObjects.contains { $0.presentingViewController != nil }
    }

    func track(_ editor: UIViewController) {
        editors.add(editor)
    }

    func add(_ payment: PaymentPrefill) {
        pending.append(payment)
    }

    func takeNext() -> PaymentPrefill? {
        pending.isEmpty ? nil : pending.removeFirst()
    }
}

extension View {
    /// Opens a booking editor for each payment from a shortcut. Tests hand in
    /// their own inbox and window.
    func paymentCapture(
        ready: Bool,
        selectedGroup: BudgetGroup?,
        accent: Color,
        colorScheme: ColorScheme?,
        inbox: PaymentInbox = .shared,
        presenter: (@MainActor () -> UIViewController?)? = nil
    ) -> some View {
        modifier(PaymentCaptureModifier(
            ready: ready,
            selectedGroup: selectedGroup,
            accent: accent,
            colorScheme: colorScheme,
            inbox: inbox,
            presenter: presenter
        ))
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
    @Query(sort: [SortDescriptor<BudgetGroup>(\.sortOrder), SortDescriptor<BudgetGroup>(\.createdAt)])
    private var groups: [BudgetGroup]

    private struct Trigger: Equatable {
        let ready: Bool
        let waiting: Int
    }

    func body(content: Content) -> some View {
        content.task(id: Trigger(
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
            guard let presenter = presenter.map({ $0() }) ?? Self.topController,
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
        let editor = TransactionEditorView(
            payment: payment,
            suggestedBudget: payment.budget(in: group, from: transactions),
            group: group
        )
        .environment(\.appCurrencyCode, group?.currencyRawValue ?? AppCurrency.eur.rawValue)
        .environment(proAccess)
        .modelContainer(modelContext.container)
        .tint(accent)

        let host = UIHostingController(rootView: editor)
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

    private static var topController: UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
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
