import Charts
import SwiftData
import SwiftUI

/// The statistics of a month.
struct AnalyticsPage: View {
    @Binding var selectedDate: Date
    let selectedGroup: BudgetGroup?
    var selectedDay: Date? = nil
    let accent: Color

    @Environment(ProAccessManager.self) private var proAccess
    @Environment(\.appCurrencyCode) private var currencyCode
    @Environment(\.dynamicTypeSize) private var typeSize

    @Query(sort: [SortDescriptor<Transaction>(\.date)])
    private var transactions: [Transaction]

    @State private var exportURL: URL?
    @State private var errorMessage: String?
    @State private var showingMonthPicker = false

    private var areaTransactions: [Transaction] {
        transactions.filter {
            AreaScope.contains($0.effectiveGroup, selected: selectedGroup, currencyCode: currencyCode)
        }
    }

    var body: some View {
        Group {
            if proAccess.hasPro {
                content
            } else {
                ProTeaser(
                    title: "Dein Monat in Zahlen",
                    message: "Wohin dein Geld geht, was übrig bleibt und wie sich Budgets entwickeln.",
                    feature: String(localized: "Statistiken und Monatsberichte")
                ) {
                    content
                }
            }
        }
        .background(DesignColor.page.ignoresSafeArea())
        .navigationTitle("Statistik")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .tint(accent)
        .sheet(isPresented: $showingMonthPicker) {
            MonthPickerSheet(selectedDate: $selectedDate)
        }
        .sheet(item: Binding(
            get: { exportURL.map(AnalyticsExportFile.init) },
            set: { exportURL = $0?.url }
        )) { file in
            NavigationStack {
                ShareLink(item: file.url) {
                    Label("Bericht teilen", systemImage: "square.and.arrow.up")
                        .padding()
                }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Fertig") { exportURL = nil }
                    }
                }
            }
            .presentationDetents([.height(180)])
        }
        .alert("Bericht nicht möglich", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK") { errorMessage = nil }
        } message: {
            Text(errorMessage ?? String(localized: "Der Bericht konnte nicht erstellt werden."))
        }
    }

    private var content: some View {
        let area = areaTransactions
        let month = area.filter { $0.date.isInSameMonth(as: selectedDate) }
        let summary = AnalyticsSummary(transactions: month)
        let roundedUp = RoundUpSavings(transactions: transactions, month: selectedDate, group: selectedGroup)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Inside the scroll view: a second bar under the title would
                // crash on iOS 27.
                MonthStrip(
                    selectedDate: $selectedDate,
                    accent: accent,
                    pickMonth: { showingMonthPicker = true }
                )

                if let selectedDay {
                    WholeMonthHint(subject: .statistics, day: selectedDay)
                }

                figures(summary, count: month.count, roundedUp: roundedUp)

                Text(footnote(hasRoundedUp: roundedUp.hasRoundedUp))
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)

                historyCard(AnalyticsMonth.history(transactions: area, endingAt: selectedDate))

                if !summary.categories.isEmpty {
                    DesignCard {
                        VStack(alignment: .leading, spacing: 14) {
                            Text("Ausgaben nach Budget").font(.headline)
                                .accessibilityAddTraits(.isHeader)
                            SpendingDonut(
                                slices: summary.categories.map {
                                    OverviewBudgetSpending(
                                        id: $0.id?.uuidString ?? "none",
                                        name: $0.name,
                                        amount: $0.amount,
                                        color: $0.colorHex.map { Color(hexString: $0) } ?? .gray,
                                        symbol: $0.iconName ?? "questionmark"
                                    )
                                },
                                currencyCode: currencyCode,
                                showsShare: true
                            )
                        }
                    }
                }

                Button {
                    exportReport(month)
                } label: {
                    Label("Monatsbericht als PDF teilen", systemImage: "doc.richtext")
                        .frame(maxWidth: .infinity)
                }
                .controlSize(.large)
                .designButtonStyle()
            }
            .designContentWidth()
            .padding(16)
        }
    }

    private func figures(_ summary: AnalyticsSummary, count: Int, roundedUp: RoundUpSavings) -> some View {
        let columns = typeSize.isAccessibilitySize
            ? [GridItem(.flexible())]
            : [GridItem(.flexible(), spacing: 12, alignment: .top), GridItem(.flexible(), alignment: .top)]
        let leftOverColor: Color = summary.leftOver > 0
            ? DesignColor.income
            : summary.leftOver < 0 ? DesignColor.over : .primary

        return LazyVGrid(columns: columns, spacing: 12) {
            metric("Ausgaben", money(summary.spent))
            metric("Einnahmen", money(summary.income), color: DesignColor.income)
            metric("Übrig geblieben", money(summary.leftOver), color: leftOverColor)
            metric("Buchungen", Text(count, format: .number))
            metric("Rückerstattungen", money(summary.refunds), color: DesignColor.refund)
            if roundedUp.hasRoundedUp {
                metric(
                    "Aufgerundet",
                    money(roundedUp.month),
                    detail: String(localized: "Seit Beginn: \(roundedUp.total.formatted(.currency(code: currencyCode)))")
                )
            }
        }
    }

    private func money(_ value: Decimal) -> Text {
        Text(value, format: .currency(code: currencyCode))
    }

    private func metric(
        _ title: LocalizedStringKey,
        _ value: Text,
        color: Color = .primary,
        detail: String? = nil
    ) -> some View {
        DesignCard(padding: 14) {
            VStack(alignment: .leading, spacing: 2) {
                StatValue(title: Text(title), value: value, color: color)
                if let detail {
                    Text(detail).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func historyCard(_ months: [AnalyticsMonth]) -> some View {
        let income = String(localized: "Einnahmen")
        let spent = String(localized: "Ausgaben")

        return DesignCard {
            VStack(alignment: .leading, spacing: 14) {
                Text("Einnahmen und Ausgaben").font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Chart(months) { month in
                    ForEach([(income, month.income), (spent, month.spent)], id: \.0) { series, amount in
                        BarMark(
                            x: .value("Monat", month.month, unit: .month),
                            y: .value("Betrag", amount.asDouble)
                        )
                        .cornerRadius(3)
                        .position(by: .value("Art", series))
                        .foregroundStyle(by: .value("Art", series))
                        .accessibilityLabel(Text(verbatim: "\(series), \(month.month.formatted(.dateTime.month(.wide).year()))"))
                        .accessibilityValue(amount.formatted(.currency(code: currencyCode)))
                    }
                }
                .chartForegroundStyleScale([income: DesignColor.income, spent: Color.gray])
                .chartXAxis {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisGridLine(stroke: .monthDivider)
                        AxisValueLabel(format: .dateTime.month(.abbreviated), centered: true)
                    }
                }
                .amountYAxis()
                .frame(height: 220)
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
    }

    private func footnote(hasRoundedUp: Bool) -> String {
        let base = String(localized: "Ausgaben wie in der Übersicht: nach Abzug von Rückerstattungen und Anteilen aus Sparzielen, Fixkosten nur, wo das Budget sie anrechnet.")
        guard hasRoundedUp else { return base }
        return base + " " + String(localized: "Aufgerundet: Summe der Rundungsdifferenzen deiner Buchungen, nicht der Stand der Rücklage.")
    }

    private func exportReport(_ month: [Transaction]) {
        do {
            exportURL = try TransactionExportService.write(
                transactions: month,
                month: selectedDate,
                currencyCode: currencyCode,
                format: .pdf
            )
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct AnalyticsExportFile: Identifiable {
    let url: URL
    var id: URL { url }
}
