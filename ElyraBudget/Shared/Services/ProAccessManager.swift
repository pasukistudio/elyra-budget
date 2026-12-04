//
//  ProAccessManager.swift
//  ElyraBudget
//
//  Created by Pascal Smigielski on 05.08.26.
//

import Foundation
import Observation
import StoreKit

enum ProProductPlan: String, CaseIterable, Identifiable {
    case monthly
    case yearly
    case lifetime

    var id: String { rawValue }

    var productID: String {
        switch self {
        case .monthly: "de.pasukistudio.elyrabudget.pro.monthly"
        case .yearly: "de.pasukistudio.elyrabudget.pro.yearly"
        case .lifetime: "de.pasukistudio.elyrabudget.pro.lifetime.v1"
        }
    }

    var title: String {
        switch self {
        case .monthly: "Monatlich"
        case .yearly: "Jährlich"
        case .lifetime: "Für immer"
        }
    }

    var subtitle: String {
        switch self {
        case .monthly: "Flexibel monatlich kündbar"
        case .yearly: "Beste Wahl – günstiger als monatlich"
        case .lifetime: "Einmal zahlen, dauerhaft nutzen"
        }
    }
}

/// What the Pro page can offer for the selected plan.
enum ProOfferState: Equatable {
    case loading
    case available
    case failed(String)
}

@Observable
final class ProAccessManager {
    // MARK: - Pro-Status

    /// Gibt an, ob Elyra Budget Pro freigeschaltet ist.
    var hasPro: Bool

    #if os(macOS)
    private static let macTrialStartKey = "elyraBudget.macOSProTrialStartedAt"
    private static let macTrialDuration: TimeInterval = 7 * 24 * 60 * 60

    /// Der Testzeitraum gilt nur für die macOS-App. Der Startzeitpunkt wird
    /// gespeichert, damit ein Neustart die Testphase nicht zurücksetzt.
    private(set) var macTrialStartDate: Date?

    var isMacTrialActive: Bool {
        guard let macTrialStartDate else { return false }
        return Date().timeIntervalSince(macTrialStartDate) < Self.macTrialDuration
    }

    var macTrialDaysRemaining: Int {
        guard let macTrialStartDate else { return 0 }
        let remaining = Self.macTrialDuration - Date().timeIntervalSince(macTrialStartDate)
        guard remaining > 0 else { return 0 }
        return max(1, Int(ceil(remaining / (24 * 60 * 60))))
    }

    /// Nach Ablauf der macOS-Testphase ist die gesamte App nur noch mit Pro
    /// nutzbar. Auf iOS und iPadOS gibt es diese globale Sperre nicht.
    var requiresMacPro: Bool {
        !hasPro && !isMacTrialActive
    }
    #endif

    #if DEBUG
    private static let testingProKey = "elyraBudget.debug.proEnabled"
    /// Shows the app as a free user sees it, although debug builds have Pro.
    static let showFreeVersionKey = "elyraBudget.debug.showFreeVersion"
    #endif

    init() {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: Self.showFreeVersionKey) {
            hasPro = false
            return
        }
        #endif
        #if INTERNAL_PRO
        hasPro = true
        #else
        #if DEBUG
        hasPro = UserDefaults.standard.bool(forKey: Self.testingProKey)
        #else
        hasPro = false
        #endif
        #endif

