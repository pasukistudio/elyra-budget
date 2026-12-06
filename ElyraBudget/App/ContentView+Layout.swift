import Foundation
import SwiftUI

// iOS-Layouts, Toolbars, Menüs und Navigation.
extension ContentView {
    // MARK: - iOS Layout

    #if os(iOS)
    var iOSLayout: some View {
        NavigationStack {
            TabView(selection: $selectedSection) {
                overviewTab
                transactionsTab
                budgetsTab
                savingsTab
                fixedCostsTab
            }
            .id(tabViewAppearanceID)
            .tint(effectiveAccentColor)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                sharedToolbar
            }
            .toolbarBackground(
                .visible,
                for: .navigationBar
            )
            .toolbarColorScheme(
                effectiveToolbarColorScheme,
                for: .navigationBar
            )
            .navigationDestination(isPresented: $showingSettings) {
                SettingsView()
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
            .sheet(
                isPresented: $showingMonthPicker
            ) {
                MonthPickerSheet(
                    selectedDate: $selectedDate
                )
            }
            .sheet(
                isPresented: $showingBudgetEditor
            ) {
                BudgetEditorView(group: selectedBudgetGroup)
            }
            .sheet(
                isPresented: $showingBudgetManagement
            ) {
                BudgetManagementView()
            }
            .sheet(
                isPresented: $showingArchivedBudgets
            ) {
                ArchivedBudgetsView()
            }
            .sheet(
                isPresented: $showingTransactionEditor
            ) {
                TransactionEditorView(
                    initialDate: .now,
                    group: selectedBudgetGroup
                )
            }
            .sheet(isPresented: $showingOverviewAnalytics) {
                ProAnalyticsView(
                    selectedDate: selectedDate,
                    selectedGroup: selectedBudgetGroup
                )
            }
            .sheet(isPresented: $showingOverviewProUpgrade) {
                ProUpgradeView(feature: "Statistiken und Monatsberichte")
            }
        }
        .tint(effectiveAccentColor)
        .preferredColorScheme(
            preferredColorScheme
        )
    }
    #endif

    // MARK: - iOS Tabs

    #if os(iOS)
    var overviewTab: some View {
        appBackground {
            OverviewView(
                selectedGroup: $selectedBudgetGroup,
                selectedDate: $selectedDate
            )
        }
        .tabItem {
            Label(
                AppSection.overview.title,
                systemImage:
                    AppSection.overview.icon
            )
        }
        .tag(AppSection.overview)
    }

    var transactionsTab: some View {
        appBackground {
            TransactionsView(
                selectedDate: $selectedDate,
                selectedGroup: $selectedBudgetGroup,
                requestedToolbarAction: $requestedTransactionToolbarAction,
                showingSearch: $showingTransactionSearch,
                onNewTransaction: { showingTransactionEditor = true }
            )
        }
        .tabItem {
            Label(
                AppSection.transactions.title,
                systemImage:
                    AppSection.transactions.icon
            )
        }
        .tag(AppSection.transactions)
    }

    var budgetsTab: some View {
        appBackground {
            BudgetsView(
                showingBudgetEditor:
                    $showingBudgetEditor,
                selectedDate: $selectedDate,
                selectedGroup: $selectedBudgetGroup
            )
        }
        .tabItem {
            Label(
                AppSection.budgets.title,
                systemImage:
                    AppSection.budgets.icon
            )
        }
        .tag(AppSection.budgets)
    }

    var savingsTab: some View {
        appBackground {
            SavingsView(
                addRequested: $requestingSavingsGoalEditor,
                reserveRequested: $requestingSavingsReserveEditor,
                managementRequested: $showingSavingsManagement,
                archiveRequested: $showingArchivedSavings,
                selectedDate: $selectedDate,
                selectedGroup: $selectedBudgetGroup
            )
        }
        .tabItem {
            Label(
                AppSection.savings.title,
                systemImage:
                    AppSection.savings.icon
            )
        }
        .tag(AppSection.savings)
    }

    var fixedCostsTab: some View {
        appBackground {
            FixedCostsView(
                addRequested: $requestingFixedCostEditor,
                selectedGroup: $selectedBudgetGroup
            )
        }
        .tabItem {
            Label(
                AppSection.fixcosts.title,
                systemImage:
                    AppSection.fixcosts.icon
            )
        }
        .tag(AppSection.fixcosts)
    }
    #endif

    // MARK: - Gemeinsame Toolbar
    
    @ToolbarContentBuilder
    var sharedToolbar: some ToolbarContent {
        ToolbarItem(placement: budgetGroupToolbarPlacement) {
            BudgetGroupMenu(
                selection: $selectedBudgetGroup,
                groups: budgetGroups,
                add: { showingNewBudgetGroupEditor = true },
                manage: { showingBudgetGroupManagement = true },
                settings: { showingSettings = true },
                edit: { editingBudgetGroup = $0 }
            )
        }

        ToolbarItem(
            placement: .principal
        ) {
            MonthNavigationControl(
                title: monthTitle,
                onPrevious: {
                    moveSelectedPeriod(by: -1)
                },
                onSelectDate: {
                    showingMonthPicker = true
                },
                onNext: {
                    moveSelectedPeriod(by: 1)
                }
            )
            .tint(effectiveAccentColor)
        }

        if selectedSection == .overview {
            ToolbarItem(placement: .primaryAction) {
                overviewActionsMenu
            }
        } else {
            ToolbarItem(placement: .primaryAction) {
                if selectedSection == .transactions {
                    transactionActionsMenu
                } else if selectedSection == .budgets {
                    budgetActionsMenu
                } else if selectedSection == .savings {
                    savingsActionsMenu
                } else {
                    standardAddButton
                }
            }
        }
    }

