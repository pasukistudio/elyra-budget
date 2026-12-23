

import SwiftData
import SwiftUI

struct OnboardingView: View {
    let group: BudgetGroup?

    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Environment(\.appCurrencyCode) var currencyCode

    @Query(sort: \UserSettings.updatedAt, order: .reverse)
    var profiles: [UserSettings]

    static let pageCount = 4
    private var isLastPage: Bool { step == Self.pageCount - 1 }

    @State var step = 0
    @State var name = ""
    @State var monthlyBudgetText = ""
    @State var selectedTemplates: Set<String> = []
    @State var selectedSavingsExamples: Set<String> = []
    @State var selectedFixedCostExamples: Set<String> = []
    @State var includeExampleTransaction = false
    @State var saveErrorMessage: String?
    @FocusState var focusedField: InputField?

    enum InputField: Hashable {
        case name
        case monthlyBudget
    }

    static let templates: [BudgetTemplate] = [
        BudgetTemplate(name: String(localized: "Lebensmittel"), iconName: "cart.fill", iconColorHex: "#FF9500", limit: 400),
        BudgetTemplate(name: String(localized: "Wohnen"), iconName: "house.fill", iconColorHex: "#007AFF", limit: 1_000),
        BudgetTemplate(name: String(localized: "Mobilität"), iconName: "car.fill", iconColorHex: "#FF2D55", limit: 250),
        BudgetTemplate(name: String(localized: "Freizeit"), iconName: "gamecontroller.fill", iconColorHex: "#AF52DE", limit: 150),
        BudgetTemplate(name: String(localized: "Abonnements"), iconName: "repeat", iconColorHex: "#34C759", limit: 75)
    ]

    static let savingsExamples: [StarterExample] = [
        StarterExample(
            id: "notgroschen",
            title: String(localized: "Notgroschen"),
            description: String(localized: "monatlich für unerwartete Ausgaben"),
            iconName: "shield.fill",
            iconColorHex: "#34C759",
            amount: 100
        ),
        StarterExample(
            id: "urlaub",
            title: String(localized: "Urlaub"),
            description: String(localized: "monatlich für dein nächstes Reiseziel"),
            iconName: "airplane.departure",
            iconColorHex: "#007AFF",
            amount: 75
        )
    ]

    static let fixedCostExamples: [StarterExample] = [
        StarterExample(
            id: "miete",
            title: String(localized: "Miete"),
            description: String(localized: "monatlich am 1. des Monats"),
            iconName: "house.fill",
            iconColorHex: "#5856D6",
            amount: 850
        ),
        StarterExample(
            id: "streaming",
            title: String(localized: "Streaming"),
            description: String(localized: "monatlich für ein Abonnement"),
            iconName: "play.tv.fill",
            iconColorHex: "#FF2D55",
            amount: 15
        )
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step + 1), total: Double(Self.pageCount))
                    .tint(.accentColor)
                    .padding(.horizontal)
                    .padding(.top, 12)

                HStack(spacing: 7) {
                    ForEach(0 ..< Self.pageCount, id: \.self) { page in
                        Capsule(style: .continuous)
                            .fill(page == step ? Color.accentColor : Color.secondary.opacity(0.22))
                            .frame(width: page == step ? 20 : 7, height: 7)
                            .animation(.easeInOut(duration: 0.2), value: step)
                    }
                }
                .padding(.top, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Schritt \(step + 1) von \(Self.pageCount)")

                TabView(selection: $step) {
                    welcomePage.tag(0)
                    templatesPage.tag(1)
                    examplesPage.tag(2)
                    readyPage.tag(3)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut(duration: 0.25), value: step)

                HStack(spacing: 12) {
                    if step > 0 {
                        Button("Zurück") { step -= 1 }
                            .buttonStyle(.bordered)
                    }

                    Spacer(minLength: 0)

                    Button(isLastPage ? String(localized: "Los geht's") : String(localized: "Weiter")) {
                        focusedField = nil

                        if isLastPage {
                            finishOnboarding()
                        } else {
                            withAnimation { step += 1 }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                // Both stay side by side with their words whole.
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding()
            }
            .navigationTitle("Willkommen bei Elyra Budget")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .interactiveDismissDisabled()
            .task {
                name = profiles.first?.name ?? ""
                monthlyBudgetText = "1800"
            }
            .saveErrorAlert(message: $saveErrorMessage)
        }
    }
}

#Preview("Onboarding") {
    OnboardingView(group: nil)
        .environment(
            \.appCurrencyCode,
            AppCurrency.eur.rawValue
        )
        .modelContainer(
            for: [
                UserSettings.self,
                BudgetGroup.self,
                Budget.self,
                SharedBudgetAreaTombstoneRecord.self
            ],
            inMemory: true
        )
}
