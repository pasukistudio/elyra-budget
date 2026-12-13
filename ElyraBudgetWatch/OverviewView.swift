import SwiftUI
import WatchKit

/// Zwei Seiten, mit der Krone zu blättern: die Übersicht mit Ring und die
/// Budgets als Karten. Darüber liegen Erfassen und Bereichswahl als Blatt.
struct OverviewView: View {
    let snapshot: WatchSnapshot
    @Environment(WatchStore.self) private var store
    @State private var page = 0
    @State private var capturing = false
    @State private var choosingArea = false

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                summary.tag(0)
                BudgetsPage(snapshot: snapshot).tag(1)
            }
            .tabViewStyle(.verticalPage)
        }
        .sheet(isPresented: $capturing) {
            ExpenseEntryView(snapshot: snapshot) { capturing = false }
        }
        .sheet(isPresented: $choosingArea) {
            AreaPickerView(snapshot: snapshot) { choosingArea = false }
        }
        .onAppear(perform: openRequestedCapture)
        .onChange(of: store.wantsCapture) { openRequestedCapture() }
    }

    /// Die Komplikation „Ausgabe“ führt direkt zur Betragseingabe.
    private func openRequestedCapture() {
        guard store.wantsCapture else { return }
        store.wantsCapture = false
        choosingArea = false
        page = 0
        capturing = true
    }

    private var compact: Bool { WKInterfaceDevice.current().screenBounds.height < 215 }

    /// Der Knopf „Ausgabe“ steht fest am unteren Rand, auch auf kleinen Uhren.
    private var summary: some View {
        VStack(spacing: 2) {
            TimelineView(.everyMinute) { context in
                SummaryPage(snapshot: snapshot, now: context.date)
            }
            Button {
                capturing = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                    Text("Ausgabe")
                }
                .font(.headline)
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 20)
                .frame(minHeight: compact ? 30 : 36)
                .background(Color.accentColor, in: Capsule())
            }
            .buttonStyle(.plain)
            .handGestureShortcut(.primaryAction, isEnabled: page == 0 && !capturing && !choosingArea)
        }
        .padding(.top, compact ? -6 : -4)
        .padding(.bottom, compact ? 4 : 8)
        .ignoresSafeArea(.container, edges: .bottom)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { areaChip }
        }
    }

    @ViewBuilder
    private var areaChip: some View {
        if let name = snapshot.areaName {
            if snapshot.areas.count > 1 {
                Button {
                    choosingArea = true
                } label: {
                    chip(name, choosable: true)
                }
                .accessibilityLabel("Bereich \(name)")
                .accessibilityHint("Bereich wählen")
            } else {
                chip(name, choosable: false)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Bereich \(name)")
            }
        }
    }

    /// Die Währung nur, wenn neben dem Namen noch Platz ist.
    private func chip(_ name: String, choosable: Bool) -> some View {
        ViewThatFits(in: .horizontal) {
            if snapshot.areas.count > 1 {
                chipLabel(name, code: snapshot.currencyCode, choosable: choosable)
            }
            chipLabel(name, code: nil, choosable: choosable)
            chipLabel(name, code: nil, choosable: choosable)
                .frame(maxWidth: chipWidth)
        }
        .frame(maxWidth: chipWidth, alignment: .leading)
    }

    private var chipWidth: CGFloat {
        WKInterfaceDevice.current().screenBounds.width * 0.55
    }

    private func chipLabel(_ name: String, code: String?, choosable: Bool) -> some View {
        HStack(spacing: 3) {
            Text(verbatim: name).lineLimit(1)
            if let code {
                Text(verbatim: code)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
            }
            if choosable {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
        }
        .font(.system(size: 12, weight: .semibold))
        .padding(.horizontal, choosable ? 2 : 8)
        .padding(.vertical, choosable ? 0 : 5)
        .background(choosable ? .clear : Color(white: 0.14), in: Capsule())
    }
}

/// Die Statuskarte des iPhones als Ring: Ring = verbraucht, Zahl = Rest.
private struct SummaryPage: View {
    let snapshot: WatchSnapshot
    let now: Date
    @Environment(WatchStore.self) private var store

