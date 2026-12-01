import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// The app's own green, the same as on the website. Lighter in dark mode so it
/// stays readable.
enum BrandColor {
    static let lightHex = "#1D5C43"
    static let darkHex = "#34A87A"

    static var color: Color {
        #if os(iOS)
        Color(uiColor: UIColor { traits in
            UIColor(Color(hexString: traits.userInterfaceStyle == .dark ? darkHex : lightHex))
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            NSColor(Color(hexString: appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? darkHex : lightHex))
        })
        #endif
    }

    /// What the settings picker marks. "blue" is the value every profile starts
    /// with; a colour someone picked is stored as `custom`.
    static func selectedHex(rawValue: String?, customHex: String) -> String {
        guard let rawValue, let accent = AppAccentColor(rawValue: rawValue), accent != .blue else {
            return lightHex
        }
        return accent.preset?.hex ?? customHex
    }

    static func accent(rawValue: String?, customHex: String) -> Color {
        let hex = selectedHex(rawValue: rawValue, customHex: customHex)
        return hex.caseInsensitiveCompare(lightHex) == .orderedSame ? color : Color(hexString: hex)
    }
}
