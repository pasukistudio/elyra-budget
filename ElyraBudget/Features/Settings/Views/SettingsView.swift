import SwiftData
import OSLog
import SwiftUI
import UniformTypeIdentifiers

/// The name as typed. Another setting or a sync changes the profile too; that
/// must not throw away what has not been saved yet.
struct NameDraft {
    var text = ""
    private var loaded = ""

    mutating func load(_ name: String) {
        guard text == loaded else { return }
        text = name
        loaded = name
    }

    /// The cleaned name to save, nil if nothing was typed.
    mutating func commit() -> String? {
        guard text != loaded else { return nil }
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = name
        loaded = name
        return name
    }
}

struct SettingsView: View {
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.modelContext) private var modelContext
    /// The area chosen in the app, which managing areas may change.
    @Binding private var selectedGroup: BudgetGroup?

    @State private var page: SettingsPage?

    @State private var showingWhatsNew = false
    @State private var nameDraft = NameDraft()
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
            AccountSettingsSection(
                leading: { profileRow },
                trailing: { areaRows }
            )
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
            // Read only: which areas are shared, for the number in the row.
            .task {
                await SharingStatusStore.shared.refresh()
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

    @ViewBuilder
    private var areaRows: some View {
        Button {
            page = .areas
        } label: {
            valueRow("Bereiche verwalten", "square.stack.fill", value: areas.count.formatted(), chevron: true)
        }
        .buttonStyle(.plain)
        NavigationLink {
            SharedAreasView()
        } label: {
            valueRow("Geteilte Bereiche", "person.2.fill", value: sharedSummary)
        }
        proRow
    }

    private var sharedSummary: String {
        let statuses = SharingStatusStore.shared.statuses
        let count = areas.filter { statuses[$0.id]?.shared == true }.count
        return count == 0 ? String(localized: "Keine") : String(localized: "\(count) geteilt")
    }

    /// A title with its value on the right; the arrow of a link comes by itself.
    private func valueRow(
        _ title: LocalizedStringKey,
        _ symbol: String,
        value: String,
        chevron: Bool = false
    ) -> some View {
        AdaptiveStack {
            SettingsRowLabel(title: title, symbol: symbol)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if chevron { SettingsChevron() }
            }
        }
        .contentShape(Rectangle())
    }

    // MARK: - Daten

    private var dataSection: some View {
        Section("Daten") {
            actionButton("Backup exportieren", "square.and.arrow.up") {
                prepareBackupExport()
            }
            actionButton("Backup importieren", "square.and.arrow.down") {
                showingBackupImporter = true
            }
            pageButton(.archivedBudgets, "Archivierte Budgets", "archivebox")
            pageButton(.archivedSavings, "Archivierte Sparziele", "archivebox")
            actionButton("Wiederkehrende Buchungen", "arrow.triangle.2.circlepath") {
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
        _ symbol: String
    ) -> some View {
        actionButton(title, symbol) { page = target }
    }

    private func actionButton(
        _ title: LocalizedStringKey,
        _ symbol: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            linkRow(title, symbol)
        }
        .buttonStyle(.plain)
    }

    private func linkRow(_ title: LocalizedStringKey, _ symbol: String) -> some View {
        HStack {
            SettingsRowLabel(title: title, symbol: symbol)
            Spacer()
            SettingsChevron()
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder
    private func sheet(for page: SettingsPage) -> some View {
        switch page {
        case .areas:
            BudgetGroupManagementView(selectedGroup: $selectedGroup)
        case .archivedBudgets:
            ArchivedBudgetsView(group: selectedGroup)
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
                linkRow("Support per E-Mail", "envelope.fill")
            }

            NavigationLink {
                PaymentHelpView()
            } label: {
                SettingsRowLabel(title: "Apple-Pay-Zahlungen erfassen", symbol: "creditcard.fill")
            }

            actionButton("Was ist neu", "gift.fill") {
                showingWhatsNew = true
            }
            .sheet(isPresented: $showingWhatsNew) {
                WhatsNewView()
            }

            Link(destination: URL(string: "https://pasukistudio.de/datenschutz/")!) {
                linkRow("Datenschutz", "hand.raised.fill")
            }

            Link(destination: URL(string: "https://www.apple.com/legal/internet-services/itunes/dev/stdeula/")!) {
                linkRow("Nutzungsbedingungen (EULA)", "doc.text.fill")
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
                linkRow("Projekt auf GitHub", "chevron.left.forwardslash.chevron.right")
            }

            Link(destination: URL(string: "https://github.com/pasukistudio/elyra-budget/issues")!) {
                linkRow("Fehler auf GitHub melden", "ladybug.fill")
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
                    SettingsRowLabel(title: "Benachrichtigungen", symbol: "bell.badge.fill")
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
                } label: {
                    Text("Für neue Bereiche")
                } currentValueLabel: {
                    Text(verbatim: AppCurrency.resolved(profile.currencyRawValue).rawValue)
                }
            }
            ForEach(areas) { area in
                LabeledContent {
                    Text(verbatim: area.currencyRawValue)
                } label: {
                    Label {
                        Text(area.name)
                    } icon: {
                        Image(systemName: area.iconName)
                            .foregroundStyle(.tint)
                    }
                }
            }
        } header: {
            Text("Währung")
        } footer: {
            Text("Jeder Bereich hat seine eigene Währung. Beträge werden nie umgerechnet.")
        }
    }

    // MARK: - Profil

    @ViewBuilder
    private var profileRow: some View {
        if profiles.first != nil {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.fill")
                    .font(.largeTitle)
                    .imageScale(.large)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                TextField(
                    "Dein Name",
                    text: $nameDraft.text
                )
                .font(.title3.weight(.semibold))
                .textContentType(.name)

                #if os(iOS)
                    .submitLabel(.done)
                #endif

                    .onSubmit {
                        saveName()
                    }
            }
            .padding(.vertical, 4)
        } else {
            ProgressView()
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
            valueRow(
                "Elyra Budget Pro",
                "sparkles",
                value: proAccess.hasPro ? String(localized: "Aktiv") : String(localized: "Entdecken"),
                chevron: !proAccess.hasPro
            )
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

        nameDraft.load(profile.name)
    }

    private func saveName() {
        guard let profile = profiles.first, let name = nameDraft.commit(),
              profile.name != name else {
            return
        }

        profile.name = name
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
        guard let data = pendingBackupData else { return }
        Task {
            do {
                // A running sync would write its memory back without the note.
                try await SyncCoordinator.shared.exclusively {
                    let areas = try SyncEngine.areaKeys(in: modelContext)
                    try ElyraBudgetBackupService.importData(data, into: modelContext)
                    do {
                        try SyncEngine.noteImport(in: modelContext, replacing: areas)
                    } catch {
                        // The import itself went through.
                        AppLogger.persistence.error("Import nicht für den Abgleich vermerkt: \(error.localizedDescription)")
                    }
                }
                pendingBackupData = nil
                await SyncCoordinator.shared.syncAutomatically(modelContext)
            } catch {
                saveErrorMessage = UserFacingError.message(
                    for: error,
                    fallback: String(localized: "Die Sicherung konnte nicht eingelesen werden.")
                )
            }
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

/// A settings row with a plain symbol in the accent colour.
struct SettingsRowLabel: View {
    let title: LocalizedStringKey
    let symbol: String

    var body: some View {
        Label {
            // Not `.primary`: inside a link that would be the tint.
            Text(title)
                .foregroundStyle(Color.primary)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
        }
    }
}

/// The arrow of rows that are buttons rather than links.
struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.tertiary)
            .accessibilityHidden(true)
    }
}

/// What the person is told before a backup replaces the local data.
enum BackupImportNote {
    static let text = String(localized: "Die lokalen Daten dieser App werden durch die Sicherung ersetzt. Dein Konto wird beim nächsten Abgleich an diesen Stand angeglichen, das kann auch Einträge im Konto ändern, entfernen oder gelöschte zurückholen. In geteilten Bereichen gilt das für alle Mitglieder: Sie sehen wiederhergestellte Einträge wieder.")
}
