import Foundation
import SwiftData

/// The currencies an area can be kept in. An area has exactly one; nothing is
/// ever converted. The order of the cases is the order of the pickers.
enum AppCurrency: String, CaseIterable, Identifiable {
    case eur = "EUR"
    case usd = "USD"
    case gbp = "GBP"
    case chf = "CHF"
    case cad = "CAD"
    case aud = "AUD"
    case nzd = "NZD"
    case sek = "SEK"
    case nok = "NOK"
    case dkk = "DKK"
    case pln = "PLN"
    case czk = "CZK"

    var id: Self { self }

    var code: String { rawValue }

    /// Every supported currency has two decimal places, as the server stores
    /// amounts (`numeric(14,2)`). A currency with another number needs a new
    /// look at the amount field, the parser and the server first.
    var fractionDigits: Int { 2 }

    /// A short symbol for places without room for the formatted amount, for
    /// example next to an input field. Formatted amounts take their symbol and
    /// its place from the locale instead.
    var symbol: String {
        switch self {
        case .eur: "€"
        case .usd: "$"
        case .gbp: "£"
        case .chf: "CHF"
        case .cad: "CA$"
        case .aud: "A$"
        case .nzd: "NZ$"
        case .sek, .nok, .dkk: "kr"
        case .pln: "zł"
        case .czk: "Kč"
        }
    }

    /// The name in the language of the app, with the symbol.
    var title: String {
        let name = Locale.current.localizedString(forCurrencyCode: rawValue) ?? rawValue
        return "\(name) (\(symbol))"
    }

    /// The currency a new installation starts with: the one of the region if
    /// the app has it, otherwise the euro.
    static func regionDefault(for locale: Locale = .current) -> AppCurrency {
        guard let code = locale.currency?.identifier.uppercased(),
              let currency = AppCurrency(rawValue: code) else { return .eur }
        return currency
    }

    /// The currency of a new area: the person's own, or the region's before
    /// there is a profile.
    static func newAreaDefault(in context: ModelContext) -> AppCurrency {
        let settings = (try? context.fetch(FetchDescriptor<UserSettings>()))?.first
        return settings.map { resolved($0.currencyRawValue) } ?? regionDefault()
    }

    /// The code of an area or setting, with the euro for what is missing. A
    /// code this app does not know is not replaced here: use `init(rawValue:)`
    /// and keep the stored value.
    static func resolved(_ code: String?) -> AppCurrency {
        code.flatMap { AppCurrency(rawValue: $0) } ?? .eur
    }
}

/// Which currencies the person may pick for an area. The column, the display
/// and the migration are active; choosing a currency other than the euro or
/// the person's own waits for this switch, until the release that understands
/// it is widely installed (concept "Mehrere Währungen", 3.2).
enum CurrencyFeature {
    /// Flip to `true` in the release that opens the choice. In a debug build the
    /// launch argument `-currency-choice-open` or the default
    /// `elyraBudget.currencyChoiceOpen` opens it for testing.
    static let foreignCurrenciesOpen = false

    static var isOpen: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-currency-choice-open")
            || UserDefaults.standard.bool(forKey: "elyraBudget.currencyChoiceOpen") {
            return true
        }
        #endif
        return foreignCurrenciesOpen
    }

    /// The choices for an area: all of them when the switch is open, otherwise
    /// the euro, the person's own currency and what the area has now.
    static func choicesForArea(current: AppCurrency, own: AppCurrency, open: Bool = isOpen) -> [AppCurrency] {
        guard !open else { return AppCurrency.allCases }
        return AppCurrency.allCases.filter { $0 == .eur || $0 == own || $0 == current }
    }

    /// The choices for the person's own currency, which is the default for new
    /// areas: the four of earlier versions, or all when open, plus the current.
    static func choicesForOwn(current: AppCurrency, open: Bool = isOpen) -> [AppCurrency] {
        guard !open else { return AppCurrency.allCases }
        let earlier: [AppCurrency] = [.eur, .usd, .gbp, .chf]
        return AppCurrency.allCases.filter { earlier.contains($0) || $0 == current }
    }
}

/// The symbol next to an amount field and on which side it stands: in front
/// where the language writes "$12.50", behind where it writes "12,50 €".
struct CurrencySymbolStyle: Equatable {
    let text: String
    let leads: Bool

    init(text: String, leads: Bool) {
        self.text = text
        self.leads = leads
    }

    init(code: String, locale: Locale) {
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = code
        formatter.locale = locale
        text = formatter.currencySymbol ?? AppCurrency(rawValue: code)?.symbol ?? code
        leads = formatter.string(from: 1)?.first.map { !$0.isNumber } ?? false
    }
}
