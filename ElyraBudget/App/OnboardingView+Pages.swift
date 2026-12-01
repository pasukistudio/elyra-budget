import SwiftData
import SwiftUI
import os

extension OnboardingView {
    var welcomePage: some View {
        OnboardingPage(
            title: "Deine Finanzen, einfach im Blick",
            systemImage: "chart.pie.fill",
            description: "Elyra Budget hilft dir, Budgets, Buchungen, Fixkosten und Sparziele an einem Ort zu organisieren."
        ) {
            VStack(spacing: 8) {
                onboardingInfoCard(
                    systemImage: "gauge.with.dots.needle.67percent",
                    color: .accentColor,
                    title: "Gesamtbudget",
                    text: "Dein monatlicher Rahmen für alle Ausgaben."
                )
                onboardingInfoCard(
                    systemImage: "square.grid.2x2.fill",
                    color: .blue,
                    title: "Budgets",
                    text: "Teile dein Gesamtbudget auf, zum Beispiel für Lebensmittel oder Freizeit."
                )
                onboardingInfoCard(
                    systemImage: "list.bullet.rectangle",
                    color: .orange,
                    title: "Buchungen",
                    text: "Trage Einnahmen und Ausgaben ein – Elyra zeigt dir, was noch verfügbar ist."
                )
                onboardingInfoCard(
                    systemImage: "calendar.badge.clock",
                    color: .green,
                    title: "Sparen & Fixkosten",
                    text: "Plane regelmäßige Zahlungen und lege Geld für deine Ziele zurück."
                )
            }
        }
    }

    var profilePage: some View {
        OnboardingPage(
            title: "Wie dürfen wir dich nennen?",
            systemImage: "person.crop.circle",
            description: "Dein Name wird nur für die persönliche Begrüßung in der Übersicht verwendet."
        ) {
            TextField("Dein Name", text: $name)
                .textFieldStyle(.roundedBorder)
                .textContentType(.name)
                .submitLabel(.done)
                .focused($focusedField, equals: .name)
        }
    }

    var templatesPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OnboardingPageHeader(
                    title: "Dein Monatsrahmen",
                    systemImage: "square.grid.2x2.fill",
                    description: "Das Gesamtbudget ist dein monatlicher Rahmen. Budgets zeigen dir, wofür du ihn ausgibst."
                )

