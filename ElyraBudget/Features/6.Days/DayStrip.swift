import SwiftUI

/// The week of the chosen day, with the way back to the whole month. Takes the
/// place of the month strip as long as a day is chosen.
struct DayStrip: View {
    @Binding var selectedDay: Date?
    let day: Date
    /// Days that carry a booking, as start of day.
    let markedDays: Set<Date>
    let accent: Color
    let openCalendar: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private let calendar = Calendar.autoupdatingCurrent

    var body: some View {
        Group {
            if typeSize.isAccessibilitySize {
                // With very large type the date stands between the arrows.
                VStack(spacing: 4) {
                    stepper
                    wholeMonth
                }
            } else {
                VStack(spacing: 6) {
                    HStack {
                        Text(DayText.title(day))
                            .font(.headline)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityAddTraits(.isHeader)
                        wholeMonth
                    }
                    .padding(.leading, 4)
                    week
                }
            }
        }
        .sensoryFeedback(.selection, trigger: day)
    }

    private var wholeMonth: some View {
        Button("Ganzer Monat") {
            withAnimation(.snappy) { selectedDay = nil }
        }
        .font(.subheadline.weight(.semibold))
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
    }

    private var week: some View {
        HStack(spacing: 4) {
            ForEach(DayText.week(of: day, calendar: calendar), id: \.self) { date in
                cell(date)
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(
            DragGesture(minimumDistance: 30)
                .onEnded { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    move(value.translation.width > 0 ? -7 : 7)
                }
        )
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Vorherige Woche") { move(-7) }
        .accessibilityAction(named: "Nächste Woche") { move(7) }
    }

    private var stepper: some View {
        HStack {
            step("chevron.left", "Vorheriger Tag", -1)
            Spacer(minLength: 4)
            Button(action: openCalendar) {
                Text(day, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                    .font(.headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet den Kalender")
            Spacer(minLength: 4)
            step("chevron.right", "Nächster Tag", 1)
        }
    }

    private func step(_ symbol: String, _ label: LocalizedStringKey, _ days: Int) -> some View {
        Button {
            move(days)
        } label: {
            Image(systemName: symbol)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func move(_ days: Int) {
        guard let date = calendar.date(byAdding: .day, value: days, to: day) else { return }
        withAnimation(.snappy) { selectedDay = date }
    }

    private func cell(_ date: Date) -> some View {
        let isSelected = calendar.isDate(date, inSameDayAs: day)
        let isToday = calendar.isDateInToday(date)
        let marked = markedDays.contains(calendar.startOfDay(for: date))

        return Button {
            withAnimation(.snappy) { selectedDay = date }
        } label: {
            VStack(spacing: 1) {
                Text(date, format: .dateTime.weekday(.abbreviated))
                    .font(.caption2)
                    .foregroundStyle(isSelected ? accent.onColor : Color.secondary)
                Text(date, format: .dateTime.day())
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(isSelected ? accent.onColor : isToday ? accent.readable : Color.primary)
                Circle()
                    .fill(isSelected ? accent.onColor : Color.secondary.opacity(0.6))
                    .frame(width: 5, height: 5)
                    .opacity(marked ? 1 : 0)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity, minHeight: 44)
            .padding(.vertical, 2)
            .background(
                isSelected ? accent : Color.clear,
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(DayText.title(date))
        .accessibilityValue(marked ? String(localized: "mit Buchungen") : "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("day-cell")
    }
}

/// Dates as the day views say them.
enum DayText {
    /// Weekday, day and month; the year only when it is not the current one.
    static func title(_ date: Date, now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> String {
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
        }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide).year())
    }

    /// The seven days of the week of `date`, starting with the first weekday
    /// of the device.
    static func week(of date: Date, calendar: Calendar = .autoupdatingCurrent) -> [Date] {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? calendar.startOfDay(for: date)
        // Noon, so that no time change moves a day.
        return (0..<7).compactMap {
            calendar.date(byAdding: DateComponents(day: $0, hour: 12), to: start)
        }
    }
}

/// On views with figures of a whole month while a day is chosen.
struct WholeMonthHint: View {
    enum Subject {
        case budgets, statistics
    }

    let subject: Subject
    let day: Date

    var body: some View {
        let date = day.formatted(.dateTime.day().month(.wide))

        Label {
            switch subject {
            case .budgets:
                Text("Budgets gelten für den ganzen Monat. Der \(date) wirkt in Übersicht und Buchungen.")
            case .statistics:
                Text("Statistiken gelten für den ganzen Monat. Der \(date) wirkt in Übersicht und Buchungen.")
            }
        } icon: {
            Image(systemName: "info.circle")
        }
        .font(.footnote)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("whole-month-hint")
    }
}
