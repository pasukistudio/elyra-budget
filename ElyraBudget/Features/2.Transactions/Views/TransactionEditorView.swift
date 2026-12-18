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

import UIKit

struct TransactionEditorView: View {
    let transaction: Transaction?
    let preselectedBudget: Budget?
    let initialDate: Date
    let group: BudgetGroup?
    private let initialAmount: Decimal?
    /// A photo taken before the editor opened, attached as the receipt.
    private let initialReceiptJPEG: Data?
    /// Set for a booking filled in from a payment.
    private let payment: PaymentPrefill?
    private let suggestedBudget: Budget?
    private let sharedReceiptCopy: SharedReceiptCopy?

    // MARK: - Environment

    @Environment(\.captureClose) private var captureClose
    @Environment(BookingUndo.self) private var bookingUndo: BookingUndo?
    @Environment(\.appCurrencyCode) private var currencyCode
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
    /// Receipt files this editor wrote to the receipt folder. Those that no
    /// booking refers to when the editor goes away are removed again.
    @State private var createdReceiptFiles: [String] = []
    @State private var selectedType: TransactionType
    @State private var selectedBudget: Budget?
    @State private var selectedGroup: BudgetGroup?
    @State private var confirmingMove = false
    /// A booking of another area that is to get the shared receipt.
    @State private var attachTarget: Transaction?

    @Query(sort: \BudgetGroup.sortOrder) private var allGroups: [BudgetGroup]

    // MARK: - Budgetmenü

    @State private var showingBudgetMenu = false
    @State private var showingReceiptImporter = false
    @State private var showingReceiptCamera = false
    @State private var showingReceiptLibrary = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showingReceiptPreview = false
    @State private var confirmingReceiptRemoval = false
    @State private var showingProUpgrade = false
    @State private var confirmingDeletion = false
    @State private var saveErrorMessage: String?
    @State private var didPrepare = false
    @State private var didAttachSharedReceipt = false
    /// Builds the amount field anew after the app changed the amount.
    @State private var amountRevision = 0
    /// Proposed from the last booking; an income takes it back again.
    @State private var proposedBudget: Budget?
    @State private var proposalWithdrawn = false

    // MARK: - Initialisierung

