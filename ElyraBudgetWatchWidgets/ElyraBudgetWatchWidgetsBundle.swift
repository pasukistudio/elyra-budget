import SwiftUI
import WidgetKit

@main
struct ElyraBudgetWatchWidgetsBundle: WidgetBundle {
    var body: some Widget {
        BudgetRemainingWidget()
        QuickExpenseWidget()
    }
}
