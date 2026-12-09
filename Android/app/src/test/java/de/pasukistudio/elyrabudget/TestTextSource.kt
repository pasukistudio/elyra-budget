package de.pasukistudio.elyrabudget

import java.io.File
import java.util.Locale
import javax.xml.parsers.DocumentBuilderFactory
import org.w3c.dom.Element

/**
 * Liest `res/values*` für die Unit-Tests auf der JVM. Standard ist Deutsch, damit die Tests unabhängig von der
 * Systemsprache der CI laufen; `TestTextSource.language = "en"` schaltet für einen Test um (danach zurücksetzen).
 */
class TestTextSource : Texts.Source {
    companion object {
        @Volatile var language: String = "de"
        private val resDir: File = listOf(File("src/main/res"), File("app/src/main/res"), File("Android/app/src/main/res"))
            .first { it.isDirectory }

        class Entry(val strings: MutableMap<String, String> = mutableMapOf(), val plurals: MutableMap<String, MutableMap<String, String>> = mutableMapOf())

        private val tables = mutableMapOf<String, Entry>()

        /** Alle Namen und Texte einer Sprache; "" ist die Vorgabe (Englisch). */
        fun table(lang: String): Entry = synchronized(tables) { tables.getOrPut(lang) { load(lang) } }

        val stringNames: Map<Int, String> by lazy { names("string") }
        val pluralNames: Map<Int, String> by lazy { names("plurals") }
        private fun names(kind: String): Map<Int, String> =
            runCatching { Class.forName("de.pasukistudio.elyrabudget.R\$$kind") }.getOrNull()
                ?.fields?.filter { it.type == Int::class.javaPrimitiveType }?.associate { it.getInt(null) to it.name }.orEmpty()

        private fun load(lang: String): Entry {
            val entry = Entry()
            val dir = File(resDir, if (lang.isEmpty()) "values" else "values-$lang")
            for (file in dir.listFiles { f -> f.name.startsWith("strings") && f.name.endsWith(".xml") }.orEmpty().sortedBy { it.name }) {
                val doc = DocumentBuilderFactory.newInstance().newDocumentBuilder().parse(file)
                val nodes = doc.documentElement.childNodes
                for (i in 0 until nodes.length) {
                    val node = nodes.item(i) as? Element ?: continue
                    when (node.tagName) {
                        "string" -> entry.strings[node.getAttribute("name")] = unescape(node.textContent)
                        "plurals" -> {
                            val items = entry.plurals.getOrPut(node.getAttribute("name")) { mutableMapOf() }
                            val kids = node.getElementsByTagName("item")
                            for (j in 0 until kids.length) {
                                val item = kids.item(j) as Element
                                items[item.getAttribute("quantity")] = unescape(item.textContent)
                            }
                        }
                    }
                }
            }
            return entry
        }

        /** Wie aapt: Rückstrich-Zeichen auflösen, äußere Anführungszeichen entfernen. */
        fun unescape(raw: String): String {
            var text = raw.trim()
            if (text.length >= 2 && text.startsWith("\"") && text.endsWith("\"")) text = text.substring(1, text.length - 1)
            val out = StringBuilder()
            var i = 0
            while (i < text.length) {
                val c = text[i]
                if (c == '\\' && i + 1 < text.length) {
                    when (val n = text[i + 1]) {
                        'n' -> out.append('\n'); 't' -> out.append('\t')
                        'u' -> { out.append(text.substring(i + 2, i + 6).toInt(16).toChar()); i += 4 }
                        else -> out.append(n)
                    }
                    i += 2
                } else { out.append(c); i++ }
            }
            return out.toString()
        }
    }

    override val locale: Locale get() = Locale.forLanguageTag(if (language == "de") "de-DE" else "en-US")

    private fun lookup(name: String): String =
        table(language).strings[name] ?: table("").strings[name] ?: error("Text fehlt: $name ($language)")

    override fun string(id: Int, args: Array<out Any?>): String {
        val name = stringNames[id] ?: error("Unbekannte Text-ID $id")
        val template = lookup(name)
        return if (args.isEmpty() && !template.contains('%')) template else String.format(locale, template, *args)
    }

    override fun plural(id: Int, count: Int, args: Array<out Any?>): String {
        val name = pluralNames[id] ?: error("Unbekannte Plural-ID $id")
        val forms = table(language).plurals[name] ?: table("").plurals[name] ?: error("Plural fehlt: $name")
        val quantity = if (count == 1) "one" else "other"
        return String.format(locale, forms[quantity] ?: forms.getValue("other"), count, *args)
    }
}
