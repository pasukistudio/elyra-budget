








import SwiftData
import SwiftUI
import os

struct OnboardingView: View {
    let group: BudgetGroup?

    @Environment(\.dismiss) var dismiss
    @Environment(\.modelContext) var modelContext
    @Environment(\.appCurrencyCode) var currencyCode

    @Query(sort: \UserSettings.updatedAt, order: .reverse)
    var profiles: [UserSettings]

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
        BudgetTemplate(name: "Lebensmittel", iconName: "cart.fill", iconColorHex: "#FF9500", limit: 400),
        BudgetTemplate(name: "Wohnen", iconName: "house.fill", iconColorHex: "#007AFF", limit: 1_000),
        BudgetTemplate(name: "Mobilität", iconName: "car.fill", iconColorHex: "#FF2D55", limit: 250),
        BudgetTemplate(name: "Freizeit", iconName: "gamecontroller.fill", iconColorHex: "#AF52DE", limit: 150),
        BudgetTemplate(name: "Abonnements", iconName: "repeat", iconColorHex: "#34C759", limit: 75)
    ]

    static let savingsExamples: [StarterExample] = [
        StarterExample(
            id: "notgroschen",
            title: "Notgroschen",
            description: "100 € monatlich für unerwartete Ausgaben",
            iconName: "shield.fill",
            iconColorHex: "#34C759",
            amount: 100
        ),
        StarterExample(
            id: "urlaub",
            title: "Urlaub",
            description: "75 € monatlich für dein nächstes Reiseziel",
            iconName: "airplane.departure",
            iconColorHex: "#007AFF",
            amount: 75
        )
    ]

    static let fixedCostExamples: [StarterExample] = [
        StarterExample(
            id: "miete",
            title: "Miete",
            description: "850 € monatlich am 1. des Monats",
            iconName: "house.fill",
            iconColorHex: "#5856D6",
            amount: 850
        ),
        StarterExample(
            id: "streaming",
            title: "Streaming",
            description: "15 € monatlich für ein Abonnement",
            iconName: "play.tv.fill",
            iconColorHex: "#FF2D55",
            amount: 15
        )
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ProgressView(value: Double(step + 1), total: 8)
                    .tint(.accentColor)
                    .padding(.horizontal)
                    .padding(.top, 12)

                HStack(spacing: 7) {
                    ForEach(0 ..< 8, id: \.self) { page in
                        Capsule(style: .continuous)
                            .fill(page == step ? Color.accentColor : Color.secondary.opacity(0.22))
                            .frame(width: page == step ? 20 : 7, height: 7)
                            .animation(.easeInOut(duration: 0.2), value: step)
                    }
                }
                .padding(.top, 10)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Schritt \(step + 1) von 8")

                TabView(selection: $step) {
                    welcomePage.tag(0)
                    profilePage.tag(1)
                    templatesPage.tag(2)
                    interactionPage.tag(3)
                    savingsPage.tag(4)
                    fixedCostsPage.tag(5)
                    swipeUsagePage.tag(6)
                    longPressUsagePage.tag(7)
                }
                #if os(iOS)
                .tabViewStyle(.page(indexDisplayMode: .never))
                #else
                .tabViewStyle(.automatic)
                #endif
                .animation(.easeInOut(duration: 0.25), value: step)

                HStack(spacing: 12) {
                    if step > 0 {
                        Button("Zurück") { step -= 1 }
                            .buttonStyle(.bordered)
                    }

                    Spacer()

                    Button(step == 7 ? "Los geht's" : "Weiter") {
                        focusedField = nil

                        if step == 7 {
                            finishOnboarding()
                        } else {
                            withAnimation { step += 1 }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(step == 1 && name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                .padding()
            }
            .navigationTitle("Willkommen bei Elyra Budget")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .interactiveDismissDisabled()
            .task {
                name = profiles.first?.name ?? ""
                monthlyBudgetText = "1.800"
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
