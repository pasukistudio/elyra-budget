import Foundation

/// The bookings that point to fixed costs, sorted once by fixed cost, with the
/// marker of every booked occurrence. Built once per evaluation and handed to
/// everything that needs to know what is booked, so no caller filters the
/// whole list of bookings again for each fixed cost.
struct FixedCostBookings {
    /// The calendar the markers were built with. Dates asked about must be
    /// read in the same one.
    let calendar: Calendar
    private let byCost: [UUID: [Transaction]]
    private let markers: [UUID: Set<String>]

    /// `transactions` may hold other bookings too; only those that point to a
    /// fixed cost count.
    init(_ transactions: [Transaction], calendar: Calendar = .autoupdatingCurrent) {
        var byCost: [UUID: [Transaction]] = [:]
        var markers: [UUID: Set<String>] = [:]
        for transaction in transactions {
            guard let id = transaction.fixedCostID else { continue }
            byCost[id, default: []].append(transaction)
            if let date = transaction.fixedCostOccurrenceDate {
                markers[id, default: []].insert(OccurrenceDay.marker(id: id, date: date, calendar: calendar))
            }
        }
        self.calendar = calendar
        self.byCost = byCost
        self.markers = markers
    }

    /// Every booking of the fixed cost, special payments included.
    func transactions(of id: UUID) -> [Transaction] {
        byCost[id] ?? []
    }

    /// The markers of the occurrences that are booked.
    func bookedMarkers(of id: UUID) -> Set<String> {
        markers[id] ?? []
    }

    func isBooked(_ id: UUID, on date: Date) -> Bool {
        markers[id]?.contains(OccurrenceDay.marker(id: id, date: date, calendar: calendar)) ?? false
    }
}
