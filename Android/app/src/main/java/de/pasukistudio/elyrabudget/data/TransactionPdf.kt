package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import android.graphics.Paint
import android.graphics.Typeface
import android.graphics.pdf.PdfDocument
import java.io.ByteArrayOutputStream
import java.math.BigDecimal
import java.time.ZoneId

/** Eine Zeile der Seite; `y` ist die Grundlinie von oben. */
data class PdfLine(val text: String, val bold: Boolean, val size: Float, val y: Float)

/** PDF der Buchungen eines Monats, zugleich der Monatsbericht. Aufbau wie `TransactionExportService` der iOS-App. */
object TransactionPdf {
    const val WIDTH = 595
    const val HEIGHT = 842
    private const val MARGIN = 40f
    private const val TOP = 42f
    private const val BOTTOM = HEIGHT - 42f

    /** Setzt die Zeilen auf Seiten; eine neue Seite beginnt, wenn der Platz unten nicht reicht. */
    fun layout(
        transactions: List<Tx>,
        monthTitle: String,
        zone: ZoneId = ZoneId.systemDefault(),
        currency: String = "EUR",
        currencyOf: (String) -> String? = { null },
    ): List<List<PdfLine>> {
        // Eine Summe je Währung; Beträge verschiedener Währungen werden nie addiert (iOS `CurrencyTotals`).
        fun total(type: TransactionType) = CurrencyTotals.text(transactions, currency, currencyOf) { group ->
            group.filter { it.type == type }.fold(BigDecimal.ZERO) { s, t -> s + t.amount.abs() }
        }
        val entries = mutableListOf(
            Triple(Texts.s(R.string.data_pdf_title), true, 20f),
            Triple(monthTitle, false, 10f),
            Triple(Texts.s(R.string.data_pdf_totals, total(TransactionType.INCOME), total(TransactionType.EXPENSE)), true, 10f),
        )
        for (t in transactions.sortedBy { it.bookedAt }) {
            val code = CurrencyTotals.code(t, currency, currencyOf)
            entries += Triple("${TransactionCsv.exportDate(t.bookedAt.atZone(zone).toLocalDate())}   ${t.title}   ${t.type.title}   ${amount(t.amount, code)}", false, 10f)
        }
        val pages = mutableListOf<MutableList<PdfLine>>(mutableListOf())
        var y = TOP + 10f
        for ((index, entry) in entries.withIndex()) {
            val (text, bold, size) = entry
            // Die ersten drei Zeilen sind der Kopf; Buchungen rücken auf die nächste Seite, wenn es eng wird.
            if (index >= 3 && y > BOTTOM) {
                pages.add(mutableListOf())
                y = TOP + 10f
            }
            pages.last() += PdfLine(text, bold, size, y)
            y += size + 10f
        }
        return pages
    }

    /** Betrag mit Währung in der Sprache der App, z. B. „1.234,50 €“ oder „€1,234.50“ (iOS `formatAmount`). */
    private fun amount(value: BigDecimal, currency: String): String = CurrencyTotals.format(value, currency)

    fun render(
        transactions: List<Tx>,
        monthTitle: String,
        zone: ZoneId = ZoneId.systemDefault(),
        currency: String = "EUR",
        currencyOf: (String) -> String? = { null },
    ): ByteArray {
        val document = PdfDocument()
        val regular = Paint().apply { isAntiAlias = true; typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.NORMAL); color = 0xFF000000.toInt() }
        val bold = Paint(regular).apply { typeface = Typeface.create(Typeface.SANS_SERIF, Typeface.BOLD) }
        val pages = layout(transactions, monthTitle, zone, currency, currencyOf)
        for ((number, lines) in pages.withIndex()) {
            val page = document.startPage(PdfDocument.PageInfo.Builder(WIDTH, HEIGHT, number + 1).create())
            for (line in lines) {
                val paint = if (line.bold) bold else regular
                paint.textSize = line.size
                // Lange Titel würden über den Rand laufen.
                val fitting = paint.breakText(line.text, true, WIDTH - 2 * MARGIN, null)
                val text = if (fitting < line.text.length) line.text.take(maxOf(fitting - 1, 0)) + "…" else line.text
                page.canvas.drawText(text, MARGIN, line.y, paint)
            }
            document.finishPage(page)
        }
        val out = ByteArrayOutputStream()
        document.writeTo(out)
        document.close()
        return out.toByteArray()
    }
}
