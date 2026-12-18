import SwiftUI
import UIKit

extension View {
    /// Called when a swipe tries to close a sheet that is held open. SwiftUI
    /// holds it open with `interactiveDismissDisabled` but says nothing about
    /// the swipe.
    func onDismissAttempt(_ action: @escaping () -> Void) -> some View {
        background(
            DismissAttemptObserver(action: action)
                .frame(width: 0, height: 0)
                .accessibilityHidden(true)
        )
    }
}

private struct DismissAttemptObserver: UIViewControllerRepresentable {
    let action: () -> Void

    func makeUIViewController(context: Context) -> Probe {
        Probe()
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.action = action
        probe.install()
    }

    final class Probe: UIViewController {
        var action: (() -> Void)?

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        /// Takes the delegate of the sheet this view is in.
        func install() {
            var top: UIViewController = self
            while let parent = top.parent { top = parent }
            // Asking a controller that is not presented would make one up.
            guard let action, top.presentingViewController != nil,
                  let presentation = top.presentationController else { return }
            DismissAttemptDelegate.attach(to: presentation).action = action
        }
    }
}

/// Stands in front of the delegate SwiftUI set and passes everything on.
final class DismissAttemptDelegate: NSObject, UIAdaptivePresentationControllerDelegate {
    var action: (() -> Void)?
    private weak var original: UIAdaptivePresentationControllerDelegate?
    private static var key: UInt8 = 0

    static func attach(to presentation: UIPresentationController) -> DismissAttemptDelegate {
        // The controller keeps its delegate weakly, so it has to be held here.
        let proxy = objc_getAssociatedObject(presentation, &key) as? DismissAttemptDelegate
            ?? DismissAttemptDelegate()
        objc_setAssociatedObject(presentation, &key, proxy, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        if presentation.delegate !== proxy {
            proxy.original = presentation.delegate
            presentation.delegate = proxy
        }
        return proxy
    }

    func presentationControllerDidAttemptToDismiss(_ presentationController: UIPresentationController) {
        original?.presentationControllerDidAttemptToDismiss?(presentationController)
        action?()
    }

    override func responds(to aSelector: Selector!) -> Bool {
        super.responds(to: aSelector) || original?.responds(to: aSelector) == true
    }

    override func forwardingTarget(for aSelector: Selector!) -> Any? {
        original?.responds(to: aSelector) == true ? original : super.forwardingTarget(for: aSelector)
    }
}
