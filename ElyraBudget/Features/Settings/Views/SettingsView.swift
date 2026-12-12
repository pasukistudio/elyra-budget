import SwiftData
import OSLog
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.modelContext) private var modelContext
    /// The area chosen in the app, which managing areas may change.
    @Binding private var selectedGroup: BudgetGroup?

    @State private var page: SettingsPage?

    @State private var showingWhatsNew = false
    @State private var draftName = ""
    @State private var showingProUpgrade = false
    @State private var proUpgradeFeature = String(localized: "Mehr Funktionen")
    @State private var saveErrorMessage: String?
    @State private var showingBackupExporter = false
    @State private var backupDocument: ElyraBudgetBackupDocument?
    @State private var showingBackupImporter = false
    @State private var pendingBackupData: Data?
    @State private var showingImportConfirmation = false

    @Query(
        sort: \UserSettings.updatedAt,
        order: .reverse
    )
    private var profiles: [UserSettings]

    @Query(filter: #Predicate<SavingsGoal> { $0.isArchived })
    private var archivedGoals: [SavingsGoal]

    @Query(
        filter: #Predicate<BudgetGroup> { !$0.isArchived },
        sort: [SortDescriptor<BudgetGroup>(\.sortOrder), SortDescriptor<BudgetGroup>(\.createdAt)]
    )
    private var areas: [BudgetGroup]

    init(selectedGroup: Binding<BudgetGroup?> = .constant(nil)) {
        _selectedGroup = selectedGroup
    }

    var body: some View {
        Form {
            profileSection
            AccountSettingsSection()
            areaSection
            currencySection
            appearanceSection
            accentColorSection
            notificationsSection
            dataSection
            helpSection
            aboutSection

            #if DEBUG
                developerSection
            #endif
        }
        .navigationTitle("Einstellungen")
        .sheet(item: $page, onDismiss: leaveArchivedArea) { page in
            sheet(for: page)
        }

        #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
        #endif

            .task {
                createProfileIfNeeded()
            }
            .onChange(
                of: profiles.first?.updatedAt,
                initial: true
            ) {
                loadDraftName()
            }
            .onDisappear {
                saveName()
            }
            .saveErrorAlert(message: $saveErrorMessage)
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: proUpgradeFeature)
            }
            .fileExporter(
                isPresented: $showingBackupExporter,
                document: backupDocument,
                contentType: .json,
                defaultFilename: "ElyraBudget-Backup"
            ) { result in
                if case .failure(let error) = result {
                    saveErrorMessage = String(localized: "Die Sicherung konnte nicht exportiert werden: \(error.localizedDescription)")
                }
            }
            .fileImporter(
                isPresented: $showingBackupImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                handleBackupImportSelection(result)
            }
            .confirmationDialog(
                "Backup importieren?",
                isPresented: $showingImportConfirmation,
                titleVisibility: .visible
            ) {
                Button("Bestehende Daten ersetzen", role: .destructive) {
                    importPendingBackup()
                }
                Button("Abbrechen", role: .cancel) {
                    pendingBackupData = nil
                }
            } message: {
                Text(BackupImportNote.text)
            }
    }

    // MARK: - Bereiche und Pro

    private var areaSection: some View {
        Section {
            pageButton(.areas, "Bereiche verwalten", "square.stack.fill", .indigo)
            NavigationLink {
                SharedAreasView()
            } label: {
                SettingsRowLabel(title: "Geteilte Bereiche", symbol: "person.2.fill", color: .teal)
            }
            proRow
        }
    }

    // MARK: - Daten

    private var dataSection: some View {
        Section("Daten") {
            actionButton("Backup exportieren", "square.and.arrow.up", .blue) {
                prepareBackupExport()
            }
            actionButton("Backup importieren", "square.and.arrow.down", .blue) {
                showingBackupImporter = true
            }
            pageButton(.archivedBudgets, "Archivierte Budgets", "archivebox.fill", .brown)
            pageButton(.archivedSavings, "Archivierte Sparziele", "archivebox.fill", DesignColor.saving)
            actionButton("Wiederkehrende Buchungen", "arrow.triangle.2.circlepath", DesignColor.fixedCost) {
                if proAccess.hasPro {
                    page = .recurringTransactions
                } else {
                    showProUpgrade(String(localized: "Wiederkehrende Buchungen"))
                }
            }

            Text("Übertrage deine Daten lokal zwischen App-Versionen. Belege werden mitgesichert.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }

    private func pageButton(
        _ target: SettingsPage,
        _ title: LocalizedStringKey,
        _ symbol: String,
        _ color: Color
    ) -> some View {
        actionButton(title, symbol, color) { page = target }
    }

    private func actionButton(
        _ title: LocalizedStringKey,
        _ symbol: String,
        _ color: Color,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            SettingsRowLabel(title: title, symbol: symbol, color: color)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func sheet(for page: SettingsPage) -> some View {
        switch page {
        case .areas:
            BudgetGroupManagementView(selectedGroup: $selectedGroup)
        case .archivedBudgets:
            ArchivedBudgetsView()
        case .archivedSavings:
            ArchivedSavingsView(goals: visibleArchivedGoals)
        case .recurringTransactions:
            RecurringTransactionsView(selectedGroup: selectedGroup)
        }
    }

    private var visibleArchivedGoals: [SavingsGoal] {
        guard let selectedGroup else { return archivedGoals }
        return archivedGoals.filter { $0.group === selectedGroup }
    }

    /// The chosen area may have been archived on the management page.
    private func leaveArchivedArea() {
        if selectedGroup?.isArchived == true {
            selectedGroup = areas.first { !$0.isArchived }
        }
    }

    // MARK: - Hilfe und Rechtliches

    private var helpSection: some View {
        Section("Hilfe und Rechtliches") {
            Link(destination: URL(string: "mailto:support@pasukistudio.de?subject=Elyra%20Budget%20Support")!) {
                SettingsRowLabel(title: "Support per E-Mail", symbol: "envelope.fill", color: .blue)
            }

            actionButton("Was ist neu", "sparkles", .orange) {
                showingWhatsNew = true
            }
            .sheet(isPresented: $showingWhatsNew) {
                WhatsNewView()
            }

            Link(destination: URL(string: "https://pasukistudio.de/datenschutz/")!) {
                SettingsRowLabel(title: "Datenschutz", symbol: "hand.raised.fill", color: .gray)
            }

            Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                SettingsRowLabel(title: "Nutzungsbedingungen (EULA)", symbol: "doc.text.fill", color: .gray)
            }
        }
    }

    private var aboutSection: some View {
        Section("Über Elyra Budget") {
            LabeledContent("Version") {
                Text(appVersion)
                    .foregroundStyle(.secondary)
            }

            Link(destination: URL(string: "https://github.com/pasukistudio/elyra-budget")!) {
                SettingsRowLabel(title: "Projekt auf GitHub", symbol: "chevron.left.forwardslash.chevron.right", color: .gray)
            }

            Link(destination: URL(string: "https://github.com/pasukistudio/elyra-budget/issues")!) {
                SettingsRowLabel(title: "Fehler auf GitHub melden", symbol: "ladybug.fill", color: .red)
            }
        }
    }

    private var appVersion: String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "–"
        return String(localized: "\(version) (Build \(build))")
    }

    private var notificationsSection: some View {
        Section("Benachrichtigungen") {
            NavigationLink {
                NotificationSettingsView(
                    profile: profiles.first,
                    saveSettings: saveSettings,
                    requestPermission: requestNotificationPermissionIfNeeded(for:)
                )
            } label: {
                LabeledContent {
                    Text(notificationSummary)
                        .font(.footnote)
                } label: {
                    SettingsRowLabel(title: "Benachrichtigungen", symbol: "bell.badge.fill", color: .red)
                }
            }
        }
    }

    private var notificationSummary: String {
        guard let profile = profiles.first else { return String(localized: "Wird geladen …") }

        let enabledCount = [
            profile.budgetNotificationsEnabled,
            profile.savingsContributionNotificationsEnabled,
            profile.savingsGoalCompletionNotificationsEnabled,
            profile.automaticBookingFailureNotificationsEnabled,
            profile.monthlySummaryNotificationsEnabled,
            profile.forecastRiskNotificationsEnabled,
            profile.overdueFixedCostNotificationsEnabled,
            profile.unusualExpenseNotificationsEnabled,
            profile.dailyDigestNotificationsEnabled
        ].filter { $0 }.count

        return enabledCount == 0 ? String(localized: "Aus") : String(localized: "\(enabledCount) aktiv")
    }

    private func requestNotificationPermissionIfNeeded(for isEnabled: Bool) {
        guard isEnabled else { return }
        Task {
            _ = await FixedCostNotificationScheduler.requestAuthorizationIfNeeded()
        }
    }

    // MARK: - Währung

    private var currencySection: some View {
        Section {
            if let profile = profiles.first {
                Picker(
                    "Standardwährung für neue Bereiche",
                    selection: Binding(
                        get: {
                            AppCurrency.resolved(profile.currencyRawValue)
                        },
                        set: { currency in
                            profile.currencyRawValue = currency.rawValue
                            profile.updatedAt = .now
                            saveSettings()
                        }
                    )
                ) {
                    ForEach(
                        CurrencyFeature.choicesForOwn(current: AppCurrency.resolved(profile.currencyRawValue))
                    ) { currency in
                        Text(currency.title).tag(currency)
                    }
                }
            }
        } header: {
            Text("Währung")
        } footer: {
            Text("Jeder Bereich hat seine eigene Währung. Diese gilt nur für neue Bereiche; bestehende Beträge ändern sich nicht.")
        }
    }

    // MARK: - Profil

    @ViewBuilder
    private var profileSection: some View {
        Section("Profil") {
            if profiles.first != nil {
                HStack(spacing: 12) {
                    IconTile(symbol: "person.fill", color: .accentColor, size: 30)
                    TextField(
                        "Dein Name",
                        text: $draftName
                    )
                    .textContentType(.name)

                    #if os(iOS)
                        .submitLabel(.done)
                    #endif

                        .onSubmit {
                            saveName()
                        }
                }
            } else {
                ProgressView()
            }
        }
    }

    // MARK: - Erscheinungsbild

    @ViewBuilder
    private var appearanceSection: some View {
        Section("Darstellung") {
            if let profile = profiles.first {
                Picker(
                    "Erscheinungsbild",
                    selection: Binding(
                        get: {
                            AppAppearance(
                                rawValue: profile.appearanceRawValue
                            ) ?? .system
                        },
                        set: { appearance in
                            profile.appearanceRawValue =
                                appearance.rawValue

                            profile.updatedAt = Date()
                            saveSettings()
                        }
                    )
                ) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Label(
                            appearance.title,
                            systemImage: appearance.icon
                        )
                        .tag(appearance)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
    }

    // MARK: - Akzentfarbe

    @ViewBuilder
    private var accentColorSection: some View {
        Section {
            if let profile = profiles.first {
                customColorRow(profile: profile)
            }
        } header: {
            Text("Akzentfarbe")
        } footer: {
            Text(
                "Eigene Farben sind Bestandteil von Elyra Budget Pro."
            )
        }
    }

    private func customColorRow(
        profile: UserSettings
    ) -> some View {
        PresetColorSelectionView(
            selection: Binding(
                get: {
                    BrandColor.selectedHex(
                        rawValue: profile.accentColorRawValue,
                        customHex: profile.customAccentHex
                    )
                },
                set: { profile.customAccentHex = $0 }
            ),
            title: "Farbe"
        ) { hex in
            profile.customAccentHex = hex
            profile.accentColorRawValue = AppAccentColor.custom.rawValue
            profile.updatedAt = .now
            saveSettings()
        }
    }

    // MARK: - Pro

    private func showProUpgrade(_ feature: String) {
        proUpgradeFeature = feature
        showingProUpgrade = true
    }

    private var proRow: some View {
        Button {
            showProUpgrade(String(localized: "Mehr Funktionen"))
        } label: {
            HStack(spacing: 12) {
                IconTile(
                    symbol: proAccess.hasPro ? "checkmark.seal.fill" : "sparkles",
                    color: proAccess.hasPro ? .green : .accentColor,
                    size: 30
                )

                VStack(alignment: .leading, spacing: 2) {
                    Text(proAccess.hasPro ? String(localized: "Pro ist freigeschaltet") : String(localized: "Pro entdecken"))
                        .foregroundStyle(.primary)
                    Text(
                        proAccess.hasPro
                            ? String(localized: "Alle verfügbaren Pro-Funktionen sind aktiv.")
                            : String(localized: "Mehr Kontrolle, tiefere Einblicke und eigene Gestaltung.")
                    )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                }

                Spacer()

                if !proAccess.hasPro {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Entwicklung

    #if DEBUG
        private var developerSection: some View {
            Section("Entwicklung") {
                Toggle("Free-Ansicht testen", isOn: Binding(
                    get: { UserDefaults.standard.bool(forKey: ProAccessManager.showFreeVersionKey) },
                    set: { value in
                        UserDefaults.standard.set(value, forKey: ProAccessManager.showFreeVersionKey)
                        proAccess.hasPro = !value
                        Task { await proAccess.refreshEntitlement() }
                    }
                ))

                NavigationLink("Konto-Werkzeuge") {
                    AccountToolsView()
                }

                Toggle(
                    "Pro zum Testen aktivieren",
                    isOn: Binding(
                        get: {
                            proAccess.hasPro
                        },
                        set: { newValue in
                            if newValue {
                                proAccess.enableProForTesting()
                            } else {
                                proAccess.disableProForTesting()
                            }
                        }
                    )
                )
            }
        }
    #endif

    // MARK: - Namensverwaltung

    private func loadDraftName() {
        guard let profile = profiles.first else {
            return
        }

        draftName = profile.name
    }

    private func saveName() {
        guard let profile = profiles.first else {
            return
        }

        let cleanedName = draftName
            .trimmingCharacters(
                in: .whitespacesAndNewlines
            )

        guard profile.name != cleanedName else {
            return
        }

        profile.name = cleanedName
        profile.updatedAt = Date()

        saveSettings()
    }

    // MARK: - SwiftData

    private func createProfileIfNeeded() {
        guard profiles.isEmpty else {
            return
        }

        let profile = UserSettings()
        modelContext.insert(profile)

        saveSettings()
    }

    private func saveSettings() {
        guard modelContext.hasChanges else {
            return
        }

        do {
            try modelContext.save()
        } catch {
            modelContext.rollback()
            AppLogger.persistence.error(
                "UserSettings konnten nicht gespeichert werden: \(error)"
            )
            saveErrorMessage = String(localized: "Die Einstellungen konnten nicht gespeichert werden.")
        }
    }

    private func prepareBackupExport() {
        do {
            backupDocument = ElyraBudgetBackupDocument(
                data: try ElyraBudgetBackupService.exportData(from: modelContext)
            )
            showingBackupExporter = true
        } catch {
            saveErrorMessage = String(localized: "Die Sicherung konnte nicht erstellt werden: \(error.localizedDescription)")
        }
    }

    private func handleBackupImportSelection(
        _ result: Result<[URL], Error>
    ) {
        do {
            guard let url = try result.get().first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            pendingBackupData = try Data(contentsOf: url)
            showingImportConfirmation = true
        } catch {
            saveErrorMessage = String(localized: "Die Sicherung konnte nicht gelesen werden: \(error.localizedDescription)")
        }
    }

    private func importPendingBackup() {
        guard let pendingBackupData else { return }
        do {
            try ElyraBudgetBackupService.importData(
                pendingBackupData,
                into: modelContext
            )
            self.pendingBackupData = nil
        } catch {
            saveErrorMessage = UserFacingError.message(
                for: error,
                fallback: String(localized: "Die Sicherung konnte nicht eingelesen werden.")
            )
        }
    }

}

#Preview("Free") {
    NavigationStack {
        SettingsView()
    }
    .environment(ProAccessManager())
    .modelContainer(
        for: [UserSettings.self, SharedBudgetAreaTombstoneRecord.self],
        inMemory: true
    )
}

#Preview("Pro") {
    let proAccess = ProAccessManager()
    proAccess.hasPro = true

    return NavigationStack {
        SettingsView()
    }
    .environment(proAccess)
    .modelContainer(
        for: [UserSettings.self, SharedBudgetAreaTombstoneRecord.self],
        inMemory: true
    )
}

private enum SettingsPage: String, Identifiable {
    case areas
    case archivedBudgets
    case archivedSavings
    case recurringTransactions

    var id: Self { self }
}

/// A settings row with a spot of colour in front.
struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let symbol: String
    let color: Color

    var body: some View {
        Label {
            // Not `.primary`: inside a link that would be the tint.
            Text(title)
                .foregroundStyle(Color.primary)
        } icon: {
            IconTile(symbol: symbol, color: color, size: 30)
        }
    }
}

/// What the person is told before a backup replaces the local data.
enum BackupImportNote {
    static let text = String(localized: "Die lokalen Daten dieser App werden durch die Sicherung ersetzt. Dein Konto wird beim nächsten Abgleich an diesen Stand angeglichen, das kann auch Einträge im Konto ändern oder entfernen. Wiederhergestellte geteilte Bereiche müssen anschließend bewusst neu geteilt werden.")
}
