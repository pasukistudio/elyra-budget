// Only in special test builds (STOREKIT_DIAGNOSTICS), never in the App Store.
#if STOREKIT_DIAGNOSTICS
import StoreKit
import SwiftUI
import UIKit

/// Shows what StoreKit tells the app, to find out why a purchase does not count.
struct StoreDiagnosticsView: View {
    @Environment(ProAccessManager.self) private var proAccess
    @State private var report = "Wird gelesen …"

    var body: some View {
        ScrollView {
            Text(report)
                .font(.caption.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
        }
        .navigationTitle("Kaufdiagnose")
        .toolbar {
            Button("Kopieren") { UIPasteboard.general.string = report }
        }
        .task { report = await makeReport() }
    }

    private func makeReport() async -> String {
        await proAccess.refreshEntitlement()
        var lines = ["Pro: \(proAccess.hasPro)", "Kaufen erlaubt: \(AppStore.canMakePayments)"]
        let storefront = await Storefront.current
        lines.append("Store: \(storefront?.countryCode ?? "unbekannt")")
        do {
            switch try await AppTransaction.shared {
            case .verified(let app): lines.append("App: geprüft, \(app.environment.rawValue)")
            case .unverified(let app, let error): lines.append("App: UNGEPRÜFT, \(app.environment.rawValue), \(error)")
            }
        } catch {
            lines.append("App: Fehler \(String(reflecting: error))")
        }
        lines.append("Angebote geladen: \(proAccess.products.count)")

        for plan in ProProductPlan.allCases {
            lines.append("")
            lines.append("[\(plan.rawValue)]")
            var current = 0
            for await _ in StoreKit.Transaction.currentEntitlements(for: plan.productID) { current += 1 }
            lines.append("aktuelle Rechte: \(current)")
            switch await StoreKit.Transaction.latest(for: plan.productID) {
            case .none: lines.append("letzter Kauf: keiner")
            case .verified(let value): lines.append("letzter Kauf: geprüft, \(describe(value))")
            case .unverified(let value, let error): lines.append("letzter Kauf: UNGEPRÜFT, \(describe(value)), \(error)")
            }
            if let subscription = proAccess.products[plan.productID]?.subscription {
                do {
                    let statuses = try await subscription.status
                    lines.append("Abo-Status: " + (statuses.isEmpty ? "keiner" : statuses.map { String($0.state.rawValue) }.joined(separator: ",")))
                } catch {
                    lines.append("Abo-Status: Fehler \(String(reflecting: error))")
                }
            }
        }

        var all = 0
        for await _ in StoreKit.Transaction.all { all += 1 }
        var unfinished = 0
        for await _ in StoreKit.Transaction.unfinished { unfinished += 1 }
        lines.append("")
        lines.append("Käufe gesamt: \(all), offen: \(unfinished)")
        lines.append("")
        lines += proAccess.storeEvents
        return lines.joined(separator: "\n")
    }

    private func describe(_ value: StoreKit.Transaction) -> String {
        "bis \(value.expirationDate?.formatted() ?? "unbegrenzt"), widerrufen \(value.revocationDate != nil), ersetzt \(value.isUpgraded), \(value.environment.rawValue)"
    }
}
#endif
