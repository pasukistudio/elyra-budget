import Foundation
import SwiftUI

// iOS-Layouts, Toolbars, Menüs und Navigation.
extension ContentView {
    // MARK: - iOS Layout

    #if os(iOS)
    var iOSLayout: some View {
        TabView(selection: tabSelection) {
            Tab(value: AppSection.overview) { overviewTab } label: { tabLabel(.overview) }
            Tab(value: AppSection.transactions) { transactionsTab } label: { tabLabel(.transactions) }
            Tab(value: AppSection.budgets) { budgetsTab } label: { tabLabel(.budgets) }
            Tab(value: AppSection.plan) { planTab } label: { tabLabel(.plan) }
            Tab(value: AppSection.capture, role: .designPlus) { Color.clear } label: { tabLabel(.capture) }
        }
        .sheet(isPresented: $showingCapture) {
            CaptureSheet(
                group: selectedBudgetGroup,
                currencyCode: appCurrencyCode,
                accent: effectiveAccentColor,
                // Only where the chosen day is visible.
                day: selectedSection == .overview || selectedSection == .transactions ? selectedDay : nil
            )
        }
        .sheet(isPresented: $showingCalendar) {
            CalendarSheet(
                selectedDay: daySelection,
                selectedDate: $selectedDate,
                selectedGroup: selectedBudgetGroup,
                accent: effectiveAccentColor
            )
        }
        // Choosing another month leaves the day view.
        .onChange(of: selectedDate) { _, date in
            if let day = selectedDay, !day.isInSameMonth(as: date) {
                selectedDay = nil
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                SettingsView(selectedGroup: $selectedBudgetGroup)
                    .sheetToolbar(confirmTitle: "Fertig", showsCancel: false, onConfirm: { showingSettings = false })
            }
            // An open sheet keeps the last fixed appearance when the choice
            // goes back to "System", so it always gets a concrete one.
            .preferredColorScheme(preferredColorScheme ?? systemColorScheme)
        }
        .sheet(isPresented: $showingOnboarding) {
            OnboardingView(group: selectedBudgetGroup)
        }
        .alert(
            "Willkommen zurück",
            isPresented: $showingReturningUserOnboardingPrompt
        ) {
            Button("Einführung ansehen") {
                showingOnboarding = true
            }
            Button("Später", role: .cancel) {}
        } message: {
            Text("Möchtest du die Einführung von Elyra Budget noch einmal ansehen?")
        }
        .sheet(isPresented: $showingMonthPicker) {
            MonthPickerSheet(selectedDate: $selectedDate)
        }
        .sheet(isPresented: $showingBudgetEditor) {
            BudgetEditorView(group: selectedBudgetGroup)
        }
        .sheet(isPresented: $showingBudgetManagement) {
            BudgetManagementView(group: selectedBudgetGroup)
        }
        .sheet(isPresented: $showingArchivedBudgets) {
            ArchivedBudgetsView(group: selectedBudgetGroup)
        }
        .sheet(isPresented: $showingTransactionEditor) {
            TransactionEditorView(
                initialDate: selectedDay.map { DayBudget.bookingDate(on: $0) } ?? .now,
                group: selectedBudgetGroup
            )
        }
        .tint(effectiveAccentColor)
        .preferredColorScheme(preferredColorScheme)
    }

    // MARK: - Tabs

    /// The plus is a tab in the bar, but choosing it only opens its sheet.
    private var tabSelection: Binding<AppSection> {
        Binding(
            get: { selectedSection },
            set: { section in
                if section == .capture {
                    showingCapture = true
                } else {
                    selectedSection = section
                }
            }
        )
    }

    private func tabLabel(_ section: AppSection) -> some View {
        Label {
            Text(section.title)
        } icon: {
            Image(systemName: section.icon)
        }
    }

    private var areaMenu: BudgetGroupMenu {
        BudgetGroupMenu(
            selection: $selectedBudgetGroup,
            groups: budgetGroups,
            currencyCode: appCurrencyCode,
            add: { showingNewBudgetGroupEditor = true },
            manage: { showingBudgetGroupManagement = true },
            edit: { editingBudgetGroup = $0 }
        )
    }

    /// The chosen day; its month follows along.
    private var daySelection: Binding<Date?> {
        Binding(
            get: { selectedDay },
            set: { day in
                selectedDay = day
                if let day, !day.isInSameMonth(as: selectedDate) {
                    selectedDate = day
                }
            }
        )
    }

    /// The month strip, or the week of the chosen day.
    @ViewBuilder
    private var periodStrip: some View {
        if let selectedDay {
            DayStrip(
                selectedDay: daySelection,
                day: selectedDay,
                markedDays: markedDays,
                accent: effectiveAccentColor,
                openCalendar: { showingCalendar = true }
            )
        } else {
            monthStrip
        }
    }

