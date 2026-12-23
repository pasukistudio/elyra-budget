import SwiftData
import SwiftUI

/// A month with what was spent on each day. Choosing a day leads to the day
/// view; days over the daily budget are tinted.
struct CalendarSheet: View {
    @Binding var selectedDay: Date?
    @Binding var selectedDate: Date
    let selectedGroup: BudgetGroup?
    let accent: Color

    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    @Query private var transactions: [Transaction]
    @Query private var fixedCosts: [FixedCost]
    @Query private var budgets: [Budget]
    @Query(filter: #Predicate<BudgetGroup> { !$0.isArchived })
    private var budgetGroups: [BudgetGroup]
    @Query private var savingsGoals: [SavingsGoal]
    @Query(sort: \UserSettings.updatedAt, order: .reverse)
    private var profiles: [UserSettings]

    /// The month on show, independent of the chosen day.
    @State private var month = Date()
    @State private var showingMonthPicker = false

    private let calendar = Calendar.autoupdatingCurrent
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 2), count: 7)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    DesignCard(padding: 12) { grid }
                        .contentShape(Rectangle())
                        .simultaneousGesture(
                            DragGesture(minimumDistance: 40)
                                .onEnded { value in
                                    guard let step = MonthSwipe.offset(for: value.translation) else { return }
                                    turn(step)
                                }
                        )
                        .accessibilityAction(named: "Vorheriger Monat") { turn(-1) }
                        .accessibilityAction(named: "Nächster Monat") { turn(1) }
                    AdaptiveStack {
                        Button {
                            selectedDay = .now
                            dismiss()
                        } label: {
                            Text("Heute").frame(maxWidth: .infinity)
                        }
                        Button {
                            selectedDay = nil
                            selectedDate = month
                            dismiss()
                        } label: {
                            Text("Ganzer Monat").frame(maxWidth: .infinity)
                        }
                    }
                    .designButtonStyle()
                    .controlSize(.large)
                }
                // The card sits directly below the title.
                .padding(.horizontal, 16)
                .padding(.bottom, 20)
                .designContentWidth()
            }
            .background(DesignColor.page)
            .navigationTitle("Datum wählen")
            .navigationBarTitleDisplayMode(.inline)
            .sheetToolbar()
            .sheet(isPresented: $showingMonthPicker) {
                MonthPickerSheet(selectedDate: $month)
            }
        }
        .onAppear { month = selectedDay ?? selectedDate }
    }

    private func turn(_ step: Int) {
        guard let next = calendar.date(byAdding: .month, value: step, to: month) else { return }
        withAnimation(.snappy) { month = next }
    }

    // MARK: - Raster

    private var dayBudget: DayBudget {
        DayBudget(
            month: month,
            limit: BudgetPlanFigures.monthlyLimit(
                selected: selectedGroup,
                groups: budgetGroups,
                budgets: budgets,
                currencyCode: currencyCode,
                month: month
            ),
            transactions: transactions,
            fixedCosts: fixedCosts,
            savingsGoals: savingsGoals,
            inArea: { AreaScope.contains($0, selected: selectedGroup, currencyCode: currencyCode) }
        )
    }

    private var grid: some View {
        // Counted once per update, shared by all cells.
        let figures = dayBudget
        let first = figures.month
        let blanks = (calendar.component(.weekday, from: first) - calendar.firstWeekday + 7) % 7

        return VStack(spacing: 8) {
            HStack {
                page("chevron.left", "Vorheriger Monat", -1)
                Spacer(minLength: 4)
                Button {
                    showingMonthPicker = true
                } label: {
                    monthTitle(first)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(.isHeader)
                .accessibilityHint("Monat wählen")
                .accessibilityIdentifier("calendar-month")
                Spacer(minLength: 4)
                page("chevron.right", "Nächster Monat", 1)
            }
            // Seven columns: the type in the grid only grows so far.
            VStack(spacing: 4) {
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(Array(weekdaySymbols.enumerated()), id: \.offset) { _, symbol in
                        Text(symbol)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityHidden(true)
                LazyVGrid(columns: columns, spacing: 4) {
                    ForEach(0..<(blanks + figures.dayCount), id: \.self) { index in
                        if index < blanks {
                            Color.clear.frame(height: 1)
                        } else if let date = calendar.date(
                            byAdding: DateComponents(day: index - blanks, hour: 12),
                            to: first
                        ) {
                            cell(date, figures: figures)
                        }
                    }
                }
                .id(first)
            }
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            legend(figures)
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 4)
        }
    }

    /// With large type the year gets its own line instead of being cut.
    @ViewBuilder
    private func monthTitle(_ month: Date) -> some View {
        if typeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                Text(month, format: .dateTime.month(.wide))
                Text(month, format: .dateTime.year())
            }
            .accessibilityElement(children: .combine)
        } else {
            Text(month, format: .dateTime.month(.wide).year())
        }
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.shortStandaloneWeekdaySymbols
        let start = calendar.firstWeekday - 1
        return Array(symbols[start...] + symbols[..<start])
    }

    private func legend(_ figures: DayBudget) -> Text {
        let marks = typeSize.isAccessibilitySize
            ? String(localized: "Punkt: Tag mit Buchungen")
            : String(localized: "Zahl: Ausgaben in \(currencyCode) · Punkt: Buchungen ohne Ausgaben")
        guard figures.limit > 0 else { return Text(verbatim: marks) }
        return Text(verbatim: "\(marks) · \(String(localized: "Getönt: über dem Tagesbudget"))")
    }

    private func page(_ symbol: String, _ label: LocalizedStringKey, _ step: Int) -> some View {
        Button {
            turn(step)
        } label: {
            Image(systemName: symbol)
                .fontWeight(.semibold)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(label)
    }

    private func cell(_ date: Date, figures: DayBudget) -> some View {
        let day = figures.day(of: date)
        let isSelected = selectedDay.map { calendar.isDate(date, inSameDayAs: $0) } ?? false
        let isToday = calendar.isDateInToday(date)
        let isOver = figures.limit > 0 && day.variable > figures.allowance
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return Button {
            selectedDay = date
            dismiss()
        } label: {
            VStack(spacing: 2) {
                Text(date, format: .dateTime.day())
                    .font(.callout.weight(isToday || isSelected ? .bold : .regular).monospacedDigit())
                    .foregroundStyle(isSelected ? accent.onColor : isToday ? accent.readable : Color.primary)
                Group {
                    if day.spent > 0, !typeSize.isAccessibilitySize {
                        Text(day.spent.asDouble, format: .number.precision(.fractionLength(0)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isSelected ? accent.onColor : Color.secondary)
                    } else {
                        Circle()
                            .fill(isSelected ? accent.onColor : Color.secondary)
                            .frame(width: 6, height: 6)
                            .opacity(day.bookingCount > 0 ? 1 : 0)
                    }
                }
                .frame(height: 16)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                isSelected ? accent : isOver ? DesignColor.over.opacity(0.16) : Color.clear,
                in: shape
            )
            .overlay {
                if isToday, !isSelected { shape.strokeBorder(accent, lineWidth: 2) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(DayText.title(date))
        .accessibilityValue(summary(day, isOver: isOver))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("calendar-day")
    }

    private func summary(_ day: DayBudget.Day, isOver: Bool) -> String {
        guard day.bookingCount > 0 else { return "" }
        let spent = day.spent.formatted(.currency(code: currencyCode))
        var parts = [String(localized: "\(spent) ausgegeben")]
        if day.income > 0 {
            let income = day.income.formatted(.currency(code: currencyCode))
            parts.append(String(localized: "\(income) eingenommen"))
        }
        if isOver {
            parts.append(String(localized: "Über dem Tagesbudget"))
        }
        return parts.joined(separator: ", ")
    }
}
