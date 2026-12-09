import Supabase
import SwiftUI

/// One notice about sharing, with the way to Pro. Nothing is shown unless the
/// server checks Pro (`SharingNotice.of`).
struct SharingNoticeRow: View {
    let notice: SharingNotice
    /// Named where it is not clear which area is meant.
    var area: String?
    var dismiss: (() -> Void)?

    @State private var showingUpgrade = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: notice == .resumed ? "checkmark.circle" : "person.2")
                .foregroundStyle(notice == .resumed ? Color.green : Color.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                if let area {
                    Text(area).font(.subheadline.bold())
                }
                Text(notice.text)
                    .font(.subheadline)
                if let detail = notice.detail {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if notice.offersPro {
                    // The sheet hangs on the button: in a form, one on the row
                    // would be opened by a tap anywhere in it.
                    Button("Pro ansehen") { showingUpgrade = true }
                        .font(.subheadline)
                        .buttonStyle(.borderless)
                        .sheet(isPresented: $showingUpgrade) {
                            ProUpgradeView(feature: String(localized: "Geteilte Budgetbereiche"))
                        }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let dismiss {
                Button(action: dismiss) {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Hinweis ausblenden")
            }
        }
    }
}

/// The notice of one area on a form, if there is one.
struct AreaSharingNotice: View {
    let household: UUID
    var area: String?

    @State private var store = SharingStatusStore.shared

    var body: some View {
        if let notice = store.notice(for: household) {
            SharingNoticeRow(
                notice: notice,
                area: area,
                dismiss: notice == .resumed ? { store.dismiss(household) } : nil
            )
        }
    }
}

/// The hints at the top of the overview: grace period and "goes on again".
struct SharingOverviewHints: View {
    let areas: [BudgetGroup]

    @State private var store = SharingStatusStore.shared

    var body: some View {
        ForEach(areas) { area in
            if let notice = store.overviewNotice(for: area.id) {
                SharingNoticeRow(notice: notice, area: area.name) { store.dismiss(area.id) }
                    .padding(14)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }
}

/// Reports purchases to the account and keeps the sharing status current: at
/// the start, after a sign-in and when the app comes back.
private struct ProSharingModifier: ViewModifier {
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        content
            .task {
                for await _ in BackendClient.shared.auth.authStateChanges {
                    if BackendClient.shared.auth.currentSession == nil {
                        PurchaseLinker.shared.forget()
                        SharingStatusStore.shared.clear()
                    } else {
                        update()
                    }
                }
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active { update() }
            }
    }

    private func update() {
        // Each on its own: neither waits for the other.
        Task { await PurchaseLinker.shared.link() }
        Task { await SharingStatusStore.shared.refresh() }
    }
}

extension View {
    func proSharing() -> some View { modifier(ProSharingModifier()) }
}
