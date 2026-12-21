import SwiftData
import SwiftUI

/// The places the card heads of the overview lead to.
enum OverviewTarget {
    case budgets, transactions, savings, fixedCosts
}

struct OverviewView: View {
    @Binding var selectedGroup: BudgetGroup?
    @Binding var selectedDate: Date
    /// Set while the day view is shown.
    @Binding var selectedDay: Date?
    let open: (OverviewTarget) -> Void

    @Environment(\.appCurrencyCode) var currencyCode
    @Environment(\.modelContext) var modelContext
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(ProAccessManager.self) var proAccess
    @Environment(BookingUndo.self) var bookingUndo: BookingUndo?
    /// The ring of the status card grows with the text, up to a point.
    @ScaledMetric(relativeTo: .headline) var ringSide = 112.0
    @State var showingAnalytics = false
    @State var bookingProblem: String?
    @State var showingProUpgrade = false
    @AppStorage("elyraBudget.proReviewDismissedMonth") private var dismissedReviewMonth = ""
    @State var showingMonthlyBudgetEditor = false
    @State var editingTransaction: Transaction?
    /// The date of a booking added from the day view.
    @State var addingOnDay: Date?
    @State var addingBudget = false
    @State private var customizingCards = false
    @AppStorage(OverviewCardLayout.storageKey) private var cardLayoutData = Data()

    @Query(
        filter: #Predicate<Budget> { !$0.isArchived },
        sort: [
            SortDescriptor<Budget>(\.sortOrder),
            SortDescriptor<Budget>(\.createdAt)
        ]
    )
    var budgets: [Budget]

