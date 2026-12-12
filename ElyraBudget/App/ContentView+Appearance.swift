import Foundation
import SwiftUI

// Akzentfarbe und Erscheinungsbild.
extension ContentView {
    // MARK: - Akzentfarbe

    var selectedAccentColor: Color {
        BrandColor.accent(
            rawValue: userSettings.first?.accentColorRawValue,
            customHex: userSettings.first?.customAccentHex ?? ""
        )
    }

    var effectiveAccentColor: Color {
        selectedAccentColor
    }

    // MARK: - Erscheinungsbild

    var preferredColorScheme: ColorScheme? {
        guard
            let rawValue =
                userSettings.first?.appearanceRawValue,
            let appearance =
                AppAppearance(rawValue: rawValue)
        else {
            return nil
        }

        return appearance.colorScheme
    }
}
