import SwiftUI

/// The common frame of a tab: an own navigation stack, a large title, the area
/// on the left and the profile button on the right.
struct RootScreen<Content: View, Actions: ToolbarContent>: View {
    let title: LocalizedStringResource
    let areaMenu: BudgetGroupMenu
    let openSettings: () -> Void
    /// The chosen month under the title and the button that changes it. Without
    /// it the view has neither.
    var month: Binding<Date>? = nil
    var accent: Color = .accentColor
    /// With three buttons there is no room for the small title at very large
    /// type; it would be cut off.
    var crowded = false
    @ToolbarContentBuilder let actions: Actions
    @ViewBuilder let content: Content

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var choosingMonth = false

    var body: some View {
        NavigationStack {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(DesignColor.page.ignoresSafeArea())
                .navigationTitle(Text(title))
                .navigationBarTitleDisplayMode(.large)
                .modifier(MonthSubtitle(month: month?.wrappedValue, accent: accent))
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
                    if let month {
                        KeptToolbarItem(placement: .topBarTrailing) {
                            monthButton(month)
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

    private func monthButton(_ month: Binding<Date>) -> some View {
        let isCurrent = month.wrappedValue.isInSameMonth(as: .now)
        return Button {
            choosingMonth = true
        } label: {
            // The dot says that another month than the current one is shown.
            Image(systemName: "calendar")
                .overlay(alignment: .topTrailing) {
                    if !isCurrent {
                        Circle()
                            .fill(accent)
                            .frame(width: 8, height: 8)
                            .offset(x: 4, y: -3)
                    }
                }
        }
        .accessibilityLabel("Monat wählen")
        .accessibilityValue(month.wrappedValue.formatted(.dateTime.month(.wide).year()))
        .accessibilityIdentifier("month-button")
        // A sheet on the iPhone, a popover on the iPad.
        .popover(isPresented: $choosingMonth) {
            MonthGridPicker(selectedDate: month, accent: accent)
        }
    }
}

private struct MonthSubtitle: ViewModifier {
    let month: Date?
    let accent: Color

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *), let month {
            let name = Text(month, format: .dateTime.month(.wide).year())
            let color = month.isInSameMonth(as: .now) ? Color.secondary : accent.readable
            content
                // For the small title; it takes no font.
                .navigationSubtitle(name)
                .toolbar {
                    // Under the large title the month is bigger than a subtitle.
                    ToolbarItem(placement: .largeSubtitle) {
                        name
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(color)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
        } else {
            content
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
