import SwiftData

extension ModelContext {
    /// Saves, and drops every pending change if saving fails, so half-applied
    /// edits cannot be committed by a later autosave. Rethrows the error.
    func saveOrRollback() throws {
        do {
            try save()
        } catch {
            rollback()
            throw error
        }
    }
}
