import SwiftData
import SwiftUI

// Übersicht, solange ein Tag gewählt ist.
extension OverviewView {
    /// The day figures of a month in the shown area.
    func dayBudget(month: Date) -> DayBudget {
        DayBudget(
            month: month,
            limit: monthlyLimit,
            transactions: transactions,
            fixedCosts: fixedCosts,
            savingsGoals: savingsGoals,
            inArea: { AreaScope.contains($0, selected: selectedGroup, currencyCode: currencyCode) }
        )
    }

    @ViewBuilder
    func dayCards(_ day: Date, monthTransactions: [Transaction], summary: AnalyticsSummary) -> some View {
        let figures = dayBudget(month: day)
        let bookings = monthTransactions.filter {
            Calendar.autoupdatingCurrent.isDate($0.date, inSameDayAs: day)
        }
        dayCard(day, figures: figures)
        monthCompactCard(summary)
        dayEntriesCard(day, bookings: bookings)
        dayFixedCard(day)
    }

    // MARK: - Tageskarte

    private func dayCard(_ date: Date, figures: DayBudget) -> some View {
        let day = figures.day(of: date)
        let calendar = Calendar.autoupdatingCurrent
        let isFuture = calendar.startOfDay(for: date) > calendar.startOfDay(for: .now)
            && day.bookingCount == 0
        let status = DayBudget.status(
            variable: day.variable,
            allowance: figures.allowance,
            limit: figures.limit,
            greenPercent: selectedGroup?.greenBudgetThreshold ?? profiles.first?.greenBudgetThreshold ?? 70,
            orangePercent: selectedGroup?.orangeBudgetThreshold ?? profiles.first?.orangeBudgetThreshold ?? 100
        )
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
            : AnyLayout(HStackLayout(spacing: 16))

        return DesignCard {
            VStack(alignment: .leading, spacing: 16) {
                layout {
                    dayFigures(day, status: status, isFuture: isFuture, hasLimit: figures.limit > 0)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if figures.limit > 0 {
                        dayRing(day, figures: figures, color: isFuture ? .gray : status.color)
                    }
                }
                Divider()
                if figures.limit > 0 {
                    dayValues(day, figures: figures)
                    dayExplanation(figures)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Für diesen Bereich ist noch kein Monatsbudget festgelegt.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    if selectedGroup != nil {
                        Button("Festlegen", systemImage: "pencil") {
                            showingSelectedGroupEditor = true
                        }
                        .buttonStyle(.bordered)
                        .accessibilityLabel("Monatsbudget festlegen")
                    }
                    StatValue(title: Text("Einnahmen"), value: money(day.income), color: DesignColor.income)
                }
            }
        }
        .accessibilityIdentifier("day-card")
    }

