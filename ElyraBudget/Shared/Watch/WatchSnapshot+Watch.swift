import Foundation

// Was die Uhr aus dem Stand des Telefons ableitet: Monatswechsel, wartende
// Ausgaben, Rest je Tag und Reihenfolge der Budgets.
nonisolated extension WatchSnapshot {
    /// Ein Tag in der Monatsmitte, damit eine andere Zeitzone der Uhr den
    /// Monat nicht verschiebt.
    var monthReference: Date {
        monthStart.map { $0.addingTimeInterval(14 * 86_400) } ?? generatedAt
    }

    /// Die Zahlen gehören zu einem früheren Monat.
    func isOutdated(now: Date, calendar: Calendar = .autoupdatingCurrent) -> Bool {
        calendar.compare(monthReference, to: now, toGranularity: .month) == .orderedAscending
    }

    /// Verbrauchter Anteil des Limits; 1 ist das ganze Limit.
    var usedShare: Double {
        guard limit > 0 else { return 0 }
        return NSDecimalNumber(decimal: spent).doubleValue / NSDecimalNumber(decimal: limit).doubleValue
    }

    /// Die wartenden Ausgaben, die noch nicht in den Zahlen stecken.
    func waiting(
        _ pending: [WatchExpenseRequest], calendar: Calendar = .autoupdatingCurrent
    ) -> [WatchExpenseRequest] {
        let booked = Set(bookedExpenseIDs ?? [])
        return pending.filter {
            !booked.contains($0.id)
                && calendar.isDate($0.createdAt, equalTo: monthReference, toGranularity: .month)
        }
    }

    /// Der Stand, als wären die wartenden Ausgaben schon gebucht.
    func applying(
        _ pending: [WatchExpenseRequest], calendar: Calendar = .autoupdatingCurrent
    ) -> WatchSnapshot {
        let open = waiting(pending, calendar: calendar)
        guard hasPro, !open.isEmpty else { return self }
        var copy = self
        for request in open {
            // Ein älteres Telefon schickt keine Bereiche.
            if request.areaID == copy.areaID {
                copy.spent += request.amount
                copy.remaining -= request.amount
                copy.freeForDays = copy.freeForDays.map { $0 - request.amount }
                Self.take(request, from: &copy.budgets, green: copy.greenPercent, orange: copy.orangePercent)
                copy.status = Self.status(
                    copy.status, used: copy.spent, limit: copy.limit,
                    green: copy.greenPercent, orange: copy.orangePercent
                )
            }
            for index in copy.areas.indices where copy.areas[index].id == request.areaID {
                var area = copy.areas[index]
                area.spent += request.amount
                area.remaining -= request.amount
                area.freeForDays = area.freeForDays.map { $0 - request.amount }
                Self.take(request, from: &area.budgets, green: area.greenPercent, orange: area.orangePercent)
                area.status = Self.status(
                    area.status, used: area.spent, limit: area.limit,
                    green: area.greenPercent, orange: area.orangePercent
                )
                copy.areas[index] = area
            }
        }
        return copy
    }

    private static func take(
        _ request: WatchExpenseRequest, from lines: inout [BudgetLine], green: Int?, orange: Int?
    ) {
        guard let index = lines.firstIndex(where: { $0.id == request.budgetID }) else { return }
        lines[index].spent += request.amount
        guard lines[index].limit > 0 else { return }
        lines[index].remaining -= request.amount
        lines[index].status = status(
            lines[index].status ?? .green, used: lines[index].spent, limit: lines[index].limit,
            green: green, orange: orange
        )
    }

    /// Ohne Schwellen (älteres Telefon) wird nur „ausgeschöpft“ und
    /// „überschritten“ nachgezogen.
    private static func status(
        _ current: Status, used: Decimal, limit: Decimal, green: Int?, orange: Int?
    ) -> Status {
        guard limit > 0 else { return .noLimit }
        guard let green, let orange else {
            if used > limit { return .exceeded }
            return used == limit ? .exhausted : current
        }
        return Status(MonthlyBudgetStatus.resolve(
            used: used, limit: limit,
            greenThreshold: Double(green) / 100, orangeThreshold: Double(orange) / 100
        ))
    }

    /// Wie in der Statuskarte am iPhone: nur im laufenden Monat, mit Limit
    /// und solange noch etwas verfügbar ist.
    func perRemainingDay(today: Date, calendar: Calendar = .autoupdatingCurrent) -> Decimal? {
        guard let freeForDays, limit > 0, remaining > 0,
              calendar.isDate(today, equalTo: monthReference, toGranularity: .month),
              let count = calendar.range(of: .day, in: .month, for: today)?.count
        else { return nil }
        let days = count - calendar.component(.day, from: today) + 1
        return BudgetShare.perDay(of: freeForDays, over: days, limit: limit)
    }

    /// Die Budgets, auf die eine neue Ausgabe gebucht werden kann.
    var bookableBudgets: [BudgetLine] {
        tightestBudgets.filter { $0.isEnded != true }
    }

    /// Knappste zuerst, wie „Knappste drei“ in der Übersicht am iPhone.
    var tightestBudgets: [BudgetLine] {
        func share(_ line: BudgetLine) -> Decimal {
            line.limit > 0 ? line.spent / line.limit : 0
        }
        return budgets.enumerated().sorted { lhs, rhs in
            let (a, b) = (lhs.element, rhs.element)
            let aOver = a.limit > 0 && a.spent >= a.limit
            let bOver = b.limit > 0 && b.spent >= b.limit
            if aOver != bOver { return aOver }
            if share(a) != share(b) { return share(a) > share(b) }
            if a.spent != b.spent { return a.spent > b.spent }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

nonisolated extension WatchSnapshot.Status {
    init(_ status: MonthlyBudgetStatus) {
        switch status {
        case .noLimit: self = .noLimit
        case .green: self = .green
        case .orange: self = .orange
        case .warning: self = .warning
        case .exhausted: self = .exhausted
        case .exceeded: self = .exceeded
        }
    }
}