    private var outdated: Bool { snapshot.isOutdated(now: now) }

    private var screen: CGRect { WKInterfaceDevice.current().screenBounds }
    private var hasNotice: Bool { outdated || !store.queue.rejectedEntries.isEmpty }

    /// Ohne Hinweise füllt der Ring den Platz zwischen Kopf und Knopf. Mit
    /// Hinweis wird die Seite scrollbar.
    var body: some View {
        if hasNotice {
            ScrollView {
                VStack(spacing: 4) {
                    // Hinweise zuerst, der Ring folgt darunter.
                    ForEach(store.queue.rejectedEntries) { entry in
                        RejectedNotice(entry: entry)
                    }
                    if outdated {
                        OutdatedBanner(snapshot: snapshot, now: now)
                    }
                    ring(side: screen.width * (screen.height < 215 ? 0.45 : 0.52))
                        .opacity(outdated ? 0.45 : 1)
                    if !outdated { figures }
                }
                .frame(maxWidth: .infinity)
            }
        } else {
            VStack(spacing: 2) {
                if let age = staleAge {
                    Text("Aktualisiert \(age)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                GeometryReader { space in
                    ring(side: max(min(space.size.width, space.size.height, screen.width * 0.62), 50))
                        .frame(width: space.size.width, height: space.size.height)
                }
                figures
            }
        }
    }

    @ViewBuilder
    private var figures: some View {
        statusLine
        if let perDay = snapshot.perRemainingDay(today: now) {
            Text("\(WatchText.money(perDay, snapshot.currencyCode)) je Resttag")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
    }

    /// „vor 3 Std.“, erst wenn der Stand älter als eine Stunde ist.
    private var staleAge: String? {
        guard now.timeIntervalSince(snapshot.generatedAt) > 3600 else { return nil }
        return snapshot.generatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated))
    }

    private var hasLimit: Bool { snapshot.limit > 0 }

    private var ringAmount: String {
        WatchText.money(hasLimit ? snapshot.remaining : snapshot.spent, snapshot.currencyCode)
    }

    private var ringCaption: String {
        if outdated { return WatchText.month(of: snapshot.monthReference) }
        if !hasLimit { return String(localized: "ausgegeben") }
        return snapshot.remaining < 0
            ? String(localized: "drüber") : String(localized: "noch verfügbar")
    }

    /// Für den kleinen Ring, wo „noch verfügbar“ nicht hineinpasst.
    private var shortRingCaption: String {
        ringCaption == String(localized: "noch verfügbar") ? String(localized: "verfügbar") : ringCaption
    }

