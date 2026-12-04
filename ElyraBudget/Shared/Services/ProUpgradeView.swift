import Foundation
import StoreKit
import SwiftUI

private enum AppLegalLinks {
    static let privacyPolicy = URL(string: "https://pasukistudio.de/datenschutz/")!
    static let termsOfUse = URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!
}

struct ProUpgradeView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(ProAccessManager.self) private var proAccess

    let feature: String

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    hero
                    benefits
                    planSelection
                    purchaseAction
                }
                .padding(24)
            }
            .navigationTitle("Elyra Budget Pro")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Schließen") { dismiss() }
                }
            }
            .task { await proAccess.loadProduct() }
            .alert(
                "Kauf nicht möglich",
                isPresented: Binding(
                    get: { proAccess.purchaseError != nil },
                    set: { if !$0 { proAccess.purchaseError = nil } }
                )
            ) {
                Button("OK") { proAccess.purchaseError = nil }
            } message: {
                Text(proAccess.purchaseError ?? "")
            }
            .modifier(RestoreResultAlert())
        }
    }

    private var hero: some View {
        VStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [.accentColor, .accentColor.opacity(0.7)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "sparkles")
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 96, height: 96)

            Text("Mehr Überblick. Mehr Ruhe.")
                .font(.title.bold())
                .multilineTextAlignment(.center)

            // One wording for one feature or several ("Statistiken und Monatsberichte").
            Text("Enthalten in Elyra Budget Pro: \(feature)")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
    }

    private var benefits: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Das ist enthalten").font(.headline)
                Spacer()
                Text("Frei").frame(width: 44)
                Text("Pro").frame(width: 44).bold()
            }
            .font(.subheadline)

            comparison("Buchungen, Budgets, Fixkosten, Sparziele", free: true)
            comparison("Datensicherung und deine Geräte", free: true)
            comparison("Einladung in einen Haushalt annehmen", free: true)
            Divider()
            comparison("Haushalt teilen", detail: "Eine Person zahlt, Eingeladene nichts")
            comparison("Statistiken und Monatsberichte")
            comparison("Sparprognosen und Hinweise dazu")
            comparison("CSV-Import, CSV- und PDF-Export")
            comparison("Belege an Buchungen")
            comparison("Wiederkehrende Buchungen erkennen")
            comparison("Eigene Farben")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func comparison(
        _ title: LocalizedStringKey,
        detail: LocalizedStringKey? = nil,
        free: Bool = false
    ) -> some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Image(systemName: free ? "checkmark" : "minus")
                .foregroundStyle(free ? Color.accentColor : .secondary)
                .frame(width: 44)
                .accessibilityLabel(free ? "frei enthalten" : "nicht frei")
            Image(systemName: "checkmark")
                .foregroundStyle(.tint)
                .frame(width: 44)
                .accessibilityLabel("in Pro enthalten")
        }
        .font(.subheadline)
    }

    private var purchaseAction: some View {
        VStack(spacing: 10) {
            if proAccess.hasPro {
                Label("Pro ist bereits freigeschaltet", systemImage: "checkmark.seal.fill")
                    .foregroundStyle(.green)
            } else if let product = proAccess.selectedProduct {
                Button {
                    Task { await proAccess.purchase(plan: proAccess.selectedPlan) }
                } label: {
                    Group {
                        if let days = proAccess.selectedTrialDays {
                            Text("\(days) Tage kostenlos testen")
                        } else {
                            Text("Pro kaufen – \(product.displayPrice)")
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            } else if case .failed(let message) = proAccess.offerState {
                Label(message, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Erneut versuchen") {
                    Task { await proAccess.loadProduct() }
                }
                .buttonStyle(.bordered)
            } else {
                ProgressView("Pro-Angebot wird geladen …")
            }

            Button {
                Task { await proAccess.restorePurchases() }
            } label: {
                if proAccess.isRestoringPurchases {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Käufe wiederherstellen")
                }
            }
            .buttonStyle(.borderless)
            .disabled(proAccess.isRestoringPurchases)

            #if STOREKIT_DIAGNOSTICS
            NavigationLink("Kaufdiagnose") { StoreDiagnosticsView() }
                .font(.footnote)
            #endif

            if let days = proAccess.selectedTrialDays, let product = proAccess.selectedProduct {
                Text("\(days) Tage kostenlos, danach \(product.displayPrice). Während der Testphase jederzeit kündbar.")
                    .font(.footnote)
                    .multilineTextAlignment(.center)
            }

            Text("Du kannst Pro später jederzeit in deinen Apple‑Account‑Einstellungen verwalten.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Text(subscriptionTerms)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            HStack(spacing: 16) {
                Link("Datenschutz", destination: AppLegalLinks.privacyPolicy)
                Link("Nutzungsbedingungen (EULA)", destination: AppLegalLinks.termsOfUse)
            }
            .font(.footnote)
        }
    }

    private var planSelection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Wähle dein Pro-Modell")
                .font(.headline)

            ForEach(ProProductPlan.allCases) { plan in
                Button {
                    proAccess.selectedPlan = plan
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: proAccess.selectedPlan == plan
                              ? "checkmark.circle.fill"
                              : "circle")
                            .foregroundStyle(proAccess.selectedPlan == plan ? Color.accentColor : .secondary)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(plan.title)
                                .font(.headline)
                            Text(plan.subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        Spacer()

                        if let product = proAccess.products[plan.productID] {
                            Text(product.displayPrice)
                                .font(.headline)
                        } else if proAccess.isLoadingProduct {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Text("Nicht verfügbar")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(12)
                .background(
                    proAccess.selectedPlan == plan
                        ? Color.accentColor.opacity(0.12)
                        : Color.secondary.opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var subscriptionTerms: String {
        switch proAccess.selectedPlan {
        case .monthly, .yearly:
            "Das ausgewählte Abo verlängert sich automatisch, sofern es nicht mindestens 24 Stunden vor Ablauf gekündigt wird. Verwaltung und Kündigung erfolgen in den Apple‑Account‑Einstellungen."
        case .lifetime:
            "Für immer ist ein einmaliger Kauf ohne automatische Verlängerung."
        }
    }

}

#if os(macOS)
/// Vollbild-Hinweis für die macOS-App nach Ablauf des kostenlosen Testzeitraums.
struct MacProRequiredView: View {
    @Environment(ProAccessManager.self) private var proAccess
    @State private var showingUpgrade = false

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: 54, weight: .semibold))
                .foregroundStyle(.tint)

            VStack(spacing: 8) {
                Text("Elyra Budget Pro erforderlich")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)

                Text("Deine kostenlose 7-Tage-Testphase auf dem Mac ist abgelaufen. Kaufe Pro, um deine Budgets, Buchungen und alle Pro-Funktionen weiter auf dem Mac zu nutzen.")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
            }

            Button("Elyra Budget Pro freischalten") {
                showingUpgrade = true
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)

            Button {
                Task { await proAccess.restorePurchases() }
            } label: {
                if proAccess.isRestoringPurchases {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Käufe wiederherstellen")
                }
            }
            .buttonStyle(.borderless)
            .disabled(proAccess.isRestoringPurchases)
        }
        .padding(48)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .sheet(isPresented: $showingUpgrade) {
            ProUpgradeView(feature: "die Nutzung der Mac-App")
        }
        .alert(
            "Kauf nicht möglich",
            isPresented: Binding(
                get: { proAccess.purchaseError != nil },
                set: { if !$0 { proAccess.purchaseError = nil } }
            )
        ) {
            Button("OK") { proAccess.purchaseError = nil }
        } message: {
            Text(proAccess.purchaseError ?? "")
        }
        .modifier(RestoreResultAlert())
    }
}
#endif

/// Says what "Käufe wiederherstellen" found, also when nothing was found.
private struct RestoreResultAlert: ViewModifier {
    @Environment(ProAccessManager.self) private var proAccess

    func body(content: Content) -> some View {
        content.alert(
            "Käufe wiederherstellen",
            isPresented: Binding(
                get: { proAccess.restoreMessage != nil },
                set: { if !$0 { proAccess.restoreMessage = nil } }
            )
        ) {
            Button("OK") { proAccess.restoreMessage = nil }
        } message: {
            Text(proAccess.restoreMessage ?? "")
        }
    }
}
