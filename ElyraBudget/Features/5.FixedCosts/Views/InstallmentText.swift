import Foundation

/// How the state of an installment plan is worded.
enum InstallmentText {
    static func status(_ plan: InstallmentSchedule, currencyCode: String) -> String {
        let money = { (value: Decimal) in value.formatted(.currency(code: currencyCode)) }
        if plan.overpaid > 0 { return "\(money(plan.overpaid)) zu viel gezahlt" }
        if plan.isPaidOff { return "Abbezahlt" }
        return "Noch \(money(plan.open)) offen"
    }

    /// "3 von 12", or only the number while no end can be told.
    static func count(_ plan: InstallmentSchedule) -> String {
        plan.totalCount.map { "\(plan.paidCount) von \($0)" } ?? "\(plan.paidCount)"
    }

    static func rates(_ count: Int) -> String {
        count == 1 ? "1 Rate" : "\(count) Raten"
    }

    /// Says what saving books or leaves due right away, or `nil` when nothing
    /// is due yet. Without it the open amount after saving is a surprise.
    static func dueNotice(
        _ plan: InstallmentSchedule,
        automatic: Bool,
        isNew: Bool,
        currencyCode: String,
        today: Date = .now,
        calendar: Calendar = .autoupdatingCurrent
    ) -> String? {
        let day = calendar.startOfDay(for: today)
        let due = plan.upcoming.filter { calendar.startOfDay(for: $0.date) <= day }
        guard !due.isEmpty else { return nil }
        let sum = due.reduce(Decimal(0)) { $0 + $1.amount }
        let money = { (value: Decimal) in value.formatted(.currency(code: currencyCode)) }
        let one = due.count == 1
        guard automatic else {
            return one
                ? "Eine Rate über \(money(sum)) ist sofort fällig."
                : "\(due.count) Raten über zusammen \(money(sum)) sind sofort fällig."
        }
        let booked = one
            ? "Die Rate von heute (\(money(sum))) wird beim Speichern gebucht"
            : "\(due.count) Raten (\(money(sum))) werden beim Speichern gebucht"
        let left = "\(booked), danach sind noch \(money(max(plan.open - sum, 0))) offen."
        guard isNew, plan.paidCount > 0 else { return left }
        return "\(left) Ist sie schon unter „Schon bezahlt“ gezählt, wähle als nächste Rate den Folgemonat."
    }

    static func progress(_ plan: InstallmentSchedule) -> Double {
        guard plan.total > 0 else { return 0 }
        return min(max(NSDecimalNumber(decimal: plan.paid / plan.total).doubleValue, 0), 1)
    }
}