    /// Days of the shown area with a booking.
    private var markedDays: Set<Date> {
        let calendar = Calendar.autoupdatingCurrent
        return Set(
            transactions
                .filter {
                    AreaScope.contains($0.effectiveGroup, selected: selectedBudgetGroup, currencyCode: appCurrencyCode)
                }
                .map { calendar.startOfDay(for: $0.date) }
        )
    }

    private func rootScreen<Content: View, Actions: ToolbarContent>(
        _ section: AppSection,
        @ToolbarContentBuilder actions: () -> Actions,
        @ViewBuilder content: () -> Content
    ) -> some View {
        RootScreen(
            title: section.title,
            areaMenu: areaMenu,
            openSettings: { showingSettings = true },
            openCalendar: section == .overview || section == .transactions
                ? { showingCalendar = true }
                : nil,
            // Calendar, export menu and profile.
            crowded: section == .transactions,
            actions: actions,
            content: { content().bookingUndoBar(bookingUndo) }
        )
    }

    private var monthStrip: some View {
        MonthStrip(
            selectedDate: $selectedDate,
            accent: effectiveAccentColor,
            pickMonth: { showingMonthPicker = true }
        )
    }

    private var overviewTab: some View {
        // The statistics have their card; no button in the head.
        rootScreen(.overview) {
            ToolbarItemGroup(placement: .topBarTrailing) {}
        } content: {
            OverviewView(
                selectedGroup: $selectedBudgetGroup,
                selectedDate: $selectedDate,
                selectedDay: daySelection,
                open: show
            )
            .rootHeader { periodStrip }
        }
    }

    /// Where a card head of the overview leads.
    private func show(_ target: OverviewTarget) {
        switch target {
        case .budgets: selectedSection = .budgets
        case .transactions: selectedSection = .transactions
        case .savings:
            planSection = .savings
            selectedSection = .plan
        case .fixedCosts:
            planSection = .fixedCosts
            selectedSection = .plan
        }
    }

    private var transactionsTab: some View {
        rootScreen(.transactions) {
            ToolbarItem(placement: .topBarTrailing) { transactionActionsMenu }
        } content: {
            TransactionsView(
                selectedDate: $selectedDate,
                selectedGroup: $selectedBudgetGroup,
                requestedToolbarAction: $requestedTransactionToolbarAction,
                showingSearch: $showingTransactionSearch,
                selectedDay: daySelection,
                openCalendar: { showingCalendar = true },
                onNewTransaction: { showingTransactionEditor = true }
            )
            .rootHeader { periodStrip }
        }
    }

    private var budgetsTab: some View {
        rootScreen(.budgets) {
            ToolbarItem(placement: .topBarTrailing) { budgetActionsMenu }
        } content: {
            BudgetsView(
                showingBudgetEditor: $showingBudgetEditor,
                selectedDate: $selectedDate,
                selectedGroup: $selectedBudgetGroup,
                selectedDay: selectedDay
            )
            .rootHeader { monthStrip }
        }
    }

    private var planTab: some View {
        rootScreen(.plan) {
            if planSection == .savings {
                ToolbarItem(placement: .topBarTrailing) { savingsActionsMenu }
            }
        } content: {
            PlanView(
                section: $planSection,
                selectedGroup: $selectedBudgetGroup,
                savingsManagementRequested: $showingSavingsManagement,
                savingsArchiveRequested: $showingArchivedSavings
            )
        }
    }
    #endif

    // MARK: - Menüs

    private var transactionActionsMenu: some View {
        Menu {
            Button {
                requestedTransactionToolbarAction = .importCSV
            } label: {
                Label("CSV importieren", systemImage: "square.and.arrow.down")
            }
            Button {
                requestedTransactionToolbarAction = .exportCSV
            } label: {
                Label("CSV exportieren", systemImage: "tablecells")
            }
            Button {
                requestedTransactionToolbarAction = .exportPDF
            } label: {
                Label("PDF exportieren", systemImage: "doc.richtext")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Buchungsaktionen")
    }

    private var budgetActionsMenu: some View {
        Menu {
            Button {
                showingBudgetManagement = true
            } label: {
                Label("Budgets verwalten", systemImage: "arrow.up.arrow.down")
            }
            Button {
                showingArchivedBudgets = true
            } label: {
                Label("Archivierte Budgets", systemImage: "archivebox")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Budgetaktionen")
    }

    private var savingsActionsMenu: some View {
        Menu {
            Button {
                showingSavingsManagement = true
            } label: {
                Label("Verwalten", systemImage: "arrow.up.arrow.down")
            }
            Button {
                showingArchivedSavings = true
            } label: {
                Label("Archiv", systemImage: "archivebox")
            }
        } label: {
            Image(systemName: "ellipsis")
        }
        .accessibilityLabel("Sparaktionen")
    }
}
