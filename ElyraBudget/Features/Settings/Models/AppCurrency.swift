import Foundation

enum AppCurrency: String, CaseIterable, Identifiable {
    case eur = "EUR"
    case usd = "USD"
    case gbp = "GBP"
    case chf = "CHF"

    var id: Self { self }

    var title: String {
        switch self {
        case .eur: String(localized: "Euro (€)")
        case .usd: String(localized: "US-Dollar ($)")
        case .gbp: String(localized: "Britisches Pfund (£)")
        case .chf: String(localized: "Schweizer Franken (CHF)")
        }
    }

    var symbol: String {
        switch self {
        case .eur: "€"
        case .usd: "$"
        case .gbp: "£"
        case .chf: "CHF"
        }
    }
}
