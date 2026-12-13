import SwiftUI

/// The common frame of a tab: an own navigation stack, a large title, the area
/// on the left and the profile button on the right.
struct RootScreen<Content: View, Actions: ToolbarContent>: View {
    let title: LocalizedStringResource
    let areaMenu: BudgetGroupMenu
    let openSettings: () -> Void
    /// Without it the view has no calendar button.
    var openCalendar: (() -> Void)? = nil
    @ToolbarContentBuilder let actions: Actions
    @ViewBuilder let content: Content

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DesignColor.page.ignoresSafeArea())
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    // On the iPhone the small title would be cut off between
                    // the area and the buttons; the tab bar already names the
                    // view. On the iPad an extra item pushes the area and the
                    // profile button into the overflow menu.
                    if horizontalSizeClass == .compact {
                        ToolbarItem(placement: .principal) {
                            Color.clear
                                .frame(width: 1, height: 1)
                                .accessibilityHidden(true)
                        }
                    }
                    KeptToolbarItem(placement: .topBarLeading) {
                        // The top tab bar of the iPad has no room for the name.
                        areaMenu.showingName(horizontalSizeClass == .compact)
                    }
                    if let openCalendar {
                        KeptToolbarItem(placement: .topBarTrailing) {
                            Button("Datum auswählen", systemImage: "calendar", action: openCalendar)
                        }
                    }
                    actions
                    DesignToolbarSpacer()
                    KeptToolbarItem(placement: .topBarTrailing) {
                        Button("Profil und Einstellungen", systemImage: "person.crop.circle", action: openSettings)
                    }
                }
        }
    }
}

/// A toolbar item that stays visible. Beside the top tab bar of the iPad the
/// system otherwise folds it into the overflow menu.
private struct KeptToolbarItem<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    @ViewBuilder let content: Content

    var body: some ToolbarContent {
        if #available(iOS 27.0, *) {
            ToolbarItem(placement: placement) { content }
                .visibilityPriority(.high)
        } else {
            ToolbarItem(placement: placement) { content }
        }
    }
}

extension View {
    /// A bar that stays below the large title while the content scrolls under it.
    ///
    /// Do not add a second `safeAreaInset` or `safeAreaBar` inside the content:
    /// on iOS 27 the two together crash SwiftUI while it compares materials.
    @ViewBuilder
    func rootHeaderBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .top, spacing: 0) {
                bar().rootHeaderLayout()
            }
        } else {
            safeAreaInset(edge: .top, spacing: 0) {
                bar()
                    .rootHeaderLayout()
                    .background(DesignColor.page)
            }
        }
    }

    private func rootHeaderLayout() -> some View {
        padding(.horizontal, 16)
            .padding(.vertical, 6)
            .designContentWidth()
    }
}
