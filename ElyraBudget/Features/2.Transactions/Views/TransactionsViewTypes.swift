import SwiftUI

enum TransactionToolbarAction: Equatable {
    case exportCSV
    case exportPDF
    case importCSV
    case recurringTransactions
}

enum TransactionBudgetFilter: Hashable {
    case all
    case withoutBudget
    case budget(UUID)
}

struct ExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}

// MARK: - Filter und Suche

/// Which bookings of an area the list shows. A search covers all months; the
/// month and the day only count without a search.
struct TransactionListFilter {
    var month: Date
    var day: Date?
    var budget: TransactionBudgetFilter = .all
    var type: TransactionType?
    var searchText = ""

    var isSearching: Bool { !Self.normalized(searchText).isEmpty }

    /// `transactions` are those of the chosen area.
    func apply(to transactions: [Transaction], calendar: Calendar = .autoupdatingCurrent) -> [Transaction] {
        let query = Self.normalized(searchText)
        return transactions.filter { transaction in
            if query.isEmpty {
                guard transaction.date.isInSameMonth(as: month, calendar: calendar) else { return false }
                if let day, !calendar.isDate(transaction.date, inSameDayAs: day) { return false }
            } else if !Self.normalized(Self.searchableText(of: transaction)).contains(query) {
                return false
            }
            let matchesBudget: Bool = switch budget {
            case .all:
                true
            case .withoutBudget:
                transaction.budget == nil
            case .budget(let budgetID):
                transaction.budget?.id == budgetID
            }
            return matchesBudget && (type == nil || transaction.type == type)
        }
    }

    /// Ignores case, accents and blanks.
    static func normalized(_ text: String) -> String {
        text
            .folding(
                options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
                locale: .current
            )
            .filter { !$0.isWhitespace }
    }

    private static func searchableText(of transaction: Transaction) -> String {
        [
            transaction.title,
            transaction.note,
            transaction.budget?.name ?? "",
            transaction.type.title
        ]
        .joined(separator: " ")
    }
}

// MARK: - Tagesgruppe

struct TransactionDayGroup {
    let date: Date
    let transactions: [Transaction]

    /// What came in and went out on this day.
    var total: Decimal {
        transactions.reduce(0) { $0 + $1.signedAmount }
    }

    /// Newest day first, within a day the newest booking first.
    static func groups(
        of transactions: [Transaction],
        calendar: Calendar = .current
    ) -> [TransactionDayGroup] {
        Dictionary(grouping: transactions) { calendar.startOfDay(for: $0.date) }
            .map { date, transactions in
                TransactionDayGroup(
                    date: date,
                    transactions: transactions.sorted {
                        if $0.date != $1.date { return $0.date > $1.date }
                        if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                        return $0.id.uuidString > $1.id.uuidString
                    }
                )
            }
            .sorted { $0.date > $1.date }
    }
}
