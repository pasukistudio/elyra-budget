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

    static func progress(_ plan: InstallmentSchedule) -> Double {
        guard plan.total > 0 else { return 0 }
        return min(max(NSDecimalNumber(decimal: plan.paid / plan.total).doubleValue, 0), 1)
    }
}
