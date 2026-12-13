import PhotosUI
import SwiftData
import SwiftUI
import UIKit

/// Everything new starts here. A tile slides the editor in within the sheet;
/// saving it closes the whole sheet.
struct CaptureSheet: View {
    let group: BudgetGroup?
    let currencyCode: String
    let accent: Color
    /// The chosen day of the day view; new bookings get it.
    var day: Date?

    @Query(
        filter: #Predicate<Budget> { !$0.isArchived },
        sort: [
            SortDescriptor<Budget>(\.sortOrder),
            SortDescriptor<Budget>(\.createdAt)
        ]
    )
    private var budgets: [Budget]

    @State private var choice: CaptureChoice?
    /// Set by a quick amount.
    @State private var quickAmount: Decimal?
    /// Set by a scanned receipt.
    @State private var receiptJPEG: Data?
    @State private var showingCamera = false
    @State private var showingLibrary = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var showingProUpgrade = false
    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.dismiss) private var dismiss

    private var areaBudgets: [Budget] {
        guard let group else { return budgets }
        return budgets.filter { $0.group === group }
    }

    var body: some View {
        tiles
    }

    private func openScanned() {
        if receiptJPEG != nil { choice = .expense }
    }

    private func scan() {
        guard proAccess.hasPro else {
            showingProUpgrade = true
            return
        }
        if ReceiptCameraView.isAvailable {
            showingCamera = true
        } else {
            showingLibrary = true
        }
    }

    private var tiles: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let group {
                        Label("in \(group.name) · \(currencyCode)", systemImage: group.iconName)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                    }
                    if let day {
                        Label("Buchungen am \(DayText.title(day))", systemImage: "calendar")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(), spacing: 12),
                            count: typeSize.isAccessibilitySize ? 1 : 2
                        ),
                        spacing: 12
                    ) {
                        ForEach(CaptureChoice.allCases) { tile($0) }
                    }
                    quickAmounts
                    scanCard
                }
                .padding()
                .designContentWidth()
            }
            .background(DesignColor.page)
            .navigationTitle("Erfassen")
            .navigationBarTitleDisplayMode(.inline)
            .sheetToolbar()
            .navigationDestination(item: $choice) { choice in
                editor(for: choice)
                    .environment(\.captureClose, CaptureClose { dismiss() })
            }
        }
        // Back on the tiles, the next one starts empty again.
        .onChange(of: choice) { _, choice in
            guard choice == nil else { return }
            quickAmount = nil
            receiptJPEG = nil
        }
        .fullScreenCover(isPresented: $showingCamera, onDismiss: openScanned) {
            ReceiptCameraView { image in
                receiptJPEG = image.jpegData(compressionQuality: 0.9)
            }
            .ignoresSafeArea()
        }
        .photosPicker(isPresented: $showingLibrary, selection: $pickedPhoto, matching: .images)
        .onChange(of: pickedPhoto) { _, item in
            guard let item else { return }
            pickedPhoto = nil
            Task {
                let data = try? await item.loadTransferable(type: Data.self)
                // The library may hand out HEIC or PNG.
                receiptJPEG = data.flatMap(UIImage.init(data:))?.jpegData(compressionQuality: 0.9)
                openScanned()
            }
        }
        .sheet(isPresented: $showingProUpgrade) {
            ProUpgradeView(feature: String(localized: "Belege an Buchungen"))
        }
    }

    private func tile(_ choice: CaptureChoice) -> some View {
        Button {
            self.choice = choice
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                IconTile(symbol: choice.symbol, color: choice.color ?? accent, size: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.title).font(.headline)
                    Text(choice.subtitle).font(.caption).foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(DesignColor.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("capture-\(choice.rawValue)")
    }

    private var quickAmounts: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionTitle(title: Text("Schnell erfassen"))
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(), spacing: 8),
                    count: typeSize.isAccessibilitySize ? 2 : 4
                ),
                spacing: 8
            ) {
                ForEach(CaptureQuickAmount.values, id: \.self) { value in
                    Button {
                        quickAmount = Decimal(value)
                        choice = .expense
                    } label: {
                        Text(CaptureQuickAmount.title(value, currencyCode: currencyCode))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .padding(.horizontal, 6)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(DesignColor.card, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Ausgabe über \(CaptureQuickAmount.title(value, currencyCode: currencyCode))"))
                    .accessibilityIdentifier("capture-amount-\(value)")
                }
            }
        }
    }

    private var scanCard: some View {
        Button(action: scan) {
            DesignCard(padding: 14) {
                HStack(spacing: 12) {
                    IconTile(symbol: "doc.viewfinder", color: .gray, size: 38)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Beleg scannen").font(.headline)
                        Text("Foto an eine Buchung hängen")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    if !proAccess.hasPro {
                        StatusBadge(text: Text(verbatim: "PRO"), color: accent)
                    }
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("capture-scan")
    }

    @ViewBuilder
    private func editor(for choice: CaptureChoice) -> some View {
        switch choice {
        case .expense, .income:
            TransactionEditorView(
                initialDate: day.map { DayBudget.bookingDate(on: $0) } ?? .now,
                initialType: choice == .income ? .income : .expense,
                initialAmount: quickAmount,
                initialReceiptJPEG: receiptJPEG,
                group: group
            )
        case .budget:
            BudgetEditorView(group: group)
        case .fixedCost:
            FixedCostEditorView(fixedCost: nil, budgets: areaBudgets, group: group)
        case .savingsGoal:
            SavingsGoalEditorView(goal: nil, budgets: areaBudgets, type: .goal, group: group)
        case .reserve:
            FreeReserveEditorView(reserve: nil, budgets: areaBudgets, group: group)
        }
    }
}

/// Closes the capture sheet. All values count as equal, so that setting it
/// again does not redraw the editor.
struct CaptureClose: Equatable {
    let action: () -> Void

    static func == (lhs: CaptureClose, rhs: CaptureClose) -> Bool { true }
}

extension EnvironmentValues {
    /// Set for an editor pushed inside the capture sheet.
    @Entry var captureClose: CaptureClose?
}

/// An editor brings its own navigation, unless it is pushed into one.
struct EditorNavigation<Content: View>: View {
    @Environment(\.captureClose) private var captureClose
    @ViewBuilder var content: Content

    var body: some View {
        if captureClose == nil {
            NavigationStack { content }
        } else {
            content
        }
    }
}

/// Amounts offered for a quick expense, in the area's currency.
enum CaptureQuickAmount {
    static let values: [Int] = [5, 10, 20, 50]

    static func title(_ value: Int, currencyCode: String, locale: Locale = .autoupdatingCurrent) -> String {
        Decimal(value).formatted(.currency(code: currencyCode).precision(.fractionLength(0)).locale(locale))
    }
}

enum CaptureChoice: String, CaseIterable, Identifiable {
    case expense
    case income
    case budget
    case fixedCost
    case savingsGoal
    case reserve

    var id: Self { self }

    var title: LocalizedStringResource {
        switch self {
        case .expense: "Ausgabe"
        case .income: "Einnahme"
        case .budget: "Budget"
        case .fixedCost: "Fixkosten / Rate"
        case .savingsGoal: "Sparziel"
        case .reserve: "Freie Rücklage"
        }
    }

    var subtitle: LocalizedStringResource {
        switch self {
        case .expense: "Was du bezahlt hast"
        case .income: "Gehalt, Geschenk"
        case .budget: "Limit je Monat"
        case .fixedCost: "Regelmäßig"
        case .savingsGoal: "Mit Zielbetrag"
        case .reserve: "Ohne Ziel"
        }
    }

    var symbol: String {
        switch self {
        case .expense: "arrow.up.right"
        case .income: "arrow.down.left"
        case .budget: "chart.pie.fill"
        case .fixedCost: "calendar.badge.clock"
        case .savingsGoal: "target"
        case .reserve: "tray.full.fill"
        }
    }

    /// Nil means the accent colour.
    var color: Color? {
        switch self {
        case .expense: .gray
        case .income: DesignColor.income
        case .budget: nil
        case .fixedCost: DesignColor.fixedCost
        case .savingsGoal, .reserve: DesignColor.saving
        }
    }
}