    private func ring(side: CGFloat) -> some View {
        let color = snapshot.status.color
        let line: CGFloat = side < 90 ? 7 : 9
        return ZStack {
            Circle().stroke(color.opacity(0.22), lineWidth: line)
            if hasLimit {
                Circle()
                    .trim(from: 0, to: min(max(snapshot.usedShare, 0), 1))
                    .stroke(color, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            VStack(spacing: 0) {
                Text(ringAmount)
                    .font(.system(size: side * 0.18, weight: .bold).monospacedDigit())
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                ViewThatFits(in: .horizontal) {
                    Text(ringCaption)
                    Text(shortRingCaption).minimumScaleFactor(0.7)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            }
            .padding(.horizontal, line)
        }
        .frame(width: side - line, height: side - line)
        .padding(line / 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: "\(ringCaption) \(ringAmount)"))
    }

    private var statusLine: some View {
        let percent = snapshot.usedShare.formatted(.percent.precision(.fractionLength(0)))
        return HStack(spacing: 4) {
            Image(systemName: snapshot.status.symbol)
            Text(verbatim: hasLimit ? "\(snapshot.status.title) · \(percent)" : snapshot.status.title)
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(snapshot.status.color)
        .lineLimit(1)
        .minimumScaleFactor(0.6)
        .accessibilityElement(children: .combine)
    }
}

/// Der Stand stammt aus einem früheren Monat.
private struct OutdatedBanner: View {
    let snapshot: WatchSnapshot
    let now: Date

    var body: some View {
        Text("Stand vom \(WatchText.day(of: snapshot.generatedAt)) · Für \(WatchText.month(of: now)) einmal die App am iPhone öffnen.")
            .font(.system(size: WatchText.noticeSize, weight: .semibold))
            .foregroundStyle(.orange)
            .card(.orange.opacity(0.18))
    }
}

/// Bleibt, bis sie weggetippt wird.
private struct RejectedNotice: View {
    let entry: WatchExpenseQueue.Entry
    @Environment(WatchStore.self) private var store

    private var text: String {
        let amount = WatchText.money(entry.request.amount, entry.currencyCode ?? "EUR")
        guard let budget = entry.budgetName else {
            return String(localized: "\(amount) konnte am iPhone nicht gebucht werden.")
        }
        return String(localized: "\(amount) für \(budget) konnte am iPhone nicht gebucht werden.")
    }

    var body: some View {
        Button {
            store.dismissRejected(entry.id)
        } label: {
            HStack(alignment: .top, spacing: 6) {
                Text(verbatim: text)
                    .font(.system(size: WatchText.noticeSize, weight: .semibold))
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .card(.red.opacity(0.18))
        }
        .buttonStyle(.plain)
        .accessibilityHint("Ausblenden")
    }
}

/// Die Budgets als Karten, die knappsten zuerst.
private struct BudgetsPage: View {
    let snapshot: WatchSnapshot
    @Environment(WatchStore.self) private var store

    private var outdated: Bool { snapshot.isOutdated(now: Date()) }

    private var waiting: [WatchExpenseRequest] {
        snapshot.waiting(store.queue.pending).filter { $0.areaID == snapshot.areaID }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                if outdated {
                    OutdatedBanner(snapshot: snapshot, now: Date())
                } else {
                    ForEach(waiting) { request in
                        waitingCard(request)
                    }
                }
                if snapshot.budgets.isEmpty {
                    Text("Keine Budgets in diesem Bereich.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.top, 8)
                }
                ForEach(snapshot.tightestBudgets) { line in
                    BudgetCard(line: line, currencyCode: snapshot.currencyCode)
                        .opacity(outdated ? 0.45 : 1)
                }
                TimelineView(.everyMinute) { _ in
                    Text("Aktualisiert \(snapshot.generatedAt.formatted(.relative(presentation: .numeric, unitsStyle: .abbreviated)))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
        }
        .navigationTitle("Budgets")
    }

    private func waitingCard(_ request: WatchExpenseRequest) -> some View {
        let name = snapshot.budgets.first { $0.id == request.budgetID }?.name
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                IconTile(symbol: "clock", color: Color(white: 0.25))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: WatchText.money(request.amount, snapshot.currencyCode))
                        .font(.footnote.weight(.semibold))
                    Text(verbatim: name ?? String(localized: "Ohne Budget"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Text("Wartet auf das iPhone · schon abgezogen")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .card(.indigo.opacity(0.22))
        .accessibilityElement(children: .combine)
    }
}

private struct BudgetCard: View {
    let line: WatchSnapshot.BudgetLine
    let currencyCode: String

    private var standing: String {
        WatchText.standing(
            limit: line.limit, spent: line.spent, remaining: line.remaining, currencyCode: currencyCode
        )
    }

    private var standingColor: Color {
        guard line.limit > 0 else { return .secondary }
        switch line.status {
        case .orange: return .orange
        case .warning, .exhausted, .exceeded: return .red
        default: return line.remaining < 0 ? .red : .primary
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                IconTile(symbol: line.iconName, color: Color(watchHex: line.colorHex))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: line.name)
                        .font(.footnote.weight(.semibold))
                        .lineLimit(1)
                    Text(verbatim: standing)
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(standingColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            if line.limit > 0 {
                UsageBar(
                    share: line.spent.asDouble / line.limit.asDouble,
                    color: line.status?.color ?? (line.remaining < 0 ? .red : .green)
                )
            } else {
                Text("Kein Limit")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .card()
        .accessibilityElement(children: .combine)
    }
}
