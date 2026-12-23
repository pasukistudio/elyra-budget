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
    @State private var showingNotices = false

    var body: some View {
        NavigationStack {
            TabView(selection: $page) {
                summary.tag(0)
                BudgetsPage(snapshot: snapshot) { showingNotices = true }.tag(1)
            }
            .tabViewStyle(.verticalPage)
        }
        .sheet(isPresented: $capturing) {
            ExpenseEntryView(snapshot: snapshot) { capturing = false }
        }
        .sheet(isPresented: $choosingArea) {
            AreaPickerView(snapshot: snapshot) { choosingArea = false }
        }
        .sheet(isPresented: $showingNotices) {
            NoticesView(snapshot: snapshot) { showingNotices = false }
        }
        .onAppear(perform: openRequestedCapture)
        .onChange(of: store.wantsCapture) { openRequestedCapture() }
    }

    /// Die Komplikation „Ausgabe“ führt direkt zur Betragseingabe.
    private func openRequestedCapture() {
        guard store.wantsCapture else { return }
        store.wantsCapture = false
        choosingArea = false
        showingNotices = false
        page = 0
        capturing = true
    }

    private var compact: Bool { WatchLayout.isCompact }

    /// Der Knopf „Ausgabe“ steht fest am unteren Rand, auch auf kleinen Uhren.
    private var summary: some View {
        VStack(spacing: 2) {
            TimelineView(.everyMinute) { context in
                SummaryPage(snapshot: snapshot, now: context.date) { showingNotices = true }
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
            .handGestureShortcut(.primaryAction, isEnabled: page == 0 && !capturing && !choosingArea && !showingNotices)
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

    let showNotices: () -> Void

    private var outdated: Bool { snapshot.isOutdated(now: now) }

    private var screen: CGRect { WKInterfaceDevice.current().screenBounds }
    /// Hinweise stehen als eine Zeile über dem Ring, der sich den Rest des
    /// Platzes teilt: der Betrag bleibt immer ganz sichtbar.
    var body: some View {
        let notice = Notice(queue: store.queue, snapshot: snapshot, now: now)
        VStack(spacing: 2) {
            if let notice {
                NoticeLine(notice: notice, action: showNotices)
            } else if let age = staleAge {
                Text("Aktualisiert \(age)")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            GeometryReader { space in
                ring(side: max(min(space.size.width, space.size.height, screen.width * 0.62), 50))
                    .opacity(outdated ? 0.45 : 1)
                    .frame(width: space.size.width, height: space.size.height)
            }
            if !outdated { figures(withPerDay: notice == nil) }
        }
    }

    @ViewBuilder
    private func figures(withPerDay: Bool) -> some View {
        statusLine
        if withPerDay, let perDay = snapshot.perRemainingDay(today: now) {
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

/// Was die Übersicht in einer Zeile meldet; die Einzelheiten stehen im Blatt.
struct Notice {
    let text: String
    let color: Color

    init?(queue: WatchExpenseQueue, snapshot: WatchSnapshot, now: Date) {
        let rejected = queue.rejectedEntries
        let undelivered = queue.undelivered(now: now)
        // Ohne Pro hat der Stand keine Zahlen, die veralten könnten.
        let outdated = snapshot.hasPro && snapshot.isOutdated(now: now)
        let count = rejected.count + undelivered.count + (outdated ? 1 : 0)
        guard count > 0 else { return nil }
        color = rejected.isEmpty ? .orange : .red
        if count > 1 {
            text = String(localized: "\(count) Hinweise")
        } else if let entry = rejected.first {
            text = String(localized: "\(entry.amountText) nicht gebucht")
        } else if let entry = undelivered.first {
            text = String(localized: "\(entry.amountText) nicht zugestellt")
        } else {
            text = String(localized: "Stand vom \(WatchText.day(of: snapshot.generatedAt))")
        }
    }
}

private extension WatchExpenseQueue.Entry {
    var amountText: String { WatchText.money(request.amount, currencyCode ?? "EUR") }
}

struct NoticeLine: View {
    let notice: Notice
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: "exclamationmark.circle.fill")
                Text(verbatim: notice.text)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
            }
            .font(.system(size: WatchText.noticeSize, weight: .semibold))
            .foregroundStyle(notice.color)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(notice.color.opacity(0.18), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
    }
}

/// Alle Hinweise in voller Länge, mit dem, was man tun kann.
struct NoticesView: View {
    let snapshot: WatchSnapshot
    let onDone: () -> Void
    @Environment(WatchStore.self) private var store

    var body: some View {
        NavigationStack {
            TimelineView(.everyMinute) { context in
                ScrollView {
                    VStack(spacing: 6) {
                        ForEach(store.queue.undelivered(now: context.date)) { entry in
                            UndeliveredNotice(entry: entry)
                        }
                        ForEach(store.queue.rejectedEntries) { entry in
                            RejectedNotice(entry: entry)
                        }
                        if snapshot.hasPro, snapshot.isOutdated(now: context.date) {
                            OutdatedBanner(snapshot: snapshot, now: context.date)
                        }
                    }
                }
                // Nichts mehr zu melden: zurück zur Übersicht.
                .onChange(of: Notice(queue: store.queue, snapshot: snapshot, now: context.date) == nil) { _, empty in
                    if empty { onDone() }
                }
            }
            .navigationTitle("Hinweise")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

/// Seit Tagen ohne Antwort vom iPhone.
private struct UndeliveredNotice: View {
    let entry: WatchExpenseQueue.Entry
    @Environment(WatchStore.self) private var store

    private var text: String {
        guard let budget = entry.budgetName else {
            return String(localized: "\(entry.amountText) wurde nicht zugestellt.")
        }
        return String(localized: "\(entry.amountText) für \(budget) wurde nicht zugestellt.")
    }

    var body: some View {
        VStack(spacing: 5) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: text)
                    .font(.system(size: WatchText.noticeSize, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Keine Antwort vom iPhone. Prüfe dort, ob die Ausgabe schon gebucht ist.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .card(.orange.opacity(0.18))
            Button("Erneut senden") { store.resend(entry.id) }
            Button("Verwerfen", role: .destructive) { store.discard(entry.id) }
        }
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
    let showNotices: () -> Void
    @Environment(WatchStore.self) private var store

    private var outdated: Bool { snapshot.isOutdated(now: Date()) }

    /// Ohne die schon gebuchten, deren Stand noch fehlt.
    private var waiting: [WatchExpenseRequest] {
        snapshot.waiting(store.queue.entries.map(\.request)).filter { $0.areaID == snapshot.areaID }
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 5) {
                if outdated {
                    OutdatedBanner(snapshot: snapshot, now: Date())
                } else {
                    TimelineView(.everyMinute) { context in
                        let undelivered = Set(store.queue.undelivered(now: context.date).map(\.id))
                        VStack(spacing: 5) {
                            ForEach(waiting) { request in
                                if undelivered.contains(request.id) {
                                    Button(action: showNotices) {
                                        waitingCard(request, undelivered: true)
                                    }
                                    .buttonStyle(.plain)
                                } else {
                                    waitingCard(request, undelivered: false)
                                }
                            }
                        }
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

    private func waitingCard(_ request: WatchExpenseRequest, undelivered: Bool) -> some View {
        let name = snapshot.budgets.first { $0.id == request.budgetID }?.name
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 7) {
                IconTile(symbol: undelivered ? "exclamationmark" : "clock", color: Color(white: 0.25))
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: WatchText.money(request.amount, snapshot.currencyCode))
                        .font(.footnote.weight(.semibold))
                    Text(verbatim: name ?? String(localized: "Ohne Budget"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Text(undelivered
                ? "Nicht zugestellt · schon abgezogen" : "Wartet auf das iPhone · schon abgezogen")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .card((undelivered ? Color.orange : .indigo).opacity(0.22))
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
