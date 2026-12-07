import Foundation
import os

/// Reads what planning the reminders needs. A failed read is tried once more
/// and never passes without a trace.
enum ReminderData {
    static func read<Value>(
        _ load: () throws -> Value,
        report: (Error) -> Void = {
            AppLogger.persistence.error("Erinnerungen nicht neu geplant, Lesen fehlgeschlagen: \($0.localizedDescription)")
        }
    ) -> Value? {
        for _ in 1...2 {
            do {
                return try load()
            } catch {
                report(error)
            }
        }
        return nil
    }
}