    init(
        transaction: Transaction? = nil,
        preselectedBudget: Budget? = nil,
        initialDate: Date = .now,
        initialType: TransactionType = .expense,
        initialAmount: Decimal? = nil,
        initialReceiptJPEG: Data? = nil,
        payment: PaymentPrefill? = nil,
        sharedReceiptCopy: SharedReceiptCopy? = nil,
        suggestedBudget: Budget? = nil,
        group: BudgetGroup? = nil
    ) {
        let initialAmount = initialAmount
            ?? payment?.amount(for: group?.currencyRawValue ?? AppCurrency.eur.rawValue)
        self.payment = payment
        self.sharedReceiptCopy = sharedReceiptCopy
        self.suggestedBudget = suggestedBudget
        self.initialAmount = initialAmount
        self.initialReceiptJPEG = initialReceiptJPEG
        self.transaction = transaction
        self.preselectedBudget = preselectedBudget
        self.initialDate = initialDate
        self.group = group ?? transaction?.group

        _title = State(
            initialValue: transaction?.title ?? payment?.title ?? ""
        )

        _amount = State(
            initialValue: transaction?.amount ?? initialAmount
        )

        _date = State(
            initialValue: transaction?.date ?? payment?.date ?? initialDate
        )

        _note = State(
            initialValue: transaction?.note ?? payment?.note ?? ""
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
                transaction?.type ?? initialType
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

    /// Nil once deleted: the page is drawn a last time while it closes, and
    /// a deleted booking must not be read then.
    private var storedTransaction: Transaction? {
        transaction.flatMap { $0.isDeleted || $0.modelContext == nil ? nil : $0 }
    }

    private var staysInItsArea: Bool {
        storedTransaction.map { !SwiftDataTransactionRepository.canChangeArea($0) } ?? false
    }

    /// The area the booking leaves, if the user chose another one.
    private var leftArea: BudgetGroup? {
        guard let old = storedTransaction?.effectiveGroup, let new = effectiveGroup, old !== new else {
            return nil
        }
        return old
    }

    /// Others may see an area. With an account the app cannot tell which, so it
    /// asks every time.
    private var moveNeedsConfirmation: Bool {
        guard leftArea != nil, effectiveGroup != nil else { return false }
        return true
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

    // MARK: - Vorbelegung

    private func prepare() {
        guard !didPrepare else { return }
        didPrepare = true
        proposeBudget()
        if let initialReceiptJPEG { attachPhoto(initialReceiptJPEG) }
        attachSharedReceipt()
    }

    /// Receipts are Pro. Without it the file waits, in case the user buys it
    /// from this editor.
    private func attachSharedReceipt() {
        guard proAccess.hasPro, !didAttachSharedReceipt, let file = payment?.receipt else { return }
        didAttachSharedReceipt = true
        if file.pathExtension.lowercased() == "pdf" {
            sharedReceiptCopy?.filename = importReceipt(file)
        } else {
            attachPhoto((try? Data(contentsOf: file)).flatMap(UIImage.init(data:))?
                .jpegData(compressionQuality: 0.9))
            sharedReceiptCopy?.filename = receiptFilename
        }
    }

    /// Returns the stored name, also of a file then refused as too large.
    @discardableResult
    private func importReceipt(_ url: URL) -> String? {
        do {
            let filename = try TransactionReceiptService.importFile(from: url)
            createdReceiptFiles.append(filename)
            attachReceipt(filename, data: TransactionReceiptService.syncableData(for: filename))
            return filename
        } catch {
            receiptFailed()
            return nil
        }
    }

    private func proposeBudget() {
        guard transaction == nil, preselectedBudget == nil,
              selectedBudget == nil, selectedType != .income else { return }
        proposedBudget = suggestedBudget ?? LastUsedBudget().budget(in: selectedGroup, from: budgets)
        selectedBudget = proposedBudget
    }

    private var areaCurrencyCode: String {
        effectiveGroup?.currencyRawValue ?? currencyCode
    }

    /// A payment's amount only stands in an area of its currency.
    private func areaCurrencyChanged() {
        guard let payment, let paid = payment.amount.value else { return }
        if payment.fits(currencyCode: areaCurrencyCode) {
            guard amount == nil else { return }
            amount = paid
        } else {
            guard amount == paid else { return }
            amount = nil
        }
        amountRevision += 1
    }

    private func typeChanged() {
        if selectedType == .income {
            guard let proposedBudget, selectedBudget === proposedBudget else { return }
            selectedBudget = nil
            proposalWithdrawn = true
        } else if proposalWithdrawn {
            proposalWithdrawn = false
            // Not after a change of the area.
            if selectedBudget == nil, proposedBudget?.group === selectedGroup {
                selectedBudget = proposedBudget
            }
        }
    }

    // MARK: - Hauptansicht

    var body: some View {
        EditorNavigation {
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
            .background(editorBackground)
            .navigationTitle(
                transaction == nil
                    ? "Neue Buchung"
                    : "Buchung"
            )

            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif

            .sheetToolbar(
                canConfirm: canSave,
                showsCancel: captureClose == nil,
                values: editorValues,
                holdsOpen: payment != nil,
                onConfirm: {
                if moveNeedsConfirmation {
                    confirmingMove = true
                } else {
                    saveTransaction()
                }
            })
            .onAppear(perform: prepare)
            .onDisappear {
                // Not while the camera, a picker or the preview covers it.
                guard !showingReceiptCamera, !showingReceiptImporter,
                      !showingReceiptLibrary, !showingReceiptPreview else { return }
                removeUnusedReceiptFiles(keeping: nil)
            }
            .onChange(of: selectedType) { typeChanged() }
            .onChange(of: proAccess.hasPro) { attachSharedReceipt() }
            .onChange(of: areaCurrencyCode) { areaCurrencyChanged() }
            .saveErrorAlert(message: $saveErrorMessage)
            .alert(
                "Beleg in anderem Bereich anhängen?",
                isPresented: Binding(get: { attachTarget != nil }, set: { if !$0 { attachTarget = nil } }),
                presenting: attachTarget
            ) { booking in
                Button("Anhängen") { attach(to: booking) }
                Button("Abbrechen", role: .cancel) {}
            } message: { booking in
                Text("Wer „\(booking.effectiveGroup?.name ?? "")“ mit dir teilt, sieht dann auch den Beleg.")
            }
            .alert("In anderen Bereich verschieben?", isPresented: $confirmingMove) {
                Button("Verschieben") { saveTransaction() }
                Button("Abbrechen", role: .cancel) {}
            } message: {
                Text("Wer „\(effectiveGroup?.name ?? "")“ mit dir teilt, sieht die Buchung dann samt Notiz und Beleg. Aus „\(leftArea?.name ?? "")“ verschwindet sie.")
            }
            .sheet(isPresented: $showingProUpgrade) {
                ProUpgradeView(feature: String(localized: "Belege an Buchungen"))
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
                            .sheetToolbar(cancelTitle: "Fertig", onCancel: { showingReceiptPreview = false })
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
                    importReceipt(url)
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
        // The library may hand out HEIC or PNG.
        attachPhoto(data.flatMap(UIImage.init(data:))?.jpegData(compressionQuality: 0.9))
    }

    private func attachPhoto(_ jpeg: Data?) {
        guard let jpeg, let photo = try? TransactionReceiptService.importPhoto(jpeg) else {
            receiptFailed()
            return
        }
        createdReceiptFiles.append(photo.filename)
        attachReceipt(photo.filename, data: photo.data)
    }

    /// Removes the files this editor made that no booking refers to, except
    /// the one that is attached right now.
    private func removeUnusedReceiptFiles(keeping kept: String?) {
        var remaining: [String] = []
        for filename in createdReceiptFiles {
            let descriptor = FetchDescriptor<Transaction>(
                predicate: #Predicate { $0.receiptFilename == filename }
            )
            // When in doubt, the file stays.
            guard filename != kept, let count = try? modelContext.fetchCount(descriptor) else {
                remaining.append(filename)
                continue
            }
            if count == 0 {
                TransactionReceiptService.removeFile(named: filename)
            } else {
                remaining.append(filename)
            }
        }
        createdReceiptFiles = remaining
    }

    private func attachReceipt(_ filename: String, data: Data?) {
        // With an account the receipt has to fit on the server.
        if let data, data.count > SyncReceipt.sizeLimit {
            saveErrorMessage = String(localized: "Der Beleg ist zu groß. PDFs dürfen höchstens 2 MB haben.")
            removeUnusedReceiptFiles(keeping: receiptFilename)
            return
        }
        receiptFilename = filename
        receiptData = data
    }

    private func receiptFailed() {
        saveErrorMessage = String(localized: "Der Beleg konnte nicht gespeichert werden.")
    }

    // MARK: - Editor-Inhalt

    private var editorContent: some View {
        ScrollView {
            VStack(
                alignment: .leading,
                spacing: 22
            ) {
                TransactionEditorAmountSection(
                    amount: $amount,
                    selectedType: $selectedType,
                    cardBackground: cardBackground,
                    focusOnAppear: transaction == nil && initialAmount == nil && payment == nil
                )
                .id(amountRevision)
                .environment(\.appCurrencyCode, areaCurrencyCode)
                paymentSection
                if let hint = MissingInput.hint(title: cleanedTitle, amount: normalizedAmount) {
                    Text(hint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, -16)
                }
                TransactionEditorDetailsSection(
                    title: $title,
                    // With a quick amount only the description is missing.
                    focusTitle: transaction == nil && payment == nil && initialAmount != nil,
                    date: $date,
                    selectedBudget: $selectedBudget,
                    showingBudgetMenu: $showingBudgetMenu,
                    footerText: budgetFooterText,
                    cardBackground: cardBackground,
                    areaRow: { areaRow }
                )
                TransactionEditorNoteSection(
                    note: $note,
                    cardBackground: cardBackground
                )
                receiptSection
                if transaction != nil {
                    deleteButton
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 44)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    // MARK: - Hintergrund

    private var editorBackground: some View {
        Color(
            uiColor: .systemGroupedBackground
        )
        .ignoresSafeArea()
    }

    // MARK: - Hilfsansichten

    private var cardBackground: Color {
        Color(
            uiColor:
                .secondarySystemGroupedBackground
        )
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
            .accessibilityLabel("Menü schließen")
            .accessibilityAddTraits(.isButton)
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

    private var editorValues: EditorValues {
        EditorValues([
            title, amount, date, note, selectedType,
            // The proposed budget is no choice of the person.
            selectedBudget === proposedBudget ? nil : selectedBudget?.id.uuidString ?? "-",
            selectedGroup?.id, receiptFilename
        ])
    }

    private var canSave: Bool {
        !cleanedTitle.isEmpty
            && normalizedAmount > 0
    }

    private var budgetFooterText: String {
        [typeFooterText, areaNote].compactMap { $0 }.joined(separator: "\n\n")
    }

    private var typeFooterText: String {
        switch selectedType {
        case .expense:
            return String(localized: "Ausgaben erhöhen den verwendeten Betrag des ausgewählten Budgets.")

        case .refund:
            return String(localized: "Rückerstattungen reduzieren den verwendeten Betrag des ausgewählten Budgets.")

        case .income:
            return String(localized: "Einnahmen beeinflussen das Budget nicht.")
        }
    }

    @ViewBuilder
    private var areaRow: some View {
        if staysInItsArea || areaChoices.count < 2 {
            BudgetGroupContextRow(group: effectiveGroup)
        } else {
            BudgetGroupPickerRow(
                group: effectiveGroup,
                choices: areaChoices,
                blocked: blockedAreas,
                choose: choose
            )
        }
    }

    /// Why the area is fixed or some areas are missing, under the card.
    private var areaNote: String? {
        if staysInItsArea {
            return areaChoices.count > 1
                ? String(localized: "Aus Fixkosten oder einem Sparziel gebucht, deshalb bleibt der Bereich.")
                : nil
        }
        return blockedAreas.isEmpty || areaChoices.count < 2
            ? nil
            : String(localized: "Bereiche mit einer anderen Währung stehen nicht zur Auswahl. Beträge werden nie umgerechnet.")
    }

    /// An existing booking cannot go to an area with another currency.
    private var blockedAreas: Set<UUID> {
        guard let origin = storedTransaction?.effectiveGroup else { return [] }
        return Set(areaChoices.filter { !BudgetGroup.canMove(from: origin, to: $0) }.map(\.id))
    }

    private var receiptSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            TransactionEditorSectionHeader(title: "Beleg · Pro")
            if let url = receiptURL {
                VStack(spacing: 10) {
                    Button {
                        showingReceiptPreview = true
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

                    ShareLink(item: url) {
                        Label("Teilen", systemImage: "square.and.arrow.up")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Divider()
                        .padding(.vertical, 6)

                    Button("Beleg entfernen", role: .destructive) {
                        confirmingReceiptRemoval = true
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .confirmationDialog(
                        "Beleg entfernen?",
                        isPresented: $confirmingReceiptRemoval,
                        titleVisibility: .visible
                    ) {
                        Button("Entfernen", role: .destructive) {
                            receiptFilename = nil
                            receiptData = nil
                        }
                        Button("Abbrechen", role: .cancel) {}
                    } message: {
                        Text("Der Beleg wird beim Speichern von der Buchung gelöst.")
                    }
                }
                .padding(16)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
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
                    receiptRow("Foto oder PDF hinzufügen", symbol: "paperclip")
                }
                .menuOrder(.fixed)
            } else {
                Button {
                    showingProUpgrade = true
                } label: {
                    receiptRow("Foto oder PDF hinzufügen · PRO", symbol: "lock.fill")
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// A row in a card of its own, like the other fields.
    private func receiptRow(_ title: LocalizedStringKey, symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .foregroundStyle(.tint)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .frame(minHeight: 52)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .contentShape(Rectangle())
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

    private var deleteButton: some View {
        Button(role: .destructive) {
            closeKeyboard()
            confirmingDeletion = true
        } label: {
            Label("Buchung löschen", systemImage: "trash")
                .frame(maxWidth: .infinity, minHeight: 52)
                .background(cardBackground)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.red)
        .accessibilityIdentifier("transaction-delete")
        .alert("Buchung löschen?", isPresented: $confirmingDeletion) {
            Button("Löschen", role: .destructive, action: deleteTransaction)
            Button("Abbrechen", role: .cancel) {}
        } message: {
            Text(verbatim: storedTransaction?.deletionMessage ?? "")
        }
    }

    private func deleteTransaction() {
        guard let transaction = storedTransaction else { return }
        let repository = SwiftDataTransactionRepository(modelContext: modelContext)
        do {
            bookingUndo?.offer(try repository.delete(transaction))
            close()
        } catch TransactionRepositoryError.linkedContributionsUnavailable(let error) {
            AppLogger.persistence.error("Zugehöriger Sparbeitrag konnte nicht geladen werden: \(error)")
            saveErrorMessage = String(localized: "Der zugehörige Sparbeitrag konnte nicht geladen werden. Die Buchung wurde nicht gelöscht.")
        } catch {
            AppLogger.persistence.error("Buchung konnte nicht gelöscht werden: \(error)")
            saveErrorMessage = String(localized: "Die Buchung konnte nicht gelöscht werden.")
        }
    }

    /// What a payment or a shared receipt left open, and whether it is booked already.
    @ViewBuilder
    private var paymentSection: some View {
        if let notice = payment?.amountNotice(for: areaCurrencyCode) {
            paymentNotice(notice)
                .accessibilityIdentifier("payment-amount-notice")
        }
        if payment?.dateRecognized == false {
            paymentNotice(String(localized: "Auf dem Beleg wurde kein Datum erkannt. Eingetragen ist heute."))
        }
        if payment?.receipt != nil {
            if !proAccess.hasPro {
                paymentNotice(String(localized: "Der geteilte Beleg wird nur mit Pro angehängt."))
            }
            if let amount = normalizedAmountIfEntered {
                MatchingBookingsCard(
                    amount: amount,
                    date: date,
                    currencyCode: areaCurrencyCode,
                    attach: proAccess.hasPro && receiptFilename != nil ? { booking in
                        // Others may see that area, as when a booking moves there.
                        if booking.effectiveGroup === effectiveGroup {
                            attach(to: booking)
                        } else {
                            attachTarget = booking
                        }
                    } : nil,
                    cardBackground: cardBackground
                )
            }
        }
    }

    private func paymentNotice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.footnote)
            .foregroundStyle(.orange)
    }

    private var normalizedAmountIfEntered: Decimal? {
        amount == nil || normalizedAmount <= 0 ? nil : normalizedAmount
    }

    /// Puts the shared receipt on a booking that is already there, instead of
    /// booking the purchase a second time.
    private func attach(to existing: Transaction) {
        guard let receiptFilename else { return }
        let repository = SwiftDataTransactionRepository(modelContext: modelContext)
        do {
            try repository.attachReceipt(receiptFilename, data: receiptData, to: existing)
            close()
        } catch {
            AppLogger.persistence.error("Beleg konnte nicht angehängt werden: \(error)")
            saveErrorMessage = String(localized: "Der Beleg konnte nicht gespeichert werden.")
        }
    }

    // MARK: - Speichern

    /// In the capture sheet the whole sheet closes, not only the pushed page.
    private func close() {
        if let captureClose { captureClose.action() } else { dismiss() }
    }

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
                if selectedType != .income {
                    LastUsedBudget().remember(selectedBudget, in: effectiveGroup)
                }
            }
            close()
        } catch TransactionRepositoryError.roundUpFailed {
            saveErrorMessage = String(localized: "Die Buchung konnte nicht aufgerundet werden.")
        } catch let error as AreaMoveError {
            saveErrorMessage = error.localizedDescription
        } catch {
            AppLogger.persistence.error(
                "Buchung konnte nicht gespeichert werden: \(error)"
            )
            saveErrorMessage = String(localized: "Die Buchung konnte nicht gespeichert werden.")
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
