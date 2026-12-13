import SwiftUI

struct TransactionEditorNoteSection: View {
    @Binding var note: String
    let cardBackground: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TransactionEditorSectionHeader(title: "Notiz")

            TextField("Optional", text: $note, axis: .vertical)
                .lineLimit(2 ... 8)
                .padding(.horizontal, 17)
                .padding(.vertical, 15)
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }
}
