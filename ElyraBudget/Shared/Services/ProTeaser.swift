import SwiftUI

/// Shows a Pro feature with the user's own data, blurred, instead of a closed
/// door. Nothing behind the blur can be used.
struct ProTeaser<Content: View>: View {
    let title: LocalizedStringKey
    let message: LocalizedStringKey
    let feature: String
    @ViewBuilder let content: () -> Content

    @State private var showingUpgrade = false

    var body: some View {
        ZStack {
            content()
                .blur(radius: 7)
                .allowsHitTesting(false)
                .accessibilityHidden(true)

            VStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Mit Pro ansehen") {
                    showingUpgrade = true
                }
                .buttonStyle(.borderedProminent)
            }
            .multilineTextAlignment(.center)
            .padding(18)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding()
        }
        .sheet(isPresented: $showingUpgrade) {
            ProUpgradeView(feature: feature)
        }
    }
}