        #if os(macOS)
        if let storedDate = UserDefaults.standard.object(forKey: Self.macTrialStartKey) as? Date {
            macTrialStartDate = storedDate
        } else {
            let startDate = Date()
            macTrialStartDate = startDate
            UserDefaults.standard.set(startDate, forKey: Self.macTrialStartKey)
        }
        #endif
    }

    static let productIDs = ProProductPlan.allCases.map(\.productID)
    private(set) var products: [String: Product] = [:]
    var selectedPlan: ProProductPlan = .yearly
    private(set) var isLoadingProduct = false
    /// Free trial length per product, only if this account may still use it.
    private(set) var trialDays: [String: Int] = [:]

    var selectedTrialDays: Int? { trialDays[selectedPlan.productID] }
    private(set) var isRestoringPurchases = false
    var purchaseError: String?
    #if STOREKIT_DIAGNOSTICS
    /// What happened during this launch, shown on the diagnostics screen.
    private(set) var storeEvents: [String] = []
    #endif

    private func record(_ event: @autoclosure () -> String) {
        #if STOREKIT_DIAGNOSTICS
        storeEvents.append("\(Date.now.formatted(date: .omitted, time: .standard)) \(event())")
        #endif
    }

    var selectedProduct: Product? {
        products[selectedPlan.productID]
    }

    // MARK: - Testfunktionen

    /// Aktiviert Pro für Entwicklung und Previews.
    func enableProForTesting() {
        hasPro = true
        #if DEBUG
        UserDefaults.standard.set(true, forKey: Self.testingProKey)
        #endif
    }

    /// Deaktiviert Pro für Entwicklung und Previews.
    func disableProForTesting() {
        hasPro = false
        #if DEBUG
        UserDefaults.standard.set(false, forKey: Self.testingProKey)
        #endif
    }

    /// Why the offers could not be loaded. Shown on the page with a retry,
    /// not as a failed purchase.
    private(set) var productLoadError: String?
    /// What restoring found, shown once it is done.
    var restoreMessage: String?

    var offerState: ProOfferState {
        Self.offerState(
            isLoading: isLoadingProduct,
            hasSelectedProduct: selectedProduct != nil,
            loadError: productLoadError
        )
    }

    nonisolated static func offerState(
        isLoading: Bool,
        hasSelectedProduct: Bool,
        loadError: String?
    ) -> ProOfferState {
        if hasSelectedProduct { return .available }
        if isLoading { return .loading }
        return .failed(loadError ?? unavailableMessage)
    }

    nonisolated static let unavailableMessage = "Das Pro-Angebot ist derzeit nicht verfügbar. Bitte versuche es später erneut."

    nonisolated static func restoreMessage(hasPro: Bool, failure: String?) -> String {
        if hasPro {
            return "Pro ist freigeschaltet."
        }
        if let failure {
            return "Deine Käufe konnten nicht wiederhergestellt werden. \(failure)"
        }
        return "Zu deinem Apple-Account wurde kein Kauf von Elyra Budget Pro gefunden."
    }

    @MainActor
    func loadProduct() async {
        guard products.count < Self.productIDs.count, !isLoadingProduct else { return }
        isLoadingProduct = true
        productLoadError = nil
        defer { isLoadingProduct = false }

        do {
            let loadedProducts = try await Product.products(for: Self.productIDs)
            let productsByID = Dictionary(
                uniqueKeysWithValues: loadedProducts.map { ($0.id, $0) }
            )
            products = productsByID
            await loadTrials(productsByID.values)

            if productsByID[selectedPlan.productID] == nil,
               let fallbackPlan = ProProductPlan.allCases.first(where: {
                   productsByID[$0.productID] != nil
               }) {
                selectedPlan = fallbackPlan
            }

            if productsByID.isEmpty {
                productLoadError = Self.unavailableMessage
            }
        } catch {
            record("Angebote nicht geladen: \(String(reflecting: error))")
            productLoadError = Self.unavailableMessage
        }
    }

    /// Reads the free trial that is set up in App Store Connect.
    @MainActor
    private func loadTrials(_ loaded: some Collection<Product>) async {
        var result: [String: Int] = [:]
        for product in loaded {
            guard let subscription = product.subscription,
                  let offer = subscription.introductoryOffer,
                  offer.paymentMode == .freeTrial,
                  await subscription.isEligibleForIntroOffer else { continue }
            let unitDays: Int = switch offer.period.unit {
            case .day: 1
            case .week: 7
            case .month: 30
            case .year: 365
            @unknown default: 0
            }
            result[product.id] = unitDays * offer.period.value * offer.periodCount
        }
        trialDays = result
    }

    @MainActor
    func refreshEntitlement() async {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: Self.showFreeVersionKey) {
            hasPro = false
            return
        }
        #endif
        #if INTERNAL_PRO
        hasPro = true
        return
        #else
        #if DEBUG
        if UserDefaults.standard.bool(forKey: Self.testingProKey) {
            hasPro = true
            return
        }
        #endif

        // Recalculate the entitlement from StoreKit instead of keeping a stale
        // in-memory value after a restore, revocation, or account change.
        // Compute first and assign once. Setting `hasPro = false` up front
        // made the UI (and on macOS the full-screen Pro gate) flicker on
        // every refresh.
        var entitled = false
        search: for productID in Self.productIDs {
            for await result in StoreKit.Transaction.currentEntitlements(for: productID) {
                guard case .verified(let transaction) = result else { continue }
                if transaction.productID == productID,
                   transaction.revocationDate == nil {
                    entitled = true
                    break search
                }
            }
        }
        if !entitled {
            entitled = await latestTransactionGrantsPro()
        }
        record("Prüfung: Pro \(entitled ? "ja" : "nein")")
        hasPro = entitled
        #endif
    }

    /// StoreKit sometimes lists no current entitlement although a valid
    /// purchase exists, so the newest transaction per product counts too.
    @MainActor
    private func latestTransactionGrantsPro() async -> Bool {
        for plan in ProProductPlan.allCases {
            guard case .verified(let transaction) = await StoreKit.Transaction.latest(for: plan.productID) else { continue }
            if Self.grantsPro(
                plan: plan,
                revoked: transaction.revocationDate != nil,
                upgraded: transaction.isUpgraded,
                expires: transaction.expirationDate,
                now: .now
            ) {
                record("Freigeschaltet über den letzten Kauf (\(plan.rawValue))")
                return true
            }
        }
        return false
    }

    nonisolated static func grantsPro(
        plan: ProProductPlan, revoked: Bool, upgraded: Bool, expires: Date?, now: Date
    ) -> Bool {
        guard !revoked, !upgraded else { return false }
        if plan == .lifetime { return true }
        guard let expires else { return false }
        return expires > now
    }

    @MainActor
    func listenForTransactionUpdates() async {
        for await result in StoreKit.Transaction.updates {
            guard case .verified(let transaction) = result else { continue }

            // One revoked product must not take Pro away while another one is
            // still valid, so recompute from all entitlements.
            if Self.productIDs.contains(transaction.productID) {
                await refreshEntitlement()
            }

            await transaction.finish()
        }
    }

    @MainActor
    func purchase(plan: ProProductPlan? = nil) async {
        let plan = plan ?? selectedPlan
        guard let product = products[plan.productID] else {
            purchaseError = "Das Pro-Angebot ist derzeit nicht verfügbar."
            return
        }

        do {
            let result = try await product.purchase()
            switch result {
            case .success(let verification):
                let transaction = try checkVerified(verification)
                record("Kauf bestätigt: \(transaction.productID), bis \(transaction.expirationDate?.formatted() ?? "unbegrenzt")")
                hasPro = true
                await transaction.finish()
            case .userCancelled:
                record("Kauf: abgebrochen")
            case .pending:
                record("Kauf: wartet auf Bestätigung")
                purchaseError = "Der Kauf wartet noch auf Bestätigung."
            @unknown default:
                purchaseError = "Der Kauf konnte nicht abgeschlossen werden."
            }
        } catch {
            record("Kauf fehlgeschlagen: \(String(reflecting: error))")
            purchaseError = error.localizedDescription
        }
    }

    @MainActor
    func restorePurchases() async {
        guard !isRestoringPurchases else { return }
        isRestoringPurchases = true
        defer { isRestoringPurchases = false }

        do {
            try await AppStore.sync()
            await refreshEntitlement()
            restoreMessage = Self.restoreMessage(hasPro: hasPro, failure: nil)
        } catch StoreKit.StoreKitError.userCancelled {
            // Closing the sign-in is no failure worth a message.
            await refreshEntitlement()
        } catch {
            record("Wiederherstellen fehlgeschlagen: \(String(reflecting: error))")
            // The purchases on this device may be enough even so.
            await refreshEntitlement()
            restoreMessage = Self.restoreMessage(hasPro: hasPro, failure: error.localizedDescription)
        }
    }

    private func checkVerified<T>(_ result: VerificationResult<T>) throws -> T {
        switch result {
        case .verified(let value):
            return value
        case .unverified:
            throw StoreKitError.failedVerification
        }
    }
}

private enum StoreKitError: Error {
    case failedVerification
}
