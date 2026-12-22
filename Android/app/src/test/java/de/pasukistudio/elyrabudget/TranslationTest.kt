package de.pasukistudio.elyrabudget

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Wie `ElyraBudgetTests+Englisch` auf iOS: jeder Text hat Deutsch und Englisch, Platzhalter und Pluralformen stimmen. */
class TranslationTest {
    private val english = TestTextSource.table("")
    private val german = TestTextSource.table("de")
    private val placeholder = Regex("%(\\d+\\$)?[-#+ 0,(]*\\d*(\\.\\d+)?[sdfxXn%]")

    private fun placeholders(text: String) = placeholder.findAll(text).map { it.value }.filter { it != "%%" }.sorted().toList()

    @Test
    fun everyKeyExistsInBothLanguages() {
        assertEquals(english.strings.keys, german.strings.keys)
        assertEquals(english.plurals.keys, german.plurals.keys)
    }

    @Test
    fun placeholdersMatch() {
        for ((name, text) in english.strings) assertEquals("Platzhalter in $name", placeholders(text), placeholders(german.strings.getValue(name)))
        for ((name, forms) in english.plurals) for ((q, text) in forms) {
            assertEquals("Platzhalter in $name/$q", placeholders(text), placeholders(german.plurals.getValue(name)["other"]!!))
        }
    }

    @Test
    fun pluralsHaveOneAndOther() {
        for ((name, forms) in english.plurals + german.plurals) {
            assertTrue("$name braucht one und other", forms.keys.containsAll(listOf("one", "other")))
        }
    }

    @Test
    fun englishIsTranslated() {
        // Ein Text, der in beiden Sprachen gleich ist, ist selten richtig (Namen, Zeichen und Einheiten ausgenommen).
        // „in Haushalt · EUR“ schreibt sich in beiden Sprachen gleich.
        val allowed = setOf("shell_capture_area")
        val same = english.strings.filter { (name, text) -> text == german.strings[name] && text.any { it.isLetter() } && text.length > 12 && name !in allowed }
        assertTrue("Unübersetzt: ${same.keys}", same.isEmpty())
    }
}
