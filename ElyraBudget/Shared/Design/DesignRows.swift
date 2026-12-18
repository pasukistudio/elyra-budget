import SwiftUI

/// Side by side; stacked with accessibility text sizes.
struct AdaptiveStack<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: spacing))
            : AnyLayout(HStackLayout(spacing: spacing))
        layout { content }
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A figure with its label.
struct StatValue: View {
    var title: Text
    var value: Text
    var color: Color = .primary
    var alignment: HorizontalAlignment = .leading

    var body: some View {
        VStack(alignment: alignment, spacing: 2) {
            title
                .font(.caption)
                .foregroundStyle(.secondary)
            value
                .font(.headline.monospacedDigit())
                .foregroundStyle(color == .primary ? color : color.readable)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Symbol, title with subtitle, amount on the right. With large type the
/// amount moves below.
struct MoneyRow: View {
    var symbol: String
    var color: Color
    var title: Text
    var subtitle: Text
    var amount: Text
    var amountColor: Color = .primary
    var note: Text? = nil
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        HStack(spacing: 12) {
            IconTile(symbol: symbol, color: color, size: 34)
            if typeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 2) {
                    texts
                    amounts(.leading)
                }
                Spacer(minLength: 0)
            } else {
                VStack(alignment: .leading, spacing: 2) { texts }
                Spacer(minLength: 8)
                amounts(.trailing)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var texts: some View {
        title
            .font(.body.weight(.medium))
            .foregroundStyle(.primary)
        subtitle
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func amounts(_ alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 2) {
            amount
                .font(.body.weight(.semibold).monospacedDigit())
                .foregroundStyle(amountColor == .primary ? amountColor : amountColor.readable)
            note?
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        // An amount never breaks inside the number; the title gives way.
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .layoutPriority(1)
        // Only the width makes it smaller, not a list row that is still
        // finding its height.
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Card with rows and dividers between them.
struct RowCard<Data: RandomAccessCollection, Row: View>: View where Data.Element: Identifiable {
    var items: Data
    @ViewBuilder var row: (Data.Element) -> Row

    var body: some View {
        DesignCard(padding: 0) {
            VStack(spacing: 0) {
                ForEach(items) { item in
                    row(item)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                    if item.id != items.last?.id {
                        Divider().padding(.leading, 60)
                    }
                }
            }
        }
    }
}

/// Look of a filter chip; the caller wraps it in a button.
struct FilterChip: View {
    var label: Text
    var symbol: String? = nil
    var isSelected: Bool
    var accent: Color

    var body: some View {
        HStack(spacing: 6) {
            if let symbol {
                Image(systemName: symbol).accessibilityHidden(true)
            }
            label
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(isSelected ? accent : DesignColor.card, in: Capsule())
        .foregroundStyle(isSelected ? accent.onColor : Color.primary)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Small coloured label such as "PRO". Without a colour it follows the tint
/// of the surrounding view, which is the accent colour of the app.
struct StatusBadge: View {
    var text: Text
    var color: Color?

    var body: some View {
        if let color {
            label
                .background(color.opacity(0.15), in: Capsule())
                .foregroundStyle(color.readable)
        } else {
            label
                .background(.tint.opacity(0.15), in: Capsule())
                .foregroundStyle(.tint)
        }
    }

    private var label: some View {
        text
            .font(.caption.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
    }
}

/// Sign and words close together. Inside a list the system's labels keep a
/// wide column for the sign.
struct ButtonTitleLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 6) {
            configuration.icon
            configuration.title
        }
    }
}

extension LabelStyle where Self == ButtonTitleLabelStyle {
    static var button: ButtonTitleLabelStyle { ButtonTitleLabelStyle() }
}
