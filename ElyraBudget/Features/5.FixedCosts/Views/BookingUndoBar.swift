import SwiftData
import SwiftUI
import UIKit
import os

/// What was just booked by hand or deleted, offered for undoing for a moment.
/// Shared by all tabs, so the bar stays when the tab changes.
@MainActor
@Observable
final class BookingUndo {
    struct Offer: Identifiable, Equatable {
        let id = UUID()
        /// Bookings to take back.
        var transactionIDs: [UUID] = []
        /// A deleted booking to bring back.
        var deleted: DeletedTransaction?
        let message: String
    }

    private(set) var offer: Offer?
    private var expiry: Task<Void, Never>?
    private let duration: Duration
    private let staysOpen: @MainActor () -> Bool

    init(
        duration: Duration = BookingUndo.standardDuration,
        staysOpen: @escaping @MainActor () -> Bool = { UIAccessibility.isVoiceOverRunning }
    ) {
        self.duration = duration
        self.staysOpen = staysOpen
    }

    nonisolated static var standardDuration: Duration {
        #if DEBUG
        // UI tests on a busy Mac need longer than a person does.
        let seconds = UserDefaults.standard.integer(forKey: "elyraBudget.debug.undoSeconds")
        if seconds > 0 { return .seconds(seconds) }
        #endif
        return .seconds(8)
    }

    /// Replaces an earlier offer.
    func offer(_ booked: [(id: UUID, item: FixedCostDueItem)]) {
        guard let first = booked.first else { return }
        let message: String
        if booked.count == 1 {
            let date = first.item.dueDate.formatted(.dateTime.day().month(.abbreviated))
            message = String(localized: "\(first.item.fixedCost.title) am \(date) gebucht")
        } else {
            message = String(localized: "\(booked.count) Fixkosten gebucht")
        }
        show(Offer(transactionIDs: booked.map(\.id), message: message))
    }

    func offer(_ deleted: DeletedTransaction) {
        guard deleted.canBeUndone else { return }
        show(Offer(deleted: deleted, message: String(localized: "\(deleted.title) gelöscht")))
    }

    private func show(_ offer: Offer) {
        self.offer = offer
        AccessibilityNotification.Announcement(offer.message).post()

        expiry?.cancel()
        // With VoiceOver there is no knowing how long it takes to get there.
        guard !staysOpen() else { return }
        expiry = Task { [weak self, duration] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled, self?.offer?.id == offer.id else { return }
            self?.offer = nil
        }
    }

    func dismiss() {
        expiry?.cancel()
        offer = nil
    }
}

extension View {
    /// Lays the bar over the lower end of the content. An overlay, because
    /// stacked safe area bars have crashed SwiftUI on iOS 27.
    func bookingUndoBar(_ undo: BookingUndo) -> some View {
        modifier(BookingUndoBarModifier(undo: undo))
    }
}

/// For a page that may be shown without the shared offer, as in a preview.
struct OptionalBookingUndoBar: ViewModifier {
    let undo: BookingUndo?

    func body(content: Content) -> some View {
        if let undo {
            content.bookingUndoBar(undo)
        } else {
            content
        }
    }
}

private struct BookingUndoBarModifier: ViewModifier {
    let undo: BookingUndo

    @Environment(\.modelContext) private var modelContext
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var problem: String?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .bottom) {
                // The animation sits here, not on the content: the rows that
                // come and go with an undo are not to be animated.
                ZStack {
                    if let offer = undo.offer {
                        bar(offer)
                            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy(duration: 0.3), value: undo.offer?.id)
            }
            .saveErrorAlert(message: $problem)
    }

    private func bar(_ offer: BookingUndo.Offer) -> some View {
        AdaptiveStack(spacing: 10) {
            Label(offer.message, systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("booking-undo-message")
            Button("Rückgängig") { undoBooking(offer) }
                .font(.subheadline.weight(.bold))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
                .accessibilityIdentifier("booking-undo")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 6)
        .designGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .designContentWidth()
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { undo.dismiss() }
    }

    private func undoBooking(_ offer: BookingUndo.Offer) {
        undo.dismiss()
        let repository = SwiftDataFixedCostRepository(modelContext: modelContext)
        do {
            if let deleted = offer.deleted {
                try SwiftDataTransactionRepository(modelContext: modelContext).restore(deleted)
            } else {
                try repository.undoBookings(offer.transactionIDs)
            }
        } catch {
            problem = error.localizedDescription
            return
        }
        // The reminders follow what is open again.
        do {
            let fixedCosts = try repository.allFixedCosts()
            let transactions = try repository.allTransactions()
            Task {
                await FixedCostNotificationScheduler.reschedule(
                    fixedCosts: fixedCosts,
                    transactions: transactions
                )
            }
        } catch {
            AppLogger.persistence.error(
                "Daten für Fixkostenbenachrichtigungen konnten nicht geladen werden: \(error)"
            )
        }
    }
}