                VStack(alignment: .leading, spacing: 8) {
                    Text("Gesamtbudget pro Monat")
                        .font(.headline)
                    TextField("Zum Beispiel 1.800 €", text: $monthlyBudgetText)
                        .textFieldStyle(.roundedBorder)
                        .focused($focusedField, equals: .monthlyBudget)
                        #if os(iOS)
                        .keyboardType(.decimalPad)
                        #endif
                    Text("Du kannst den Betrag später für jeden Monat anpassen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("Beispielbudgets auswählen")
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

                Button("Überspringen") {
                    selectedTemplates.removeAll()
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                Text("Du kannst Budgets, Währung und weitere Einstellungen später jederzeit ändern.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding()
        }
    }

    var interactionPage: some View {
        OnboardingPage(
            title: "Buchungen ausprobieren",
            systemImage: "cart.fill",
            description: "Wenn du möchtest, legt Elyra Budget eine Beispielbuchung an. So siehst du direkt, wie Buchungen funktionieren.",
            content: {
                VStack(spacing: 10) {
                    exampleToggle(
                        isOn: $includeExampleTransaction,
                        systemImage: "cart.fill",
                        color: .orange,
                        title: "Beispielbuchung",
                        text: "Supermarkt · 48,60 €"
                    )

                    Text("Du kannst das Beispiel später jederzeit bearbeiten oder löschen.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        )
    }

    var savingsPage: some View {
        OnboardingPage(
            title: "Sparen planen",
            systemImage: "target",
            description: "Sparziele zeigen dir, wofür du regelmäßig Geld zurücklegst. Wähle ein Beispiel aus oder starte ohne Sparziel.",
            content: {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        exampleSelectionSection(
                            title: "Beispiele für Sparziele",
                            description: "Zum Beispiel für einen Notgroschen oder deinen nächsten Urlaub.",
                            examples: Self.savingsExamples,
                            selection: $selectedSavingsExamples
                        )

                        Text("Du kannst Sparziele später jederzeit bearbeiten oder löschen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        )
    }

    var fixedCostsPage: some View {
        OnboardingPage(
            title: "Fixkosten im Blick behalten",
            systemImage: "calendar.badge.clock",
            description: "Fixkosten werden automatisch in deiner Monatsplanung berücksichtigt. Wähle Beispiele aus, damit du direkt starten kannst.",
            content: {
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        exampleSelectionSection(
                            title: "Beispiele für Fixkosten",
                            description: "Zum Beispiel Miete oder ein Streaming-Abonnement.",
                            examples: Self.fixedCostExamples,
                            selection: $selectedFixedCostExamples
                        )

                        Text("Du kannst Fixkosten später jederzeit bearbeiten oder löschen.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        )
    }

    var swipeUsagePage: some View {
        OnboardingPage(
            title: "Nach links wischen",
            systemImage: "arrow.left",
            description: "Wische eine Karte nach links, um weitere Inhalte oder Funktionen zu sehen.",
            content: {
                swipeTransactionDemo
                    .padding(.horizontal)
            }
        )
    }

    var longPressUsagePage: some View {
        OnboardingPage(
            title: "Gedrückt halten",
            systemImage: "hand.tap.fill",
            description: "Halte eine Karte oder einen Eintrag länger gedrückt, um ein Untermenü zu öffnen.",
            content: {
                savingsContextMenuDemo
                    .padding(.horizontal)
            }
        )
    }

    var swipeTransactionDemo: some View {
        ZStack(alignment: .trailing) {
            HStack(spacing: 8) {
                swipeActionButton(title: "Bearbeiten", systemImage: "pencil", color: .blue)
                swipeActionButton(title: "Löschen", systemImage: "trash", color: .teal)
            }

            HStack(spacing: 10) {
                Image(systemName: "arrow.up.right")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(.red)
                    .frame(width: 44, height: 44)
                    .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Supermarkt")
                        .font(.headline)
                    Text("16. Aug. 2026")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text("-48,60 €")
                    .font(.headline)
                    .foregroundStyle(.red)
            }
            .padding(12)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .offset(x: -48)
        }
        .frame(height: 76)
    }

    var savingsContextMenuDemo: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Image(systemName: "bicycle")
                        .foregroundStyle(.green)
                        .frame(width: 44, height: 44)
                        .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Neues Fahrrad")
                            .font(.headline)
                        Text("0,00 € von 900,00 €")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Capsule(style: .continuous)
                    .fill(Color.secondary.opacity(0.18))
                    .frame(height: 5)
                HStack {
                    Label("Manuelle Einzahlung", systemImage: "hand.tap")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("Einzahlen")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.teal)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.teal.opacity(0.12), in: Capsule())
                }
            }
            .padding(12)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Label("Bearbeiten", systemImage: "pencil")
                Label("Archivieren", systemImage: "archivebox")
                Divider()
                Label("Löschen", systemImage: "trash")
                    .foregroundStyle(.red)
            }
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    func swipeActionButton(title: LocalizedStringKey, systemImage: String, color: Color) -> some View {
        VStack(spacing: 2) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
            Text(title)
                .font(.caption2)
        }
        .foregroundStyle(.white)
        .frame(width: 48, height: 52)
        .background(color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func interactionHintCard<Demo: View>(
        systemImage: String,
        color: Color,
        title: LocalizedStringKey,
        text: LocalizedStringKey,
        @ViewBuilder demo: () -> Demo
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .foregroundStyle(color)
                    .frame(width: 22)
                Text(title)
                    .font(.subheadline.weight(.semibold))
            }
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            demo()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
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

    func exampleToggle(
        isOn: Binding<Bool>,
        systemImage: String,
        color: Color,
        title: LocalizedStringKey,
        text: LocalizedStringKey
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
                            Text(example.description)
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
