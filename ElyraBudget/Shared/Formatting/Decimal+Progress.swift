import Foundation

extension Decimal {
    /// Lossy conversion for display and chart APIs only. Never use it for
    /// money arithmetic.
    var asDouble: Double {
        NSDecimalNumber(decimal: self).doubleValue
    }

    /// Fraction of `total` clamped to 0...1. Returns 0 when `total` is not positive.
    func progress(of total: Decimal) -> Double {
        guard total > 0 else { return 0 }
        return min(max((self / total).asDouble, 0), 1)
    }
}
