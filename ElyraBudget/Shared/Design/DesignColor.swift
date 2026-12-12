import SwiftUI
import UIKit

/// One colour per meaning. Budget colours only tint the symbols; the accent
/// colour stays `BrandColor`.
enum DesignColor {
    /// Within the limit.
    static let ok = Color.green
    /// Close to the limit, or due.
    static let warn = Color.orange
    /// The red step of the area's thresholds.
    static let over = Color.red
    static let income = Color.green
    static let refund = Color.blue
    static let saving = Color.teal
    static let fixedCost = Color.indigo
    static let page = Color(.systemGroupedBackground)
    static let card = Color(.secondarySystemGroupedBackground)
}

extension Color {
    /// White or near black, whichever reads better on a surface of this colour.
    var onColor: Color {
        let base = UIColor(self)
        return Color(uiColor: UIColor { @Sendable traits in
            let background = base.resolvedColor(with: traits)
            let dark = UIColor(white: 0.08, alpha: 1)
            let white = DesignContrast.ratio(.white, background)
            return white >= DesignContrast.minimum || white >= DesignContrast.ratio(dark, background)
                ? .white : dark
        })
    }

    /// This colour as text on a card or the page, at least 4.5:1.
    var readable: Color {
        let base = UIColor(self)
        return Color(uiColor: UIColor { @Sendable traits in
            DesignContrast.readable(base, traits: traits)
        })
    }
}

/// Contrast after WCAG.
nonisolated enum DesignContrast {
    static let minimum = 4.5

    static func ratio(_ first: UIColor, _ second: UIColor) -> Double {
        let a = luminance(first)
        let b = luminance(second)
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    /// Mixes the colour towards black (light) or white (dark) until it can be
    /// read on the page and on a card.
    static func readable(_ color: UIColor, traits: UITraitCollection) -> UIColor {
        let start = color.resolvedColor(with: traits)
        let page = UIColor.systemGroupedBackground.resolvedColor(with: traits)
        let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
        let target: CGFloat = traits.userInterfaceStyle == .dark ? 1 : 0
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard start.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return start }

        var result = start
        var step: CGFloat = 0
        while min(ratio(result, page), ratio(result, card)) < minimum, step < 1 {
            step += 0.05
            result = UIColor(
                red: red + (target - red) * step,
                green: green + (target - green) * step,
                blue: blue + (target - blue) * step,
                alpha: 1
            )
        }
        return result
    }

    private static func luminance(_ color: UIColor) -> Double {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        guard color.getRed(&red, green: &green, blue: &blue, alpha: &alpha) else { return 0 }
        func linear(_ value: CGFloat) -> Double {
            let x = min(max(Double(value), 0), 1)
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }
}
