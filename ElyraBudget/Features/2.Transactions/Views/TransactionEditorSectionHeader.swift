import SwiftUI

/// Looks like the headers of the system forms in the other editors.
struct TransactionEditorSectionHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.headline)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 16)
            .accessibilityAddTraits(.isHeader)
    }
}
