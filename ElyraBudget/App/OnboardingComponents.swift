import SwiftUI

struct BudgetTemplate: Identifiable {
    let name: String
    let iconName: String
    let iconColorHex: String
    let limit: Decimal

    var id: String { name }
}

struct StarterExample: Identifiable {
    let id: String
    let title: String
    let description: String
    let iconName: String
    let iconColorHex: String
    let amount: Decimal
}

struct OnboardingPage<Content: View>: View {
    let title: LocalizedStringKey
    let systemImage: String
    let description: LocalizedStringKey
    @ViewBuilder let content: () -> Content

    init(
        title: LocalizedStringKey,
        systemImage: String,
        description: LocalizedStringKey,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.systemImage = systemImage
        self.description = description
        self.content = content
    }

    var body: some View {
        // Centred while it fits; with large text the page scrolls.
        GeometryReader { space in
            ScrollView {
                page
                    .frame(maxWidth: .infinity, minHeight: space.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private var page: some View {
        VStack(spacing: 22) {
            Spacer()
            hero
            .frame(width: 104, height: 104)
            .shadow(color: .accentColor.opacity(0.25), radius: 18, y: 8)
            Text(title)
                .font(.title2.bold())
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(description)
                .font(.body)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal)
            content()
                .frame(maxWidth: .infinity)
            Spacer()
        }
        .padding()
    }

    var hero: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [.accentColor, .accentColor.opacity(0.7)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: systemImage)
                .font(.system(size: 48, weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

struct OnboardingPageHeader: View {
    let title: LocalizedStringKey
    let systemImage: String
    let description: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: systemImage)
                .font(.title2.bold())
            Text(description)
                .foregroundStyle(.secondary)
        }
    }

}
