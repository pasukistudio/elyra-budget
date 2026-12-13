import SwiftUI

/// Rounded card on the grouped page background.
struct DesignCard<Content: View>: View {
    static var cornerRadius: CGFloat { 24 }

    var padding: CGFloat = 16
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                DesignColor.card,
                in: RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
            )
    }
}

/// Head of a card: symbol tile, title, detail. Wraps with large type.
struct CardHeader: View {
    var title: Text
    var symbol: String
    var color: Color
    var detail: Text? = nil
    var showsChevron = false

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                tileAndTitle
                Spacer(minLength: 8)
                trailing
            }
            .lineLimit(1)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 12) { tileAndTitle }
                trailing
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var tileAndTitle: some View {
        IconTile(symbol: symbol, color: color, size: 32)
        title.font(.headline)
    }

    private var trailing: some View {
        HStack(spacing: 6) {
            detail?
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            if showsChevron {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
        }
    }
}

/// Heading between cards.
struct SectionTitle: View {
    var title: Text
    var trailing: Text? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
        layout {
            title
                .font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
            trailing?
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                // Sums stay on one line; the heading gives way.
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .layoutPriority(1)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

extension View {
    /// Keeps cards at a readable width on the iPad and centres them.
    func designContentWidth() -> some View {
        frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
    }
}
