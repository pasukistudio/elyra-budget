import SwiftUI
import Testing
import UIKit
@testable import ElyraBudget

@MainActor
extension ElyraBudgetTests {
    @Test(arguments: [
        (MonthlyBudgetStatus.noLimit, Color.secondary),
        (.green, .green),
        (.orange, .orange),
        (.warning, .red),
        (.exhausted, .red),
        (.exceeded, .red)
    ])
    func budgetStatusHasOneColour(status: MonthlyBudgetStatus, color: Color) {
        #expect(status.color == color)
    }

    @Test(arguments: [
        (Decimal(79), MonthlyBudgetStatus.green),
        (80, .orange),
        (89, .orange),
        (90, .warning),
        (100, .exhausted),
        (101, .exceeded)
    ])
    func budgetStatusFollowsThePercentThresholdsOfTheArea(used: Decimal, expected: MonthlyBudgetStatus) {
        let status = MonthlyBudgetStatus.resolve(used: used, limit: 100, greenPercent: 80, orangePercent: 90)
        #expect(status == expected)
    }

    @Test func budgetStatusWithoutLimitHasNoStepColour() {
        let status = MonthlyBudgetStatus.resolve(used: 50, limit: 0, greenPercent: 70, orangePercent: 100)
        #expect(status == .noLimit)
        #expect(status.color == .secondary)
    }

    @Test(arguments: [UIUserInterfaceStyle.light, .dark])
    func statusColoursStayReadableAsText(style: UIUserInterfaceStyle) {
        let traits = UITraitCollection(userInterfaceStyle: style)
        let card = UIColor.secondarySystemGroupedBackground.resolvedColor(with: traits)
        for color in [UIColor.systemGreen, .systemOrange, .systemRed, .systemTeal, .systemIndigo] {
            let text = DesignContrast.readable(color, traits: traits)
            #expect(DesignContrast.ratio(text, card) >= DesignContrast.minimum)
        }
    }
}
