import SwiftUI

/// Platzhalter bis die Übersicht mit Daten vom Telefon folgt.
struct ContentView: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "eurosign.circle.fill")
                .font(.largeTitle)
                .foregroundStyle(.tint)
            Text("Elyra Budget")
                .font(.headline)
        }
    }
}

#Preview {
    ContentView()
}
