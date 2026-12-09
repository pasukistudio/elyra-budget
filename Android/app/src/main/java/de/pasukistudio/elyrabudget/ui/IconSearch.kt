package de.pasukistudio.elyrabudget.ui

import java.text.Normalizer
import java.util.Locale

/**
 * Die Symbole des Blatts „Icon auswählen“ mit deutschen und englischen Suchwörtern, wie iOS
 * `CategoryIconLibrary`; dahinter die Symbole, die es nur auf Android gibt.
 */
internal object IconSearch {
    private class Option(val name: String, val de: List<String>, val en: List<String>)

    private val options = listOf(
        Option("cart.fill", listOf("Einkaufen", "Einkäufe", "Warenkorb"), listOf("Shopping", "Cart", "Groceries")),
        Option("tshirt.fill", listOf("Kleidung", "Shoppen", "Mode", "T-Shirt", "Schuhe"), listOf("Clothing", "Shopping", "Fashion", "T-Shirt", "Shoes")),
        Option("bag.fill", listOf("Shopping", "Einkaufen", "Tasche", "Kaufhaus"), listOf("Shopping", "Bag", "Department Store")),
        Option("receipt.fill", listOf("Rechnung", "Abrechnung", "Beleg", "Zahlung"), listOf("Receipt", "Bill", "Payment", "Invoice")),
        Option("building.columns.fill", listOf("Bank", "Konto", "Gebühren", "Finanzen"), listOf("Bank", "Account", "Fees", "Finance")),
        Option("house.fill", listOf("Haus", "Wohnen", "Wohnung", "Miete"), listOf("House", "Home", "Housing", "Rent")),
        Option("car.fill", listOf("Auto", "Fahrzeug", "Mobilität", "Fahren"), listOf("Car", "Vehicle", "Mobility", "Driving")),
        Option("motorcycle.fill", listOf("Motorrad", "Moped", "Roller", "Zweirad", "Mobilität"), listOf("Motorcycle", "Motorbike", "Scooter", "Two-Wheeler", "Mobility")),
        Option("fuelpump.fill", listOf("Tanken", "Tankstelle", "Benzin", "Diesel"), listOf("Fuel", "Gas", "Petrol", "Gas Station")),
        Option("fork.knife", listOf("Essen", "Lebensmittel", "Restaurant", "Mahlzeit"), listOf("Food", "Groceries", "Restaurant", "Meal")),
        Option("cup.and.saucer.fill", listOf("Kaffee", "Getränke", "Café", "Trinken"), listOf("Coffee", "Drinks", "Cafe", "Beverage")),
        Option("gamecontroller.fill", listOf("Gaming", "Spiele", "Freizeit", "Zocken"), listOf("Gaming", "Games", "Leisure", "Game")),
        Option("airplane", listOf("Reise", "Urlaub", "Flug", "Flugzeug"), listOf("Travel", "Vacation", "Flight", "Airplane")),
        Option("cross.case.fill", listOf("Gesundheit", "Arzt", "Medikamente", "Apotheke"), listOf("Health", "Doctor", "Medicine", "Pharmacy")),
        Option("eyeglasses", listOf("Brille", "Sehhilfe", "Optiker", "Augen"), listOf("Glasses", "Eyewear", "Optician", "Eyes")),
        Option("pawprint.fill", listOf("Tier", "Haustier", "Hund", "Katze"), listOf("Pet", "Animal", "Dog", "Cat")),
        Option("gift.fill", listOf("Geschenk", "Geburtstag", "Feier", "Überraschung"), listOf("Gift", "Birthday", "Celebration", "Present")),
        Option("banknote.fill", listOf("Geld", "Finanzen", "Sparen", "Bargeld"), listOf("Money", "Finance", "Savings", "Cash")),
        Option("target", listOf("Ziel", "Sparziel", "Erreichen", "Vorhaben"), listOf("Target", "Goal", "Savings Goal", "Objective")),
        Option("eurosign.circle.fill", listOf("Euro", "Geld", "Sparen", "Finanzen", "Währung"), listOf("Euro", "Money", "Savings", "Finance", "Currency")),
        Option("chart.line.uptrend.xyaxis", listOf("Wachstum", "Anlage", "Investieren", "Vermögen"), listOf("Growth", "Investment", "Investing", "Wealth")),
        Option("graduationcap.fill", listOf("Bildung", "Schule", "Studium", "Weiterbildung"), listOf("Education", "School", "University", "Training")),
        Option("laptopcomputer", listOf("Computer", "Laptop", "Technik", "Arbeit"), listOf("Computer", "Laptop", "Technology", "Work")),
        Option("iphone", listOf("Handy", "Smartphone", "Telefon", "iPhone"), listOf("Phone", "Smartphone", "Mobile", "iPhone")),
        Option("sofa.fill", listOf("Möbel", "Wohnung", "Einrichtung", "Sofa"), listOf("Furniture", "Apartment", "Interior", "Sofa")),
        Option("figure.run", listOf("Sport", "Fitness", "Laufen", "Gesundheit"), listOf("Sport", "Fitness", "Running", "Health")),
        Option("music.note", listOf("Musik", "Streaming", "Spotify", "Unterhaltung"), listOf("Music", "Streaming", "Entertainment")),
        Option("scissors", listOf("Friseur", "Kosmetik", "Beauty", "Pflege"), listOf("Hairdresser", "Beauty", "Grooming")),
        Option("figure.2.and.child.holdinghands", listOf("Kinder", "Familie", "Kindergarten", "Betreuung"), listOf("Children", "Family", "Childcare")),
        Option("bolt.fill", listOf("Strom", "Energie", "Blitz"), emptyList()),
        Option("tram.fill", listOf("Bahn", "Zug", "Tram", "ÖPNV", "Fahrkarte"), emptyList()),
        Option("bicycle", listOf("Fahrrad", "Rad"), emptyList()),
        Option("heart.fill", listOf("Herz", "Liebe", "Gesundheit"), emptyList()),
        Option("pills.fill", listOf("Medikamente", "Apotheke", "Tabletten"), emptyList()),
        Option("film.fill", listOf("Film", "Kino"), emptyList()),
        Option("book.fill", listOf("Buch", "Bücher", "Bildung"), emptyList()),
        Option("leaf.fill", listOf("Blatt", "Natur", "Garten"), emptyList()),
        Option("wifi", listOf("Internet", "WLAN"), emptyList()),
        Option("tv.fill", listOf("Fernseher", "Streaming"), emptyList()),
        Option("wrench.fill", listOf("Werkzeug", "Reparatur", "Handwerker"), emptyList()),
        Option("banknote", listOf("Geld", "Sparen", "Bargeld"), emptyList()),
        Option("creditcard.fill", listOf("Kreditkarte", "Karte", "Zahlung"), emptyList()),
        Option("star.fill", listOf("Stern", "Favorit"), emptyList()),
        Option("person.fill", listOf("Person", "Persönlich"), emptyList()),
        Option("person.2.fill", listOf("Personen", "Paar", "Gemeinsam"), emptyList()),
        Option("briefcase.fill", listOf("Arbeit", "Beruf", "Koffer"), emptyList()),
        Option("beach.umbrella.fill", listOf("Urlaub", "Strand", "Reise"), emptyList()),
        Option("shield.fill", listOf("Versicherung", "Schutz"), emptyList()),
        Option("ellipsis.circle.fill", listOf("Sonstiges", "Weitere"), emptyList()),
    )

    private fun fold(text: String): String =
        Normalizer.normalize(text.trim().lowercase(Locale.ROOT), Normalizer.Form.NFD).replace(Regex("\\p{M}+"), "")

    /**
     * Passende Symbolnamen; ohne Suchtext alle. Gesucht wird im Namen und in beiden Sprachen, unabhängig von
     * der Sprache der Oberfläche: ein deutscher Begriff findet das Symbol auch auf einem englischen Gerät und umgekehrt.
     */
    fun matching(query: String): List<String> {
        val needle = fold(query)
        return options.filter { option ->
            needle.isEmpty() || (option.de + option.en + option.name).any { fold(it).contains(needle) }
        }.map { it.name }
    }
}
