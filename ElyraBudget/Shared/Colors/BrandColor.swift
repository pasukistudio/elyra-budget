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
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0x34 / 255, green: 0xA8 / 255, blue: 0x7A / 255, alpha: 1)
                : UIColor(red: 0x1D / 255, green: 0x5C / 255, blue: 0x43 / 255, alpha: 1)
        })
        #else
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                ? NSColor(srgbRed: 0x34 / 255, green: 0xA8 / 255, blue: 0x7A / 255, alpha: 1)
                : NSColor(srgbRed: 0x1D / 255, green: 0x5C / 255, blue: 0x43 / 255, alpha: 1)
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
        // The brand hex turns into the adaptive colour by itself.
        Color(hexString: selectedHex(rawValue: rawValue, customHex: customHex))
    }
}
