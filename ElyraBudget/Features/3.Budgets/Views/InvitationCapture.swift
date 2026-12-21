import Observation
import SwiftData
import SwiftUI
import UIKit

/// The code of an opened invitation link, until the join page can be shown. In
/// memory only.
@MainActor
@Observable
final class InvitationInbox {
    static let shared = InvitationInbox()

    private(set) var pending: String?
    @ObservationIgnored private weak var page: UIViewController?

    /// While a link waits or its page is open: nothing else opens by itself.
    var isBusy: Bool { pending != nil || page?.presentingViewController != nil }

    /// Anything that is not an invitation link is ignored.
    func open(_ url: URL) {
        if let code = InvitationLink.code(from: url) {
            pending = code
        }
    }

    func take() -> String? {
        defer { pending = nil }
        return pending
    }

    func track(_ page: UIViewController) {
        self.page = page
    }
}

extension View {
    /// Takes in invitation links and shows the join page on top of whatever is
    /// open. Tests hand in their own inbox and window.
    @MainActor
    func invitationCapture(
        ready: Bool,
        accent: Color,
        colorScheme: ColorScheme?,
        inbox: InvitationInbox? = nil,
        presenter: (@MainActor () -> UIViewController?)? = nil
    ) -> some View {
        modifier(InvitationCaptureModifier(
            ready: ready,
            accent: accent,
            colorScheme: colorScheme,
            inbox: inbox ?? .shared,
            presenter: presenter
        ))
    }
}

private struct InvitationCaptureModifier: ViewModifier {
    let ready: Bool
    let accent: Color
    let colorScheme: ColorScheme?
    let inbox: InvitationInbox
    let presenter: (@MainActor () -> UIViewController?)?

    @Environment(\.modelContext) private var modelContext

    private struct Trigger: Equatable {
        let ready: Bool
        let code: String?
    }

    func body(content: Content) -> some View {
        content
            .onOpenURL { inbox.open($0) }
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
                if let url = activity.webpageURL { inbox.open(url) }
            }
            .task(id: Trigger(ready: ready, code: inbox.pending)) {
                await showPending()
            }
    }

    private func showPending() async {
        while ready, inbox.pending != nil, !Task.isCancelled {
            // Waits while the app is not in front, something is on its way in or
            // out, or an alert is up.
            guard let presenter = presenter.map({ $0() }) ?? UIApplication.shared.topPresenter,
                  !presenter.isBeingPresented, !presenter.isBeingDismissed,
                  !(presenter is UIAlertController) else {
                try? await Task.sleep(for: .milliseconds(300))
                continue
            }
            guard let code = inbox.take() else { return }
            let page = UIHostingController(rootView: AccountJoinView(linkCode: code)
                .modelContainer(modelContext.container)
                .tint(accent))
            page.overrideUserInterfaceStyle = switch colorScheme {
            case .dark: .dark
            case .light: .light
            default: .unspecified
            }
            inbox.track(page)
            presenter.present(page, animated: true)
        }
    }
}
