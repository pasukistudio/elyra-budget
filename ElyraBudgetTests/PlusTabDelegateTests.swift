import Testing
import UIKit
@testable import ElyraBudget

@MainActor
struct PlusTabDelegateTests {
    private func tab(_ title: String) -> UITab {
        UITab(title: title, image: nil, identifier: title) { _ in UIViewController() }
    }

    @Test func thePlusIsRefusedAndOpensTheSheet() {
        let controller = UITabBarController(tabs: [tab("Übersicht"), tab("Erfassen")])
        var opened = 0
        PlusTabDelegate.install(on: controller, title: "Erfassen") { opened += 1 }
        let delegate = controller.delegate
        #expect(delegate?.tabBarController?(controller, shouldSelectTab: controller.tabs[1]) == false)
        #expect(opened == 1)
        #expect(delegate?.tabBarController?(controller, shouldSelectTab: controller.tabs[0]) == true)
        #expect(opened == 1)
    }

    /// Installed again after every update; it must not end up in front of itself.
    @Test func installingAgainKeepsOneDelegate() {
        let controller = UITabBarController(tabs: [tab("Erfassen")])
        PlusTabDelegate.install(on: controller, title: "Erfassen") {}
        let first = controller.delegate as? PlusTabDelegate
        PlusTabDelegate.install(on: controller, title: "Erfassen") {}
        #expect(controller.delegate === first)
        #expect(first?.original == nil)
    }
}
