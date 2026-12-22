import SwiftUI

/// Symbolwahl aus derselben Sammlung wie auf iOS.
struct MacIconPicker: View {
    @Binding var selection: String
    let colorHex: String
    @State private var shown = false
    @State private var search = ""
    @Environment(\.locale) private var locale

    private var symbols: [String] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return CategoryIconLibrary.all.map(\.systemName) }
        return CategoryIconLibrary.all.filter { $0.matches(query, locale: locale) }.map(\.systemName)
    }

    var body: some View {
        LabeledContent("Symbol") {
            Button { shown = true } label: {
                MacIcon(symbol: selection, hex: colorHex)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Symbol wählen")
            .popover(isPresented: $shown, arrowEdge: .trailing) {
                VStack(spacing: 10) {
                    TextField("Suchen", text: $search)
                        .textFieldStyle(.roundedBorder)
                    ScrollView {
                        LazyVGrid(columns: Array(repeating: GridItem(.fixed(34)), count: 8), spacing: 6) {
                            ForEach(symbols, id: \.self) { symbol in
                                Button {
                                    selection = symbol
                                    shown = false
                                } label: {
                                    Image(systemName: symbol)
                                        .frame(width: 32, height: 32)
                                        .background(
                                            symbol == selection ? Color.accentColor.opacity(0.25) : .clear,
                                            in: .rect(cornerRadius: 6)
                                        )
                                        .contentShape(.rect)
                                }
                                .buttonStyle(.plain)
                                .help(CategoryIconLibrary.displayName(for: symbol, locale: locale))
                            }
                        }
                    }
                }
                .padding(12)
                .frame(width: 340, height: 320)
            }
        }
    }
}

struct MacColorPicker: View {
    @Binding var selection: String

    var body: some View {
        Picker("Farbe", selection: $selection) {
            ForEach(ColorPreset.allCases) { Text($0.title).tag($0.hex) }
            // Eine auf iOS gewählte eigene Farbe bleibt erhalten.
            if !ColorPreset.allCases.contains(where: { $0.hex == selection }) {
                Text("Eigene").tag(selection)
            }
        }
    }
}
