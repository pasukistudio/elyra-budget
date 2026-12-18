import SwiftUI

/// The months around the chosen one. Every other month is reachable through
/// the button at the end; with accessibility text sizes arrows step through.
struct MonthStrip: View {
    @Binding var selectedDate: Date
    let accent: Color
    let pickMonth: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                stepper
            } else {
                strip
            }
        }
        .sensoryFeedback(.selection, trigger: MonthStripWindow.start(of: selectedDate))
    }

    private var strip: some View {
        HStack(spacing: 4) {
            ForEach(MonthStripWindow.months(around: selectedDate), id: \.self) { month in
                cell(month)
            }
            Button("Monat wählen", systemImage: "chevron.down", action: pickMonth)
                .labelStyle(.iconOnly)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
        }
    }

    private var stepper: some View {
        HStack {
            step("chevron.left", "Vorheriger Monat", -1)
            Spacer(minLength: 4)
            Button(action: pickMonth) {
                Text(selectedDate, format: .dateTime.month(.abbreviated).year())
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Monat wählen")
            .accessibilityValue(selectedDate.formatted(.dateTime.month(.wide).year()))
            Spacer(minLength: 4)
            step("chevron.right", "Nächster Monat", 1)
        }
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, _ value: Int) -> some View {
        Button {
            selectedDate = MonthStripWindow.month(value, from: selectedDate)
        } label: {
            Image(systemName: symbol)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func cell(_ month: Date) -> some View {
        let isSelected = Calendar.autoupdatingCurrent.isDate(month, equalTo: selectedDate, toGranularity: .month)
        let isThisYear = Calendar.autoupdatingCurrent.isDate(month, equalTo: .now, toGranularity: .year)
        return Button {
            withAnimation(.snappy) { selectedDate = month }
        } label: {
            VStack(spacing: 0) {
                Text(month, format: .dateTime.month(.abbreviated))
                    .font(.callout.weight(.semibold))
                if !isThisYear {
                    Text(month, format: .dateTime.year())
                        .font(.caption2)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .foregroundStyle(isSelected ? accent.onColor : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 4)
            .background(
                isSelected ? accent : Color.clear,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(month.formatted(.dateTime.month(.wide).year()))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Which months the strip shows: two before the chosen one and one after it.
nonisolated enum MonthStripWindow {
    static func start(of date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? date
    }

    /// The same day in another month, as far as that month has it.
    static func month(_ offset: Int, from date: Date, calendar: Calendar = .autoupdatingCurrent) -> Date {
        calendar.date(byAdding: .month, value: offset, to: date) ?? date
    }

    static func months(around date: Date, calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        let first = start(of: date, calendar: calendar)
        return (-2...1).map { month($0, from: first, calendar: calendar) }
    }
}
