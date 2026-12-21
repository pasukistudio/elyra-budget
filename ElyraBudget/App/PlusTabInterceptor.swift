import ObjectiveC
import SwiftUI
import UIKit

/// Keeps the plus of the tab bar from being selected. Left to SwiftUI, UIKit
/// first switches to the empty tab behind it and back again: the page on screen
/// flickers before the sheet comes. So a delegate in front of SwiftUI's own one
/// refuses the selection; everything else is passed on. Should it ever not be
/// asked, the tab selection of the root view still opens the sheet.
struct PlusTabInterceptor: UIViewControllerRepresentable {
    let title: String
    let onPlus: () -> Void

    func makeUIViewController(context: Context) -> Probe {
        Probe()
    }

    func updateUIViewController(_ probe: Probe, context: Context) {
        probe.title = title
        probe.onPlus = onPlus
        probe.install()
    }

    /// Only there to find the tab bar controller of its window.
    final class Probe: UIViewController {
        var onPlus: () -> Void = {}

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            install()
        }

        func install() {
            // After the pass, when the tab bar controller is in place.
            DispatchQueue.main.async { [weak self] in
                guard let self, let root = view.window?.rootViewController,
                      let tabs = Self.tabBarController(in: root) else { return }
                PlusTabDelegate.install(on: tabs, title: title ?? "", onPlus: onPlus)
            }
        }

        private static func tabBarController(in controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            return controller.children.lazy.compactMap { tabBarController(in: $0) }.first
        }
    }
}

final class PlusTabDelegate: NSObject, UITabBarControllerDelegate {
    private static var key: UInt8 = 0

    /// SwiftUI's own delegate.
    nonisolated(unsafe) weak var original: (any UITabBarControllerDelegate)?
    var title = ""
    var onPlus: () -> Void = {}

    /// The controller keeps it, as its `delegate` alone would not.
    static func install(on controller: UITabBarController, title: String, onPlus: @escaping () -> Void) {
        let delegate = objc_getAssociatedObject(controller, &key) as? PlusTabDelegate ?? PlusTabDelegate()
        objc_setAssociatedObject(controller, &key, delegate, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        delegate.title = title
        delegate.onPlus = onPlus
        if controller.delegate !== delegate {
            delegate.original = controller.delegate
            controller.delegate = delegate
        }
    }

    func tabBarController(_ controller: UITabBarController, shouldSelectTab tab: UITab) -> Bool {
        // The plus is the last tab; the title guards against another order.
        if tab === controller.tabs.last, tab.title == title {
            onPlus()
            return false
        }
        return original?.tabBarController?(controller, shouldSelectTab: tab) ?? true
    }

    nonisolated override func responds(to selector: Selector!) -> Bool {
        super.responds(to: selector) || original?.responds(to: selector) == true
    }

    nonisolated override func forwardingTarget(for selector: Selector!) -> Any? {
        original?.responds(to: selector) == true ? original : super.forwardingTarget(for: selector)
    }
}
