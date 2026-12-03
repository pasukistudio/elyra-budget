import OSLog
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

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

// MARK: - Tagesgruppe

struct TransactionDayGroup {
    let date: Date
    let transactions: [Transaction]
}
