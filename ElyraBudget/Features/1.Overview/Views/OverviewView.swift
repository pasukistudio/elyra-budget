import SwiftData
import SwiftUI
import Charts

struct OverviewView: View {
    @Binding var selectedGroup: BudgetGroup?
    @Binding var selectedDate: Date

    @Environment(\.appCurrencyCode) var currencyCode
    @Environment(ProAccessManager.self) var proAccess
    @State var dashboardPage = 0
    @State var showingAnalytics = false
    @State var showingProUpgrade = false
    @AppStorage("elyraBudget.proReviewDismissedMonth") private var dismissedReviewMonth = ""
    @State var showingSelectedGroupEditor = false
    @State var editingTransaction: Transaction?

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
        selectedDate: Binding<Date> = .constant(.now)
    ) {
        _selectedGroup = selectedGroup
        _selectedDate = selectedDate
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
            HStack(spacing: 12) {
                Button {
                    showingAnalytics = true
                } label: {
                    Label("Dein letzter Monat in Zahlen", systemImage: "sparkles")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.plain)

                Button {
                    dismissedReviewMonth = key
                } label: {
                    Image(systemName: "xmark")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Hinweis ausblenden")
            }
            .padding(14)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                greetingSection
                #if ACCOUNT
                AccountSwitchCard()
                #endif
                monthReviewHint
                #if os(macOS)
                macDesktopDashboard
                #else
                dashboardCard
                periodOverviewCards
                #endif
            }
            .frame(maxWidth: overviewContentMaxWidth, alignment: .leading)
            .padding(.horizontal, overviewHorizontalPadding)
            .padding(.vertical, overviewVerticalPadding)
        }
        #if os(macOS)
        .toolbar {
            ToolbarItem {
                Button {
                    if proAccess.hasPro {
                        showingAnalytics = true
                    } else {
                        showingProUpgrade = true
                    }
                } label: {
                    Label("Statistiken", systemImage: "chart.xyaxis.line")
                }
            }
        }
        #endif
        .sheet(isPresented: $showingAnalytics) {
            ProAnalyticsView(selectedDate: selectedDate, selectedGroup: selectedGroup)
        }
        .sheet(isPresented: $showingProUpgrade) {
            ProUpgradeView(feature: "Statistiken und Monatsberichte")
        }
        .sheet(item: $editingTransaction) { transaction in
            TransactionEditorView(transaction: transaction)
        }
        .sheet(isPresented: $showingSelectedGroupEditor) {
            if let selectedGroup {
                BudgetGroupEditorView(group: selectedGroup, selectedDate: selectedDate)
            }
        }
    }

    var periodOverviewCards: some View {
        VStack(alignment: .leading, spacing: 24) {
            todayTransactionsCard
            budgetSnapshot
            fixedCostsSnapshot
            savingsSnapshot
        }
        #if os(iOS)
        .simultaneousGesture(
            DragGesture(minimumDistance: 40)
                .onEnded { value in
                    handleMonthSwipe(value)
                }
        )
        #endif
    }

    #if os(iOS)
    func handleMonthSwipe(_ value: DragGesture.Value) {
        let horizontalDistance = value.translation.width
        let verticalDistance = value.translation.height
        let minimumSwipeDistance: CGFloat = 60

        guard abs(horizontalDistance) >= minimumSwipeDistance,
              abs(horizontalDistance) > abs(verticalDistance) else {
            return
        }

        let periodOffset = horizontalDistance > 0 ? -1 : 1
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

#Preview {
    OverviewView()
}
