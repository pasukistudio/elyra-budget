import SwiftUI

/// Chooses month and year for the tabs: the twelve months of a year, arrows and
/// a sideways swipe for other years, and the way back to the current month.
struct MonthGridPicker: View {
    @Binding var selectedDate: Date
    let accent: Color

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var year = 0

    private var calendar: Calendar { .autoupdatingCurrent }

    var body: some View {
        NavigationStack {
            grid
                .navigationTitle("Monat wählen")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Schließen", systemImage: "xmark") { dismiss() }
                    }
                }
        }
        .tint(accent)
        .frame(minWidth: 320, minHeight: 440)
        .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.medium])
        .presentationDragIndicator(.visible)
        // Opaque: the glass of the system lets the cards show through.
        .presentationBackground(DesignColor.page)
        .onAppear { year = calendar.component(.year, from: selectedDate) }
    }

    private var grid: some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack {
                    step("chevron.left", "Vorheriges Jahr", -1)
                    Spacer()
                    Text(verbatim: String(year))
                        .font(.title3.weight(.bold).monospacedDigit())
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    step("chevron.right", "Nächstes Jahr", 1)
                }

                LazyVGrid(
                    columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 2 : 3),
                    spacing: 8
                ) {
                    ForEach(MonthGrid.months(of: year, calendar: calendar), id: \.self) { month in
                        cell(month)
                    }
                }

                Button {
                    choose(.now)
                } label: {
                    Text("Aktueller Monat")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(accent.readable)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(accent.opacity(0.14), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("month-grid-current")
            }
            .padding(20)
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 40)
                    .onEnded { value in
                        guard let offset = MonthSwipe.offset(for: value.translation) else { return }
                        turn(offset)
                    }
            )
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(DesignColor.page)
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, _ offset: Int) -> some View {
        Button {
            turn(offset)
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(!MonthGrid.years(around: .now, calendar: calendar).contains(year + offset))
        .accessibilityLabel(label)
    }

    private func turn(_ offset: Int) {
        guard MonthGrid.years(around: .now, calendar: calendar).contains(year + offset) else { return }
        withAnimation(.snappy) { year += offset }
    }

    private func cell(_ month: Date) -> some View {
        let isSelected = calendar.isDate(month, equalTo: selectedDate, toGranularity: .month)
        let isCurrent = calendar.isDate(month, equalTo: .now, toGranularity: .month)
        return Button {
            choose(month)
        } label: {
            Text(month, format: .dateTime.month(.abbreviated))
                .font(.body.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .foregroundStyle(isSelected ? accent.onColor : Color.primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(
                    isSelected ? accent : DesignColor.card,
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay {
                    if isCurrent, !isSelected {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(accent, lineWidth: 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(month.formatted(.dateTime.month(.wide).year()))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("month-grid-cell")
    }

    private func choose(_ month: Date) {
        selectedDate = MonthGrid.selection(for: month, calendar: calendar)
        dismiss()
    }
}

nonisolated enum MonthGrid {
    static func months(of year: Int, calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        guard let first = calendar.date(from: DateComponents(era: calendar.component(.era, from: .now), year: year, month: 1, day: 1))
        else { return [] }
        return (0..<12).compactMap { calendar.date(byAdding: .month, value: $0, to: first) }
    }

    /// Ten years back and ahead, as in the other month picker.
    static func years(around date: Date, calendar: Calendar = .autoupdatingCurrent) -> ClosedRange<Int> {
        let year = calendar.component(.year, from: date)
        return (year - 10)...(year + 10)
    }

    /// The current month keeps today, so that what is added there gets today's
    /// date; any other month starts on its first day.
    static func selection(for month: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.isDate(month, equalTo: now, toGranularity: .month)
            ? now
            : calendar.dateInterval(of: .month, for: month)?.start ?? month
    }
}

/// The chosen month under the title. Before iOS 26 the title has no second line,
/// so it is the head of the content.
struct MonthHeadLine: ViewModifier {
    let month: Date

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
        } else {
            content.rootHeader {
                Text(month, format: .dateTime.month(.wide).year())
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 4)
            }
        }
    }
}
