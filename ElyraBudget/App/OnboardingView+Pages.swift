import SwiftData
import SwiftUI

extension OnboardingView {
    var welcomePage: some View {
        OnboardingPage(
            title: "Deine Finanzen, einfach im Blick",
            systemImage: "chart.pie.fill",
            description: "Budgets, Buchungen, Fixkosten und Sparziele an einem Ort."
        ) {
            VStack(alignment: .leading, spacing: 8) {
                TextField("Dein Name (freiwillig)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .textContentType(.name)
                    .submitLabel(.done)
                    .focused($focusedField, equals: .name)
                Text("In geteilten Bereichen sehen ihn die anderen Mitglieder.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    var templatesPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OnboardingPageHeader(
                    title: "Dein Monatsbudget",
                    systemImage: "square.grid.2x2.fill",
                    description: "Dein Monatsbudget ist der Betrag, den du im Monat ausgeben willst. Budgets zeigen dir, wofür du ihn ausgibst."
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("Monatsbudget")
                        .font(.headline)
                    TextField(exampleBudgetPlaceholder, text: $monthlyBudgetText)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .monthlyBudget)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Text("Du kannst den Betrag später für jeden Monat anpassen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Budgets zum Start (freiwillig)")
                    .font(.title3.bold())
                    .padding(.top, 4)

                ForEach(Self.templates) { template in
                    Button {
                        if selectedTemplates.contains(template.id) {
                            selectedTemplates.remove(template.id)
                        } else {
                            selectedTemplates.insert(template.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            IconBadgeView(
                                iconName: template.iconName,
                                color: Color(hexString: template.iconColorHex),
                                size: 42
                            )
                            VStack(alignment: .leading, spacing: 2) {
                                Text(template.name)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(template.limit, format: .currency(code: currencyCode))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            Spacer()
                            Image(systemName: selectedTemplates.contains(template.id) ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(selectedTemplates.contains(template.id) ? Color.accentColor : .secondary)
                        }
                        .padding(12)
                        .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(
                                    selectedTemplates.contains(template.id) ? Color.accentColor : .clear,
                                    lineWidth: 2
                                )
                        }
                    }
                    .buttonStyle(.plain)
                }

                Text("Du kannst Budgets, Währung und weitere Einstellungen später jederzeit ändern.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    var examplesPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OnboardingPageHeader(
                    title: "Zum Ausprobieren",
                    systemImage: "sparkles",
                    description: "Alles hier ist freiwillig. Beispiele kannst du später ändern oder löschen."
                )

                exampleToggle(
                    isOn: $includeExampleTransaction,
                    systemImage: "cart.fill",
                    color: .orange,
                    title: "Beispielbuchung",
                    text: "\(String(localized: "Supermarkt")) · \(onboardingAmount(48.60, fractionDigits: 2))"
                )

                exampleSelectionSection(
                    title: "Sparziele",
                    description: "Wofür du regelmäßig Geld zurücklegst.",
                    examples: Self.savingsExamples,
                    selection: $selectedSavingsExamples
                )

                exampleSelectionSection(
                    title: "Fixkosten",
                    description: "Was jeden Monat wiederkehrt.",
                    examples: Self.fixedCostExamples,
                    selection: $selectedFixedCostExamples
                )
            }
            .padding()
        }
    }

    /// With the account the page also says
    /// what it takes to use several devices.
    private var readyDescription: LocalizedStringKey {
        "Drei Dinge, die dir den Start leichter machen.\n\nMehrere Geräte? Mit einem Konto (Einstellungen › Konto) gleichen sie sich ab. Ohne Konto bleibt alles auf diesem Gerät."
    }

    var readyPage: some View {
        OnboardingPage(
            title: "Alles bereit",
            systemImage: "checkmark",
            description: readyDescription
        ) {
            VStack(spacing: 8) {
                onboardingInfoCard(
                    systemImage: "plus",
                    color: .accentColor,
                    title: "Das Plus",
                    text: "Neue Buchung, Budget, Fixkosten oder Sparziel."
                )
                onboardingInfoCard(
                    systemImage: "person.crop.circle",
                    color: .teal,
                    title: "Ganz oben",
                    text: "Links wählst du den Budgetbereich, rechts öffnest du die Einstellungen."
                )
                onboardingInfoCard(
                    systemImage: "hand.tap.fill",
                    color: .orange,
                    title: "Gedrückt halten",
                    text: "Einträge bearbeiten, archivieren oder löschen."
                )
            }
        }
    }

    func onboardingInfoCard(
        systemImage: String,
        color: Color,
        title: LocalizedStringKey,
        text: LocalizedStringKey
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(color)
                .frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(text)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// An amount in the chosen currency, for the sample texts.
    func onboardingAmount(_ value: Decimal, fractionDigits: Int = 0) -> String {
        value.formatted(.currency(code: currencyCode).precision(.fractionLength(fractionDigits)))
    }

    var exampleBudgetPlaceholder: String {
        String(localized: "Zum Beispiel \(onboardingAmount(1800))")
    }

    func exampleToggle(
        isOn: Binding<Bool>,
        systemImage: String,
        color: Color,
        title: LocalizedStringKey,
        text: String
    ) -> some View {
        Toggle(isOn: isOn) {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .foregroundStyle(color)
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            }
        }
        .toggleStyle(.switch)
        .padding(12)
        .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    func exampleSelectionSection(
        title: LocalizedStringKey,
        description: LocalizedStringKey,
        examples: [StarterExample],
        selection: Binding<Set<String>>
    ) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.subheadline.bold())
            Text(description)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(examples) { example in
                let isSelected = selection.wrappedValue.contains(example.id)
                Button {
                    if isSelected {
                        selection.wrappedValue.remove(example.id)
                    } else {
                        selection.wrappedValue.insert(example.id)
                    }
                } label: {
                    HStack(spacing: 10) {
                        IconBadgeView(
                            iconName: example.iconName,
                            color: Color(hexString: example.iconColorHex),
                            size: 34
                        )
                        VStack(alignment: .leading, spacing: 1) {
                            Text(example.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                            Text(verbatim: "\(onboardingAmount(example.amount)) \(example.description)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        Spacer(minLength: 0)
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                    }
                    .padding(10)
                    .background(cardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(isSelected ? Color.accentColor : .clear, lineWidth: 2)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }
}