    private func dayFigures(
        _ day: DayBudget.Day,
        status: MonthlyBudgetStatus,
        isFuture: Bool,
        hasLimit: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if isFuture {
                Label("Kommender Tag", systemImage: "clock.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            } else if hasLimit {
                Label(dayStatusTitle(status), systemImage: status.symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(status.color.readable)
            }
            money(day.spent)
                .font(.largeTitle.weight(.bold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.5)
            Text("ausgegeben")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if day.fixed != 0 {
                Text("davon Fixkosten \(day.fixed.formatted(.currency(code: currencyCode)))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            if day.saving != 0 {
                Text("davon Sparen \(day.saving.formatted(.currency(code: currencyCode)))")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func dayStatusTitle(_ status: MonthlyBudgetStatus) -> LocalizedStringKey {
        switch status {
        case .noLimit, .green: "Im Tagesbudget"
        case .orange, .warning: "Tagesbudget fast erreicht"
        case .exhausted: "Tagesbudget ausgeschöpft"
        case .exceeded: "Über dem Tagesbudget"
        }
    }

    private func dayRing(_ day: DayBudget.Day, figures: DayBudget, color: Color) -> some View {
        let ring = DayBudget.Ring(variable: day.variable, allowance: figures.allowance)
        let percent = ring.share.formatted(.percent.precision(.fractionLength(0)))
        let over = ring.amountOver?.formatted(.currency(code: currencyCode))

        return ProgressRing(progress: ring.share, color: color, lineWidth: 12) {
            Group {
                // Far over the daily budget an amount says more than a share.
                if let over {
                    VStack(spacing: 0) {
                        Text(over).font(.subheadline.weight(.bold).monospacedDigit())
                        Text("drüber").font(.caption2).foregroundStyle(.secondary)
                    }
                } else {
                    Text(percent).font(.headline.monospacedDigit())
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
        }
        .frame(width: min(ringSide, 170), height: min(ringSide, 170))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(over == nil
            ? String(localized: "Verwendeter Anteil des Tagesbudgets")
            : String(localized: "Über dem Tagesbudget"))
        .accessibilityValue(over ?? percent)
    }

    private func dayValues(_ day: DayBudget.Day, figures: DayBudget) -> some View {
        let left = figures.allowance - day.variable

        return AdaptiveStack(spacing: 10) {
            StatValue(title: Text("Tagesbudget"), value: money(figures.allowance))
                .frame(maxWidth: .infinity, alignment: .leading)
            StatValue(
                title: left >= 0 ? Text("Noch frei") : Text("Drüber"),
                value: money(abs(left)),
                color: left >= 0 ? .primary : DesignColor.over
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            StatValue(title: Text("Einnahmen"), value: money(day.income), color: DesignColor.income)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Says in everyday words where the daily budget comes from.
    private func dayExplanation(_ figures: DayBudget) -> Text {
        let limit = figures.limit.formatted(.currency(code: currencyCode))
        let fixed = figures.fixed.formatted(.currency(code: currencyCode))
        let savings = figures.savings.formatted(.currency(code: currencyCode))
        let count = figures.dayCount

        if figures.reserved >= figures.limit {
            return Text("Fixkosten und Sparen brauchen das ganze Monatsbudget von \(limit). Für die einzelnen Tage bleibt nichts übrig.")
        }
        if figures.fixed > 0, figures.savings > 0 {
            return Text("Vom Monatsbudget von \(limit) gehen \(fixed) für Fixkosten und \(savings) fürs Sparen ab. Der Rest, geteilt durch \(count) Tage, ist dein Tagesbudget.")
        }
        if figures.fixed > 0 {
            return Text("Vom Monatsbudget von \(limit) gehen \(fixed) für Fixkosten ab. Der Rest, geteilt durch \(count) Tage, ist dein Tagesbudget.")
        }
        if figures.savings > 0 {
            return Text("Vom Monatsbudget von \(limit) gehen \(savings) fürs Sparen ab. Der Rest, geteilt durch \(count) Tage, ist dein Tagesbudget.")
        }
        return Text("Dein Monatsbudget von \(limit), geteilt durch \(count) Tage, ist dein Tagesbudget.")
    }

    // MARK: - Monat in Kurzform

    /// The month in one line; a tap leads back to it.
    private func monthCompactCard(_ summary: AnalyticsSummary) -> some View {
        let limit = monthlyLimit
        let status = monthlyStatus(used: summary.spent)
        let available = limit - summary.spent
        let share = summary.spent.progress(of: limit)
        let text: String = if limit <= 0 {
            String(localized: "\(summary.spent.formatted(.currency(code: currencyCode))) ausgegeben")
        } else if available < 0 {
            String(localized: "\(abs(available).formatted(.currency(code: currencyCode))) über dem Monatsbudget")
        } else {
            String(localized: "\(available.formatted(.currency(code: currencyCode))) von \(limit.formatted(.currency(code: currencyCode))) verfügbar")
        }

        return Button {
            withAnimation(.snappy) { selectedDay = nil }
        } label: {
            DesignCard {
                VStack(alignment: .leading, spacing: 10) {
                    CardHeader(
                        title: Text(selectedDate, format: .dateTime.month(.wide)),
                        symbol: "chart.pie.fill",
                        color: areaColor,
                        detail: limit > 0 ? Text(share, format: .percent.precision(.fractionLength(0))) : nil,
                        showsChevron: true
                    )
                    if limit > 0 {
                        ProgressBar(progress: share, color: status.color)
                    }
                    Text(text)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityHint("Zeigt den ganzen Monat")
        .accessibilityIdentifier("day-month-card")
    }

    // MARK: - Buchungen und Fixkosten des Tages

    private func dayEntriesCard(_ day: Date, bookings: [Transaction]) -> some View {
        DesignCard {
            VStack(alignment: .leading, spacing: 10) {
                CardHeader(
                    title: Text("Buchungen"),
                    symbol: "list.bullet",
                    color: areaColor,
                    detail: bookings.isEmpty ? nil : Text(bookings.count, format: .number)
                )
                if bookings.isEmpty {
                    OverviewEmptyRow(text: "An diesem Tag ist noch nichts gebucht.")
                } else {
                    ForEach(bookings, id: \.persistentModelID) { transaction in
                        Button {
                            editingTransaction = transaction
                        } label: {
                            recentRow(transaction)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Öffnet die Buchung")
                    }
                }
                Button("Buchung hinzufügen", systemImage: "plus") {
                    addingOnDay = DayBudget.bookingDate(on: day)
                }
                .font(.subheadline.weight(.semibold))
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .padding(.top, 4)
                .accessibilityIdentifier("day-add-booking")
            }
        }
    }

    /// Fixed costs of this day that are not booked; booked ones are among the
    /// bookings.
    private func openFixedCosts(on day: Date) -> [FixedCostDueItem] {
        let calendar = Calendar.autoupdatingCurrent
        let start = calendar.startOfDay(for: day)
        let booked = Set(transactions.compactMap { transaction -> String? in
            guard let id = transaction.fixedCostID,
                  let date = transaction.fixedCostOccurrenceDate else { return nil }
            return FixedCostScheduler.marker(for: id, date: date)
        })

        return fixedCosts
            .filter { AreaScope.contains($0.group, selected: selectedGroup, currencyCode: currencyCode) }
            .flatMap { cost in
                cost.plannedPayments(from: start, through: start, transactions: transactions)
                    .filter { !booked.contains(FixedCostScheduler.marker(for: cost.id, date: $0.date)) }
                    .map { FixedCostDueItem(fixedCost: cost, dueDate: $0.date, amount: $0.amount) }
            }
            .sorted { $0.fixedCost.title < $1.fixedCost.title }
    }

    @ViewBuilder
    private func dayFixedCard(_ day: Date) -> some View {
        let items = openFixedCosts(on: day)
        if !items.isEmpty {
            DesignCard {
                VStack(alignment: .leading, spacing: 14) {
                    CardHeader(
                        title: Text("Fixkosten an diesem Tag"),
                        symbol: "calendar.badge.clock",
                        color: DesignColor.fixedCost
                    )
                    ForEach(items) { item in
                        fixedCostRow(
                            item,
                            isDue: !item.fixedCost.automaticBooking
                                && item.dueDate <= Calendar.autoupdatingCurrent.startOfDay(for: .now)
                        )
                    }
                }
            }
        }
    }
}
