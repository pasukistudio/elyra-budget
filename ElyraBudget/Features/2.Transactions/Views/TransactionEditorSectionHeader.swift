import SwiftUI

struct TransactionEditorSectionHeader: View {
    let title: LocalizedStringKey

    var body: some View {
        Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
    }
}
