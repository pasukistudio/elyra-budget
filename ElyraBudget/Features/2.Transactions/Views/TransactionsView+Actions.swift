import OSLog
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// Löschen und Bindings.
extension TransactionsView {
    // MARK: - Löschen

    func deleteTransaction(
        _ transaction: Transaction
    ) {
        let groupID = transaction.effectiveGroup?.id
        var deletedContributionIDs = Set<UUID>()
        let linkedContributionIDs = [
            transaction.savingsContributionID,
            transaction.roundUpSavingsContributionID
        ].compactMap { $0 }
        if !linkedContributionIDs.isEmpty {
            do {
                let contributions = try modelContext.fetch(
                    FetchDescriptor<SavingsContribution>(
                        predicate: #Predicate { linkedContributionIDs.contains($0.id) }
                    )
                )
                for contribution in contributions {
                    deletedContributionIDs.insert(contribution.id)
                    modelContext.delete(contribution)
                }
            } catch {
                AppLogger.persistence.error(
                    "Zugehöriger Sparbeitrag konnte nicht geladen werden: \(error)"
                )
                modelContext.rollback()
                saveErrorMessage = "Der zugehörige Sparbeitrag konnte nicht geladen werden. Die Buchung wurde nicht gelöscht."
                transactionToDelete = nil
                return
            }
        }
        modelContext.delete(transaction)

        if let groupID {
            for deletedContributionID in deletedContributionIDs {
                CloudKitSharedAreaService.prepareDeletion(
                    key: deletedContributionID.uuidString,
                    kind: .contribution,
                    groupID: groupID,
                    modelContext: modelContext
                )
            }
            CloudKitSharedAreaService.prepareDeletion(
                key: transaction.id.uuidString,
                kind: .transaction,
                groupID: groupID,
                modelContext: modelContext
            )
        }

        do {
            try modelContext.save()
            if let groupID {
                for deletedContributionID in deletedContributionIDs {
                    CloudKitSharedAreaService.finalizeDeletion(
                        key: deletedContributionID.uuidString,
                        kind: .contribution,
                        groupID: groupID
                    )
                }
                CloudKitSharedAreaService.finalizeDeletion(
                    key: transaction.id.uuidString,
                    kind: .transaction,
                    groupID: groupID
                )
            }
            transactionToDelete = nil
        } catch {
            AppLogger.persistence.error(
                "Buchung konnte nicht gelöscht werden: \(error)"
            )
            modelContext.rollback()
            saveErrorMessage = "Die Buchung konnte nicht gelöscht werden."
            transactionToDelete = nil
        }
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
