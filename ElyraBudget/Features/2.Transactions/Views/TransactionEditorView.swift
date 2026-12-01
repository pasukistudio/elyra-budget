//
//  TransactionEditorView.swift
//  ElyraBudget
//
//  Created by Pascal Smigielski on 06.08.26.
//

import PhotosUI
import SwiftData
import OSLog
import QuickLook
import SwiftUI
import UniformTypeIdentifiers

#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct TransactionEditorView: View {
    let transaction: Transaction?
    let preselectedBudget: Budget?
    let initialDate: Date
    let group: BudgetGroup?

    // MARK: - Environment

    @Environment(\.dismiss)
    private var dismiss

    @Environment(\.modelContext)
    private var modelContext

    @Environment(ProAccessManager.self)
    private var proAccess

    // MARK: - Budgets

    @Query(
        filter: #Predicate<Budget> {
            !$0.isArchived
        },
        sort: [
            SortDescriptor(\Budget.sortOrder),
            SortDescriptor(\Budget.createdAt)
        ]
    )
    private var budgets: [Budget]

    @Query private var savingsGoals: [SavingsGoal]
    @Query private var savingsContributions: [SavingsContribution]

    // MARK: - Eingaben

    @State private var title: String
    @State private var amount: Decimal?
    @State private var date: Date
    @State private var note: String
    @State private var receiptFilename: String?
    @State private var receiptData: Data?
    @State private var selectedType: TransactionType
    @State private var selectedBudget: Budget?
    @State private var selectedGroup: BudgetGroup?
    @State private var confirmingMove = false

    @Query(sort: \BudgetGroup.sortOrder) private var allGroups: [BudgetGroup]

    // MARK: - Budgetmenü

    @State private var showingBudgetMenu = false
    @State private var showingReceiptImporter = false
    @State private var showingReceiptCamera = false
    @State private var showingReceiptLibrary = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showingReceiptPreview = false
    @State private var showingProUpgrade = false
    @State private var saveErrorMessage: String?

    // MARK: - Initialisierung

    init(
        transaction: Transaction? = nil,
        preselectedBudget: Budget? = nil,
        initialDate: Date = .now,
        group: BudgetGroup? = nil
    ) {
        self.transaction = transaction
        self.preselectedBudget = preselectedBudget
        self.initialDate = initialDate
        self.group = group ?? transaction?.group

        _title = State(
            initialValue: transaction?.title ?? ""
        )

        _amount = State(
            initialValue: transaction?.amount
        )

        _date = State(
            initialValue: transaction?.date ?? initialDate
        )

        _note = State(
            initialValue: transaction?.note ?? ""
        )
        _receiptFilename = State(
            initialValue: transaction?.receiptFilename
        )
        _receiptData = State(
            initialValue: transaction?.receiptData
                ?? transaction?.receiptFilename.flatMap(TransactionReceiptService.data(for:))
        )

        _selectedType = State(
            initialValue:
                transaction?.type ?? .expense
        )

        _selectedBudget = State(
            initialValue:
                transaction?.budget
                ?? preselectedBudget
        )

        _selectedGroup = State(
            initialValue: group ?? transaction?.group
        )
    }

    private var visibleBudgets: [Budget] {
        budgets.filter { budget in
            selectedGroup == nil || budget.group === selectedGroup
        }
    }

    private var effectiveGroup: BudgetGroup? {
        selectedGroup ?? selectedBudget?.group
    }

    private var areaChoices: [BudgetGroup] {
        allGroups.filter { !$0.isArchived }
    }

    private var staysInItsArea: Bool {
        transaction.map { !SwiftDataTransactionRepository.canChangeArea($0) } ?? false
    }

    /// The area the booking leaves, if the user chose another one.
    private var leftArea: BudgetGroup? {
        guard let old = transaction?.effectiveGroup, let new = effectiveGroup, old !== new else {
            return nil
        }
        return old
    }

    /// Others may see an area. With an account the app cannot tell which, so it
    /// asks every time.
    private var moveNeedsConfirmation: Bool {
        guard let old = leftArea, let new = effectiveGroup else { return false }
        return AppRuntimeConfiguration.isAccountSwitched
            || CloudKitSharedAreaService.isShared(groupID: old.id)
            || CloudKitSharedAreaService.isShared(groupID: new.id)
    }

    private func choose(_ area: BudgetGroup) {
        guard area !== effectiveGroup else { return }
        let budgetName = selectedBudget?.name
        selectedGroup = area
        // Budgets belong to an area; take the one with the same name, if any.
        selectedBudget = budgets.first {
            $0.group === area && !$0.isArchived
                && $0.name.localizedCaseInsensitiveCompare(budgetName ?? "") == .orderedSame
        }
    }

    // MARK: - Hauptansicht

    var body: some View {
        NavigationStack {
            ZStack {
                editorContent

                if showingBudgetMenu {
                    dismissBackground

                    VStack {
                        Spacer()

                        HStack {
                            Spacer()

                            TransactionEditorBudgetMenu(
                                budgets: visibleBudgets,
                                selectedBudget: $selectedBudget,
                                isPresented: $showingBudgetMenu
                            )
                                .padding(.trailing, 25)
                                .padding(.bottom, 360)
                        }
                    }
                    .allowsHitTesting(true)
                    .zIndex(2)
                }
            }
            #if os(macOS)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            #endif
            .background(editorBackground)
            .navigationTitle(
                transaction == nil
                    ? "Neue Buchung"
                    : "Buchung bearbeiten"
            )

            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif

            .toolbar {
                ToolbarItem(
                    placement: .cancellationAction
                ) {
                    Button("Abbrechen") {
                        dismiss()
                    }
                }

                ToolbarItem(
                    placement: .confirmationAction
                ) {
                    Button("Speichern") {
                        if moveNeedsConfirmation {
                            confirmingMove = true
                        } else {
                            saveTransaction()
                        }
                    }
                    .disabled(!canSave)
                }
            }
            .saveErrorAlert(message: $saveErrorMessage)
            .alert("In anderen Bereich verschieben?", isPresented: $confirmingMove) {
                Button("Verschieben") { saveTransaction() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Wer „\(effectiveGroup?.name ?? "")“ mit dir teilt, sieht die Buchung dann samt Notiz und Beleg. Aus „\(leftArea?.name ?? "")“ verschwindet sie.")
            }
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: "Belege an Buchungen")
            }
            #if os(iOS)
            .sheet(isPresented: $showingReceiptPreview) {
                if let url = receiptURL {
                    // The system preview brings no way to close it on its own.
                    NavigationStack {
                        ReceiptPreviewView(url: url)
                            .ignoresSafeArea(edges: .bottom)
                            .navigationTitle("Beleg")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) {
                                    Button("Fertig") { showingReceiptPreview = false }
                                }
                            }
                    }
                }
            }
            #endif
            .fileImporter(
                isPresented: $showingReceiptImporter,
                allowedContentTypes: [.image, .pdf],
                allowsMultipleSelection: false
            ) { result in
                do {
                    guard let url = try result.get().first else { return }
                    let filename = try TransactionReceiptService.importFile(from: url)
                    attachReceipt(filename, data: TransactionReceiptService.syncableData(for: filename))
                } catch {
                    receiptFailed()
                }
            }
            .photosPicker(isPresented: $showingReceiptLibrary, selection: $pickedPhoto, matching: .images)
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                pickedPhoto = nil
                Task { await attachPhoto(item) }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showingReceiptCamera) {
                ReceiptCameraView { image in
                    attachPhoto(image.jpegData(compressionQuality: 0.9))
                }
                .ignoresSafeArea()
            }
            #endif
        }
    }

    // MARK: - Beleg

    private func attachPhoto(_ item: PhotosPickerItem) async {
        let data = try? await item.loadTransferable(type: Data.self)
        #if os(iOS)
        // The library may hand out HEIC or PNG.
        attachPhoto(data.flatMap(UIImage.init(data:))?.jpegData(compressionQuality: 0.9))
        #else
        attachPhoto(data.flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .jpeg, properties: [:]))
        #endif
    }

    private func attachPhoto(_ jpeg: Data?) {
        guard let jpeg, let photo = try? TransactionReceiptService.importPhoto(jpeg) else {
            receiptFailed()
            return
        }
        attachReceipt(photo.filename, data: photo.data)
    }

    private func attachReceipt(_ filename: String, data: Data?) {
        #if DEBUG
        // With an account the receipt has to fit on the server.
        if AppRuntimeConfiguration.isAccountSwitched,
           let data, data.count > SyncReceipt.sizeLimit {
            saveErrorMessage = "Der Beleg ist zu groß. PDFs dürfen höchstens 2 MB haben."
            return
        }
        #endif
        receiptFilename = filename
        receiptData = data
    }

    private func receiptFailed() {
        saveErrorMessage = "Der Beleg konnte nicht gespeichert werden."
    }

    // MARK: - Editor-Inhalt

    private var editorContent: some View {
        ScrollView {
            VStack(
                alignment: .leading,
                spacing: 26
            ) {
                TransactionEditorAmountSection(
                    amount: $amount,
                    selectedType: $selectedType,
                    cardBackground: cardBackground,
                    focusOnAppear: transaction == nil
                )
                if let hint = MissingInput.hint(title: cleanedTitle, amount: normalizedAmount) {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, -16)
                }
                TransactionEditorDetailsSection(
                    title: $title,
                    date: $date,
                    selectedBudget: $selectedBudget,
                    showingBudgetMenu: $showingBudgetMenu,
                    footerText: budgetFooterText,
                    cardBackground: cardBackground
                )
                areaRow
                    .padding(.horizontal, 4)
                TransactionEditorNoteSection(
                    note: $note,
                    cardBackground: cardBackground
                )
                receiptSection
            }
            .padding(.horizontal, 17)
            .padding(.top, 18)
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Hintergrund

    private var editorBackground: some View {
        #if os(iOS)
        Color(
            uiColor: .systemGroupedBackground
        )
        .ignoresSafeArea()
        #else
        Color.secondary
            .opacity(0.06)
            .ignoresSafeArea()
        #endif
    }

    // MARK: - Hilfsansichten

    private var cardBackground: Color {
        #if os(iOS)
        Color(
            uiColor:
                .secondarySystemGroupedBackground
        )
        #else
        Color.secondary.opacity(0.08)
        #endif
    }

    // MARK: - Hintergrund zum Schließen

    private var dismissBackground: some View {
        Color.black
            .opacity(0.001)
            .ignoresSafeArea()
            .contentShape(Rectangle())
            .onTapGesture {
                closeBudgetMenu()
            }
            .zIndex(1)
    }

    private func closeBudgetMenu() {
        withAnimation(
            .easeInOut(duration: 0.16)
        ) {
            showingBudgetMenu = false
        }
    }

    // MARK: - Werte

    private var cleanedTitle: String {
        title.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    private var cleanedNote: String {
        note.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
    }

    private var normalizedAmount: Decimal {
        guard let amount else {
            return 0
        }

        return amount < 0
            ? -amount
            : amount
    }

    private var canSave: Bool {
        !cleanedTitle.isEmpty
            && normalizedAmount > 0
    }

    private var budgetFooterText: String {
        switch selectedType {
        case .expense:
            return "Ausgaben erhöhen den verwendeten Betrag des ausgewählten Budgets."

        case .refund:
            return "Rückerstattungen reduzieren den verwendeten Betrag des ausgewählten Budgets."

        case .income:
            return "Einnahmen beeinflussen das Budget nicht."
        }
    }

    @ViewBuilder
    private var areaRow: some View {
        if staysInItsArea || areaChoices.count < 2 {
            VStack(alignment: .leading, spacing: 6) {
                BudgetGroupContextRow(group: effectiveGroup)
                if staysInItsArea, areaChoices.count > 1 {
                    Text("Aus Fixkosten oder einem Sparziel gebucht, deshalb bleibt der Bereich.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        } else {
            Menu {
                ForEach(areaChoices) { area in
                    Button {
                        closeKeyboard()
                        choose(area)
                    } label: {
                        Label(area.name, systemImage: area === effectiveGroup ? "checkmark" : area.iconName)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    BudgetGroupContextRow(group: effectiveGroup)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var receiptSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            TransactionEditorSectionHeader(title: "Beleg")
            if let url = receiptURL {
                VStack(spacing: 10) {
                    Button {
                        #if os(iOS)
                        showingReceiptPreview = true
                        #elseif os(macOS)
                        NSWorkspace.shared.open(url)
                        #endif
                    } label: {
                        HStack {
                            Label(TransactionReceiptService.displayName(for: url.lastPathComponent), systemImage: "doc.fill")
                                .lineLimit(1)
                            Spacer()
                            Image(systemName: "eye")
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .buttonStyle(.plain)

                    HStack {
                        ShareLink(item: url) {
                            Label("Teilen", systemImage: "square.and.arrow.up")
                        }
                        Spacer()
                        Button("Entfernen", role: .destructive) {
                            self.receiptFilename = nil
                            self.receiptData = nil
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if proAccess.hasPro {
                Menu {
                    #if os(iOS)
                    if ReceiptCameraView.isAvailable {
                        Button("Kamera", systemImage: "camera") {
                            closeKeyboard()
                            showingReceiptCamera = true
                        }
                    }
                    #endif
                    Button("Galerie", systemImage: "photo.on.rectangle") {
                        closeKeyboard()
                        showingReceiptLibrary = true
                    }
                    Button("Dateien", systemImage: "folder") {
                        closeKeyboard()
                        showingReceiptImporter = true
                    }
                } label: {
                    Label("Foto oder PDF hinzufügen", systemImage: "paperclip")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .menuOrder(.fixed)
                .buttonStyle(.bordered)
            } else {
                Button {
                    showingProUpgrade = true
                } label: {
                    Label("Foto oder PDF hinzufügen · PRO", systemImage: "lock.fill")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var receiptURL: URL? {
        guard let receiptFilename else { return nil }
        if let url = TransactionReceiptService.url(for: receiptFilename),
           FileManager.default.fileExists(atPath: url.path) {
            return url
        }
        guard let receiptData else { return nil }
        return try? TransactionReceiptService.temporaryURL(
            for: receiptFilename,
            data: receiptData
        )
    }

    // MARK: - Speichern

    private func saveTransaction() {
        guard canSave else {
            return
        }

        let draft = TransactionDraft(
            title: cleanedTitle,
            amount: normalizedAmount,
            date: date,
            note: cleanedNote,
            type: selectedType,
            budget: selectedBudget,
            group: effectiveGroup,
            receiptFilename: receiptFilename,
            receiptData: receiptData
        )
        let roundUp = RoundUpContext(
            savingsGoals: savingsGoals,
            contributions: savingsContributions
        )
        let repository: any TransactionRepository = SwiftDataTransactionRepository(modelContext: modelContext)
        do {
            if let transaction {
                try repository.update(transaction, with: draft, roundUp: roundUp)
            } else {
                try repository.create(draft, roundUp: roundUp)
            }
            dismiss()
        } catch TransactionRepositoryError.roundUpFailed {
            saveErrorMessage = "Die Buchung konnte nicht aufgerundet werden."
        } catch {
            AppLogger.persistence.error(
                "Buchung konnte nicht gespeichert werden: \(error)"
            )
            saveErrorMessage = "Die Buchung konnte nicht gespeichert werden."
        }
    }

}

#if os(iOS)
private struct ReceiptPreviewView: UIViewControllerRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator {
        Coordinator(url: url)
    }

    func makeUIViewController(context: Context) -> QLPreviewController {
        let controller = QLPreviewController()
        controller.dataSource = context.coordinator
        return controller
    }

    func updateUIViewController(_ controller: QLPreviewController, context: Context) {}

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        let url: URL

        init(url: URL) {
            self.url = url
        }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int {
            1
        }

        func previewController(
            _ controller: QLPreviewController,
            previewItemAt index: Int
        ) -> QLPreviewItem {
            url as NSURL
        }
    }
}
#endif

// MARK: - UIKit-Systemmaterial

#if os(iOS)

private struct SystemMaterialView:
    UIViewRepresentable {

    let style: UIBlurEffect.Style

    func makeUIView(
        context: Context
    ) -> UIVisualEffectView {
        let effect = UIBlurEffect(
            style: style
        )

        let view = UIVisualEffectView(
            effect: effect
        )

        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false

        return view
    }

    func updateUIView(
        _ uiView: UIVisualEffectView,
        context: Context
    ) {
        uiView.effect = UIBlurEffect(
            style: style
        )
    }
}

#endif
