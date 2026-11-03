import SwiftUI

/// Shown when the persistent store cannot be opened. The existing store is
/// left untouched so no data is lost; the user can retry or contact support.
struct StoreFailureView: View {
    let error: Error

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.icloud.fill")
                .font(.system(size: 48))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            Text("Daten konnten nicht geladen werden")
                .font(.title2.bold())
                .multilineTextAlignment(.center)
            Text("Elyra Budget kann den Datenspeicher gerade nicht öffnen. Deine Daten wurden nicht verändert. Prüfe, ob du bei iCloud angemeldet bist und genügend Speicher frei ist, und starte die App neu.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Text(error.localizedDescription)
                .font(.footnote)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
        }
        .padding(32)
        .frame(maxWidth: 480)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
