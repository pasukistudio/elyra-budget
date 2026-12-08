import Foundation
import StoreKit
import Supabase
import os

/// One current Pro purchase, as the server gets it.
struct SignedPurchase: Equatable {
    /// Signed by Apple; the server checks the signature itself.
    var jws: String
    /// What the purchase is. Apple may sign the same one again, so the signed
    /// text alone does not tell whether anything is new.
    var key: String
}

/// Tells the account which Pro purchases this device has (`link-purchase`), so
/// the server knows about them for shared areas (`supabase/design/pro-pruefung.md`).
///
/// Nothing in the app waits for this or depends on it: Pro is unlocked by
/// StoreKit alone. It only runs while signed in, failures stay silent and the
/// next occasion (start, return to the app, purchase update) tries again.
@MainActor
final class PurchaseLinker {
    static let shared = PurchaseLinker()
    /// What the server takes in one request.
    static let limit = 10

    private let account: () async -> UUID?
    private let purchases: () async -> [SignedPurchase]
    private let send: ([String]) async throws -> Void
    private let linked: () async -> Void

    /// What the server has acknowledged since the app started.
    private var sent: (user: UUID, keys: Set<String>)?
    private var last: Task<Void, Never>?

    init(
        account: @escaping () async -> UUID? = PurchaseLinker.signedInAccount,
        purchases: @escaping () async -> [SignedPurchase] = PurchaseLinker.currentPurchases,
        send: @escaping ([String]) async throws -> Void = PurchaseLinker.invoke,
        linked: @escaping () async -> Void = { await SharingStatusStore.shared.refresh(force: true) }
    ) {
        self.account = account
        self.purchases = purchases
        self.send = send
        self.linked = linked
    }

    /// Sends the current purchases unless the server already has them since
    /// this launch. `force` after a purchase or restore: then they go again, as
    /// the account they were linked to may have changed meanwhile.
    func link(force: Bool = false) async {
        // One after the other: the second then sees what the first has sent.
        let previous = last
        let task = Task {
            await previous?.value
            await run(force: force)
        }
        last = task
        await task.value
    }

    /// Signed out: the next sign-in sends again.
    func forget() {
        sent = nil
    }

    private func run(force: Bool) async {
        guard let user = await account() else { return }
        let current = Array(await purchases().prefix(Self.limit))
        guard !current.isEmpty else { return }
        let keys = Set(current.map(\.key))
        if !force, let sent, sent.user == user, sent.keys == keys { return }
        do {
            try await send(current.map(\.jws))
        } catch {
            AppLogger.persistence.error("Kauf nicht ans Konto gemeldet: \(error.localizedDescription)")
            return
        }
        sent = (user, keys)
        await linked()
    }

    // MARK: - App and server

    private static func signedInAccount() async -> UUID? {
        // The stored sign-in first: without one nothing goes to the network.
        guard BackendClient.shared.auth.currentSession != nil else { return nil }
        return try? await BackendClient.shared.auth.session.user.id
    }

    private static func currentPurchases() async -> [SignedPurchase] {
        var result: [SignedPurchase] = []
        for plan in ProProductPlan.allCases {
            var found = false
            for await entitlement in StoreKit.Transaction.currentEntitlements(for: plan.productID) {
                guard let purchase = signed(entitlement) else { continue }
                result.append(purchase)
                found = true
            }
            // As for unlocking Pro: StoreKit sometimes lists no current
            // entitlement although a valid purchase exists.
            if !found, let latest = await StoreKit.Transaction.latest(for: plan.productID),
               case .verified(let transaction) = latest,
               ProAccessManager.grantsPro(
                   plan: plan,
                   revoked: transaction.revocationDate != nil,
                   upgraded: transaction.isUpgraded,
                   expires: transaction.expirationDate,
                   now: .now
               ),
               let purchase = signed(latest) {
                result.append(purchase)
            }
        }
        return result
    }

    private static func signed(_ result: VerificationResult<StoreKit.Transaction>) -> SignedPurchase? {
        guard case .verified(let transaction) = result,
              transaction.revocationDate == nil,
              // Purchases from a local StoreKit file are not signed by Apple.
              transaction.environment != .xcode else { return nil }
        return SignedPurchase(
            jws: result.jwsRepresentation,
            key: "\(transaction.id)|\(transaction.expirationDate?.timeIntervalSince1970 ?? 0)"
        )
    }

    private static func invoke(_ transactions: [String]) async throws {
        try await BackendClient.shared.functions.invoke(
            "link-purchase",
            options: FunctionInvokeOptions(body: ["transactions": transactions])
        )
    }
}
