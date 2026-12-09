package de.pasukistudio.elyrabudget

import android.app.Application
import android.content.Context
import androidx.annotation.PluralsRes
import androidx.annotation.StringRes
import java.util.Locale

/**
 * Der Zugang zu allen Texten der App, auch dort, wo es keine Oberfläche gibt (Modelle, Mitteilungen im Hintergrund,
 * Export, Abgleich). In Compose reicht `stringResource`; überall sonst `Texts.s` und `Texts.n`.
 *
 * Auf dem Gerät liest [AndroidSource] die Ressourcen (`values/` Englisch, `values-de/` Deutsch). Die Tests auf der JVM
 * haben keine Ressourcen, dort liest `TestTextSource` dieselben XML-Dateien.
 */
object Texts {
    interface Source {
        val locale: Locale
        fun string(@StringRes id: Int, args: Array<out Any?>): String
        fun plural(@PluralsRes id: Int, count: Int, args: Array<out Any?>): String
    }

    @Volatile
    var source: Source? = null

    private val testSource: Source? by lazy {
        runCatching { Class.forName("de.pasukistudio.elyrabudget.TestTextSource").getDeclaredConstructor().newInstance() as Source }.getOrNull()
    }

    private fun src(): Source = source ?: testSource ?: error("Texts.source ist nicht gesetzt")

    /** Die Sprache der App: für Datum, Zahl und Währung statt fester deutscher Muster. */
    val locale: Locale get() = src().locale

    /** Deutsch ist die einzige Sprache mit eigenem CSV-Dialekt; jede andere Sprache zeigt Englisch (wie iOS). */
    val isGerman: Boolean get() = locale.language == "de"

    fun s(@StringRes id: Int, vararg args: Any?): String = src().string(id, args)

    /** Ein Plural; die Zahl steht in der Vorlage als `%1$d`, weitere Argumente folgen als `%2$s` usw. */
    fun n(@PluralsRes id: Int, count: Int, vararg args: Any?): String = src().plural(id, count, args)

    /**
     * Ein Datumsmuster aus den Ressourcen (`fmt_…`), mit der Sprache der App. Das Muster steht je Sprache im Katalog,
     * weil die JVM-Tests keine ICU-Skelette kennen, etwa „d. MMM“ (de) und „MMM d“ (en).
     */
    fun formatter(@StringRes patternId: Int): java.time.format.DateTimeFormatter =
        java.time.format.DateTimeFormatter.ofPattern(s(patternId), locale)

    /** Setzt die Quelle aus dem Kontext der Anwendung (Application, Empfänger, Dienst). */
    fun install(context: Context) {
        if (source == null) source = AndroidSource(context.applicationContext)
    }
}

/** Liest die Texte aus den Ressourcen des Geräts; folgt der Sprache des Systems, auch nach einem Wechsel. */
class AndroidSource(private val context: Context) : Texts.Source {
    override val locale: Locale get() = context.resources.configuration.locales[0]
    override fun string(id: Int, args: Array<out Any?>): String =
        if (args.isEmpty()) context.getString(id) else context.getString(id, *args)
    override fun plural(id: Int, count: Int, args: Array<out Any?>): String =
        context.resources.getQuantityString(id, count, count, *args)
}

class ElyraApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        Texts.install(this)
    }
}
