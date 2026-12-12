import SwiftUI

// The app runs from iOS 18.6. Newer bar and glass APIs are only used through
// these helpers, each with a plain replacement.

extension View {
    /// Glass button from iOS 26, bordered before.
    @ViewBuilder
    func designButtonStyle(prominent: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if prominent {
                buttonStyle(.glassProminent)
            } else {
                buttonStyle(.glass)
            }
        } else if prominent {
            buttonStyle(.borderedProminent)
        } else {
            buttonStyle(.bordered)
        }
    }

    /// Glass surface from iOS 26, material before.
    @ViewBuilder
    func designGlass(in shape: some Shape) -> some View {
        if #available(iOS 26.0, *) {
            glassEffect(.regular, in: shape)
        } else {
            background(.regularMaterial, in: shape)
        }
    }
}

/// Separates toolbar groups from iOS 26; earlier bars have no groups.
struct DesignToolbarSpacer: ToolbarContent {
    var placement: ToolbarItemPlacement = .topBarTrailing

    var body: some ToolbarContent {
        if #available(iOS 26.0, *) {
            ToolbarSpacer(.fixed, placement: placement)
        }
    }
}

extension TabRole {
    /// Role of the plus tab, which sits apart from the bar. `prominent` exists
    /// from iOS 27 (Xcode 27); before that only the search role is set apart.
    /// Give the tab its own title so VoiceOver does not announce a search.
    static var designPlus: TabRole {
        if #available(iOS 27.0, *) {
            .prominent
        } else {
            .search
        }
    }
}
