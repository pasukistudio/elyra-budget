#if DEBUG
import AppKit
import SwiftData
import SwiftUI

/// Nur für Prüfungen: zeichnet die Oberfläche in ein PNG, wenn
/// `ELYRA_MAC_SNAPSHOT=<Pfad>` gesetzt ist, und beendet die App.
/// `ELYRA_MAC_SECTION` wählt den Bereich (overview, transactions, budgets,
/// savings, fixedCosts) oder eine Maske (editor, savingsEditor,
/// fixedCostEditor, areaEditor).
enum MacSnapshot {
    @MainActor
    static func scheduleIfRequested(container: ModelContainer) {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["ELYRA_MAC_SNAPSHOT"] else { return }
        let name = environment["ELYRA_MAC_SECTION"]
        let model = MacModel()
        model.section = name.flatMap(MacSection.init(rawValue:)) ?? .overview
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            let size = NSSize(width: 1180, height: 760)
            let host = NSHostingView(
                rootView: Group {
                    if name == "editor" {
                        MacTransactionEditor(transaction: nil)
                    } else if name == "savingsEditor" {
                        MacSavingsEditor(goal: nil)
                    } else if name == "fixedCostEditor" {
                        MacFixedCostEditor(fixedCost: nil)
                    } else if name == "areaEditor" {
                        MacAreaEditor(area: nil)
                    } else {
                        MacRootView()
                    }
                }
                    .environment(model)
                    .modelContainer(container)
                    .frame(width: size.width, height: size.height)
                    .background(Color(nsColor: .windowBackgroundColor))
            )
            let window = NSWindow(
                contentRect: NSRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.contentView = host
            window.orderBack(nil)
            host.layoutSubtreeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { exit(2) }
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?
                    .write(to: URL(fileURLWithPath: path))
                exit(0)
            }
        }
    }
}
#endif
