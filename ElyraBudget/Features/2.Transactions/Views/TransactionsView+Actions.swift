import OSLog
import SwiftData
import SwiftUI

// Löschen und Bindings.
extension TransactionsView {
    // MARK: - Löschen

    func deleteTransaction(
        _ transaction: Transaction
    ) {
        do {
            let repository = SwiftDataTransactionRepository(modelContext: modelContext)
            bookingUndo?.offer(try repository.delete(transaction))
        } catch TransactionRepositoryError.linkedContributionsUnavailable(let error) {
            AppLogger.persistence.error(
                "Zugehöriger Sparbeitrag konnte nicht geladen werden: \(error)"
            )
            saveErrorMessage = String(localized: "Der zugehörige Sparbeitrag konnte nicht geladen werden. Die Buchung wurde nicht gelöscht.")
        } catch {
            AppLogger.persistence.error(
                "Buchung konnte nicht gelöscht werden: \(error)"
            )
            saveErrorMessage = String(localized: "Die Buchung konnte nicht gelöscht werden.")
        }
        transactionToDelete = nil
    }

    // MARK: - Bindings

    var editingTransactionIsPresented:
        Binding<Bool> {
        Binding(
            get: {
                editingTransaction != nil
            },
            set: { isPresented in
                if !isPresented {
                    editingTransaction = nil
                }
            }
        )
    }

    var deleteConfirmationIsPresented:
        Binding<Bool> {
        Binding(
            get: {
                transactionToDelete != nil
            },
            set: { isPresented in
                if !isPresented {
                    transactionToDelete = nil
                }
            }
        )
    }
}
