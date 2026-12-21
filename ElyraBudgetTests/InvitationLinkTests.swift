import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
struct InvitationLinkTests {
    @Test func theBuiltLinkGivesItsCodeBack() {
        let url = InvitationLink.url(code: "abcd-efgh-jklm")
        #expect(url.absoluteString == "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM")
        #expect(InvitationLink.code(from: url) == "ABCDEFGHJKLM")
    }

    @Test(arguments: [
        "http://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM",
        "elyrabudget://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de.example.com/budget/join/?code=ABCDEFGHJKLM",
        "https://www.pasukistudio.de/budget/join/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de:8443/budget/join/?code=ABCDEFGHJKLM",
        "https://someone@pasukistudio.de/budget/join/?code=ABCDEFGHJKLM",
        "https://someone:secret@pasukistudio.de/budget/join/?code=ABCDEFGHJKLM",
        "https://example.com@evil.test/budget/join/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/join?code=ABCDEFGHJKLM",
        "https://pasukistudio.de/vita/join/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/../join/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/%6Aoin/?code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM#x",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM&next=1",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLM&code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/?Code=ABCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/?code=abcdefghjklm",
        "https://pasukistudio.de/budget/join/?code=ABCD-EFGH-JKLM",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKL",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKLMN",
        "https://pasukistudio.de/budget/join/?code=ABCDEFGHJKL0",
        "https://pasukistudio.de/budget/join/?code=%41BCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/?code=%D0%90BCDEFGHJKLM",
        "https://pasukistudio.de/budget/join/?code=",
        "https://pasukistudio.de/budget/join/"
    ])
    func anythingElseIsRefused(link: String) throws {
        let url = try #require(URL(string: link))
        #expect(InvitationLink.code(from: url) == nil)
    }

    @Test func theInboxKeepsOnlyAValidCodeOnce() throws {
        let inbox = InvitationInbox()
        inbox.open(try #require(URL(string: "https://example.com/?code=ABCDEFGHJKLM")))
        #expect(inbox.pending == nil && !inbox.isBusy)
        inbox.open(InvitationLink.url(code: "ABCDEFGHJKLM"))
        #expect(inbox.isBusy)
        #expect(inbox.take() == "ABCDEFGHJKLM")
        #expect(inbox.take() == nil)
    }

    /// The join page opens on top, and only once the app is ready. Nothing is
    /// joined by itself.
    @Test func aLinkOpensTheJoinPageOnceReady() async throws {
        try await WindowGate.shared.run { try await checkJoinPage() }
    }

    private func checkJoinPage() async throws {
        let container = try ModelContainer(
            for: BudgetGroup.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let inbox = InvitationInbox()
        let window = UIWindow(windowScene: scene)
        func host(ready: Bool) -> some View {
            Color.clear
                .invitationCapture(
                    ready: ready, accent: .blue, colorScheme: nil, inbox: inbox,
                    presenter: { [weak window] in
                        window?.rootViewController?.presentedViewController ?? window?.rootViewController
                    }
                )
                .modelContainer(container)
        }
        let root = UIHostingController(rootView: host(ready: false))
        window.rootViewController = root
        window.isHidden = false
        defer {
            root.dismiss(animated: false)
            window.isHidden = true
        }

        inbox.open(InvitationLink.url(code: "ABCDEFGHJKLM"))
        try await Task.sleep(for: .milliseconds(500))
        #expect(root.presentedViewController == nil)
        #expect(inbox.pending != nil)

        root.rootView = host(ready: true)
        for _ in 0..<50 where root.presentedViewController == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(root.presentedViewController != nil)
        #expect(inbox.pending == nil && inbox.isBusy)
    }
}