    /// Archived ones included: they can still count towards past months.
    @Query var allBudgets: [Budget]

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    var transactions: [Transaction]

    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.sortOrder)]
    )
    var budgetGroups: [BudgetGroup]

    @Query(sort: [SortDescriptor<FixedCost>(\.createdAt)])
    var fixedCosts: [FixedCost]

    @Query(
        filter: #Predicate<SavingsGoal> { !$0.isArchived },
        sort: [SortDescriptor<SavingsGoal>(\.sortOrder)]
    )
    var savingsGoals: [SavingsGoal]

    init(
        selectedGroup: Binding<BudgetGroup?> = .constant(nil),
        selectedDate: Binding<Date> = .constant(.now),
        selectedDay: Binding<Date?> = .constant(nil),
        open: @escaping (OverviewTarget) -> Void = { _ in }
    ) {
        _selectedGroup = selectedGroup
        _selectedDate = selectedDate
        _selectedDay = selectedDay
        self.open = open
    }

    @Query(
        sort: \UserSettings.updatedAt,
        order: .reverse
    )
    var profiles: [UserSettings]

    /// A quiet offer at the start of a month, dismissible for good.
    @ViewBuilder
    private var monthReviewHint: some View {
        if let key = ProMoments.monthReviewKey(
            on: .now,
            dismissed: dismissedReviewMonth,
            hasPro: proAccess.hasPro
        ) {
            DesignCard(padding: 14) {
                HStack(spacing: 12) {
                    Button {
                        showingAnalytics = true
                    } label: {
                        Label("Dein letzter Monat in Zahlen", systemImage: "sparkles")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button {
                        dismissedReviewMonth = key
                    } label: {
                        Image(systemName: "xmark")
                            .foregroundStyle(.secondary)
                            .frame(minWidth: 32, minHeight: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hinweis ausblenden")
                }
            }
        }
    }

    var accentColor: Color {
        BrandColor.accent(
            rawValue: profiles.first?.accentColorRawValue,
            customHex: profiles.first?.customAccentHex ?? ""
        )
    }

    var body: some View {
        // Filtered and added up once per update, shared by all cards.
        let monthTransactions = transactionsOfMonth
        let summary = AnalyticsSummary(transactions: monthTransactions)
        let usage = budgetUsage(monthTransactions)

        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                RootHeader()
                SharingOverviewHints(areas: budgetGroups)
                if let selectedDay {
                    dayCards(selectedDay, monthTransactions: monthTransactions, summary: summary)
                } else {
                    let start = overviewStart
                    if let start {
                        OverviewStartCard(
                            start: start,
                            addExpense: {
                                addingOnDay = selectedDate.isInSameMonth(as: .now) ? .now : selectedDate
                            },
                            addBudget: { addingBudget = true }
                        )
                    }
                    monthReviewHint
                    monthCards(start: start, summary: summary, usage: usage, monthTransactions: monthTransactions)
                }
            }
            .designContentWidth()
            .padding(16)
            #if os(iOS)
            .simultaneousGesture(
                DragGesture(minimumDistance: 40)
                    .onEnded { value in
                        // The day view swipes its week strip instead.
                        guard selectedDay == nil else { return }
                        handleMonthSwipe(value)
                    }
            )
            #endif
        }
        .navigationDestination(isPresented: $showingAnalytics) {
            AnalyticsPage(
                selectedDate: $selectedDate,
                selectedGroup: selectedGroup,
                selectedDay: selectedDay,
                accent: accentColor
            )
        }
        .sheet(isPresented: $customizingCards) {
            OverviewCardsSheet(accent: accentColor)
        }
        .sheet(isPresented: $showingProUpgrade) {
            ProUpgradeView(feature: String(localized: "Statistiken und Monatsberichte"))
        }
        .sheet(item: $editingTransaction) { transaction in
            TransactionEditorView(transaction: transaction)
        }
        .sheet(isPresented: Binding(
            get: { addingOnDay != nil },
            set: { if !$0 { addingOnDay = nil } }
        )) {
            TransactionEditorView(initialDate: addingOnDay ?? .now, group: selectedGroup)
        }
        .sheet(isPresented: $addingBudget) {
            BudgetEditorView(group: selectedGroup)
        }
        .sheet(isPresented: $showingMonthlyBudgetEditor) {
            if let selectedGroup {
                MonthlyBudgetEditorView(selectedGroup: selectedGroup, selectedDate: selectedDate)
            }
        }
        .saveErrorAlert(message: $bookingProblem)
    }

    // MARK: - Cards

    @ViewBuilder
    private func monthCards(
        start: OverviewStart?,
        summary: AnalyticsSummary,
        usage: [UUID: Decimal],
        monthTransactions: [Transaction]
    ) -> some View {
        let layout = OverviewCardLayout(data: cardLayoutData)
        // In an empty area only the budget status has something to say.
        let onlyStatus = start?.hidesEmptyCards == true
        let cards = layout.visibleCards.filter { !onlyStatus || $0 == .status }

        ForEach(cards) { card in
            switch card {
            case .status: statusCard(summary)
            case .fixedCosts: fixedCostsCard
            case .budgets: budgetsCard(usage: usage)
            case .distribution: distributionCard(usage: usage)
            case .recent: recentCard(monthTransactions)
            case .savings: savingsCard
            case .statistics: statisticsCard
            }
        }

        if layout.visibleCards.isEmpty {
            Text("Alle Karten sind ausgeblendet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.top, 24)
        }
        if !onlyStatus || layout != .standard {
            Button("Karten anpassen", systemImage: "rectangle.3.group") {
                customizingCards = true
            }
            .font(.subheadline.weight(.semibold))
            .frame(maxWidth: .infinity, minHeight: 44)
            .accessibilityIdentifier("overview-customize-cards")
        }
    }

    #if os(iOS)
    func handleMonthSwipe(_ value: DragGesture.Value) {
        guard let periodOffset = MonthSwipe.offset(for: value.translation) else { return }
        guard let newDate = Calendar.current.date(
            byAdding: .month,
            value: periodOffset,
            to: selectedDate
        ) else {
            return
        }

        withAnimation(.snappy) {
            selectedDate = newDate
        }
    }

    #endif
}

/// When a drag over the overview moves to another month: clearly sideways,
/// so scrolling up and down with a slanted finger changes nothing.
enum MonthSwipe {
    static let minimumDistance: CGFloat = 80

    /// -1 for the month before, 1 for the next, nil for no change.
    static func offset(for translation: CGSize) -> Int? {
        guard abs(translation.width) >= minimumDistance,
              abs(translation.width) > 2 * abs(translation.height) else { return nil }
        return translation.width > 0 ? -1 : 1
    }
}

#Preview {
    OverviewView()
}