    var budgetGroupToolbarPlacement: ToolbarItemPlacement {
        .topBarLeading
    }

    // MARK: - Budget-Menü

    var overviewActionsMenu: some View {
        Menu {
            Button {
                if proAccess.hasPro {
                    showingOverviewAnalytics = true
                } else {
                    showingOverviewProUpgrade = true
                }
            } label: {
                Label("Statistiken", systemImage: "chart.xyaxis.line")
            }

            Divider()

            Button { showingTransactionEditor = true } label: {
                Label("Neue Buchung", systemImage: "arrow.up.right")
            }
            Button { showingBudgetEditor = true } label: {
                Label("Neues Budget", systemImage: "chart.bar.fill")
            }
            // The page that opens the editor may not exist yet, so go there.
            Button {
                selectedSection = .fixcosts
                requestingFixedCostEditor = true
            } label: {
                Label("Neue Fixkosten", systemImage: "calendar.badge.clock")
            }
            Button {
                selectedSection = .savings
                requestingSavingsGoalEditor = true
            } label: {
                Label("Neues Sparziel", systemImage: "target")
            }
            Button {
                selectedSection = .savings
                requestingSavingsReserveEditor = true
            } label: {
                Label("Neue freie Rücklage", systemImage: "banknote")
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(effectiveAccentColor)
        }
        .help("Schnellaktionen")
        .accessibilityLabel("Schnellaktionen")
    }

    var transactionActionsMenu: some View {
        Menu {
            Button {
                showingTransactionEditor = true
            } label: {
                Label("Neue Buchung", systemImage: "plus.circle.fill")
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

            Button {
                requestedTransactionToolbarAction = .importCSV
            } label: {
                Label("CSV importieren", systemImage: "square.and.arrow.down")
            }

            Button {
                requestedTransactionToolbarAction = .recurringTransactions
            } label: {
                Label("Wiederkehrende Buchungen", systemImage: "arrow.triangle.2.circlepath")
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(effectiveAccentColor)
        }
        .help("Buchungsaktionen")
        .accessibilityLabel("Buchungsaktionen")
    }

    var budgetActionsMenu: some View {
        Menu {
            Button {
                showingBudgetEditor = true
            } label: {
                Label(
                    "Neues Budget",
                    systemImage: "plus"
                )
            }

            Button {
                showingBudgetManagement = true
            } label: {
                Label(
                    "Budgets verwalten",
                    systemImage: "arrow.up.arrow.down"
                )
            }

            Divider()

            Button {
                showingArchivedBudgets = true
            } label: {
                Label(
                    "Archivierte Budgets",
                    systemImage: "archivebox"
                )
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(
                    effectiveAccentColor
                )
        }
        .help("Budgetaktionen")
        .accessibilityLabel(
            "Budgetaktionen"
        )
    }

    // MARK: - Sparen-Menü

    var savingsActionsMenu: some View {
        Menu {
            Button {
                requestingSavingsGoalEditor = true
            } label: {
                Label("Neues Sparziel", systemImage: "target")
            }

            Button {
                requestingSavingsReserveEditor = true
            } label: {
                Label("Neue freie Rücklage", systemImage: "banknote")
            }

            Button {
                showingSavingsManagement = true
            } label: {
                Label("Verwalten", systemImage: "arrow.up.arrow.down")
            }

            Divider()

            Button {
                showingArchivedSavings = true
            } label: {
                Label("Archiv", systemImage: "archivebox")
            }
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(effectiveAccentColor)
        }
        .help("Sparaktionen")
        .accessibilityLabel("Sparaktionen")
    }

    // MARK: - Standardmäßiger Plus-Button

    var standardAddButton: some View {
        Button {
            handleAddButton()
        } label: {
            Image(systemName: "plus")
                .foregroundStyle(
                    effectiveAccentColor
                )
        }
        .help(addButtonHelpText)
        .accessibilityLabel(
            addButtonAccessibilityLabel
        )
    }

    // MARK: - Hinzufügen

    func handleAddButton() {
        switch selectedSection {
        case .budgets:
            showingBudgetEditor = true

        case .transactions:
            showingTransactionEditor = true

        case .fixcosts:
            requestingFixedCostEditor = true

        case .savings:
            requestingSavingsGoalEditor = true

        case .overview:
            break
        }
    }

    var addButtonHelpText:
        LocalizedStringResource {
        switch selectedSection {
        case .transactions:
            return "Neue Buchung"

        case .budgets:
            return "Neues Budget"

        case .fixcosts:
            return "Neue Fixkosten"

        case .savings:
            return "Sparen hinzufügen"

        default:
            return "Neues Element"
        }
    }

    var addButtonAccessibilityLabel:
        LocalizedStringResource {
        switch selectedSection {
        case .transactions:
            return "Neue Buchung erstellen"

        case .budgets:
            return "Neues Budget erstellen"

        case .fixcosts:
            return "Fixkosten erstellen"

        case .savings:
            return "Sparen hinzufügen"

        default:
            return "Neues Element erstellen"
        }
    }

    // MARK: - Monatsnavigation

    var monthTitle: String {
        return selectedDate.formatted(.dateTime.month(.wide).year())
    }

    func moveSelectedPeriod(by value: Int) {
        guard let newDate = Calendar.current.date(
            byAdding: .month,
            value: value,
            to: selectedDate
        ) else {
            return
        }

//        withAnimation {
            selectedDate = newDate
//        }
    }
}
