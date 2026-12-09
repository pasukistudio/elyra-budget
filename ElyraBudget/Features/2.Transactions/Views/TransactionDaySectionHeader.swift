import SwiftUI

struct TransactionDaySectionHeader: View {
    let date: Date

    var body: some View {
        Text(title)
    }

    private var title: String {
        let calendar = Calendar.current

        if calendar.isDateInToday(date) {
            return String(localized: "Heute")
        }

        if calendar.isDateInYesterday(date) {
            return String(localized: "Gestern")
        }

        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}
