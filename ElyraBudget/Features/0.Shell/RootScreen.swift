import SwiftUI

/// The common frame of a tab: an own navigation stack, a large title, the area
/// on the left and the profile button on the right.
struct RootScreen<Content: View, Actions: ToolbarContent>: View {
    let title: LocalizedStringResource
    let areaMenu: BudgetGroupMenu
    let openSettings: () -> Void
    /// Without it the view has no calendar button.
    var openCalendar: (() -> Void)? = nil
    /// With three buttons there is no room for the small title at very large
    /// type; it would be cut off.
    var crowded = false
    @ToolbarContentBuilder let actions: Actions
    @ViewBuilder let content: Content

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DesignColor.page.ignoresSafeArea())
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.large)
                .toolbar {
                    if crowded, typeSize.isAccessibilitySize {
                        ToolbarItem(placement: .principal) {
                            Color.clear
                                .frame(width: 1, height: 1)
                                .accessibilityHidden(true)
                        }
                    }
                    KeptToolbarItem(placement: .topBarLeading) {
                        // The top tab bar of the iPad has no room for the name,
                        // and with very large type it would push the profile
                        // button into the overflow menu.
                        areaMenu.showingName(horizontalSizeClass == .compact && !typeSize.isAccessibilitySize)
                            .tint(.primary)
                    }
                    if let openCalendar {
                        KeptToolbarItem(placement: .topBarTrailing) {
                            Button("Datum auswählen", systemImage: "calendar", action: openCalendar)
                        }
                        DesignToolbarSpacer()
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

// MARK: - Head of the content

/// The month strip, week strip or switch of a tab. It is the first thing in the
/// scrolling content and scrolls away with it, so the small title can take its
/// place. Deliberately no bar: a bar under the large title together with a
/// second one in the content crashes SwiftUI on iOS 27.
extension EnvironmentValues {
    @Entry var rootHeader: AnyView?
}

extension View {
    /// Hands the head to the root view, which places it with `RootHeader`,
    /// `RootHeaderSection` or `underRootHeader()`.
    func rootHeader<Header: View>(@ViewBuilder _ header: () -> Header) -> some View {
        environment(\.rootHeader, AnyView(header()))
    }

    /// For content that does not scroll, such as an empty state.
    func underRootHeader() -> some View {
        VStack(spacing: 0) {
            RootHeader()
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .designContentWidth()
            frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The head inside a scroll view.
struct RootHeader: View {
    @Environment(\.rootHeader) private var header

    var body: some View {
        if let header {
            header.frame(maxWidth: .infinity)
        }
    }
}

/// The head as the first row of an inset grouped list.
struct RootHeaderSection: View {
    @Environment(\.rootHeader) private var header

    var body: some View {
        if header != nil {
            Section {
                RootHeader()
                    // Otherwise a tap on the row presses every button in it.
                    .buttonStyle(.borderless)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
            }
        }
    }
}
