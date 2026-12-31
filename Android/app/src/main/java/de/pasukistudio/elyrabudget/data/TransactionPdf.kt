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
    private const val TEXT_WIDTH = WIDTH - 2 * MARGIN
    private const val BOOKING_SIZE = 10f

    /**
     * Setzt die Zeilen auf Seiten; eine neue Seite beginnt, wenn der Platz unten nicht reicht. [measure] nennt die
     * Breite eines Textes in der Schrift der Buchungen; damit werden lange Titel gekürzt.
     */
    fun layout(
        transactions: List<Tx>,
        monthTitle: String,
        zone: ZoneId = ZoneId.systemDefault(),
        currency: String = "EUR",
        measure: ((String) -> Float)? = null,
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
            val date = TransactionCsv.exportDate(t.bookedAt.atZone(zone).toLocalDate())
            entries += Triple(bookingLine("$date   ", t.title, "   ${t.type.title}   ${amount(t.amount, code)}", measure), false, BOOKING_SIZE)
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

    /** Kürzt nur den Titel, damit Art und Betrag dahinter auf der Seite bleiben. */
    private fun bookingLine(start: String, title: String, end: String, measure: ((String) -> Float)?): String {
        fun fits(line: String) = measure == null || measure(line) <= TEXT_WIDTH
        val whole = start + title + end
        if (fits(whole)) return whole
        // Gesucht ist die größte Zahl ganzer Zeichen, die mit „…“ noch passt.
        fun shortened(count: Int) = start + title.take(title.offsetByCodePoints(0, count)).trimEnd() + "…" + end
        var low = 0
        var high = title.codePointCount(0, title.length)
        while (low < high) {
            val middle = (low + high + 1) / 2
            if (fits(shortened(middle))) low = middle else high = middle - 1
        }
        return shortened(low)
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
        val pages = layout(transactions, monthTitle, zone, currency, { regular.textSize = BOOKING_SIZE; regular.measureText(it) }, currencyOf)
        for ((number, lines) in pages.withIndex()) {
            val page = document.startPage(PdfDocument.PageInfo.Builder(WIDTH, HEIGHT, number + 1).create())
            for (line in lines) {
                val paint = if (line.bold) bold else regular
                paint.textSize = line.size
                // Lange Titel sind schon gekürzt; dies trifft nur noch den Kopf, etwa Summen in vielen Währungen.
                val text = if (paint.measureText(line.text) <= TEXT_WIDTH) line.text
                else line.text.take(maxOf(paint.breakText(line.text, true, TEXT_WIDTH, null) - 1, 0)) + "…"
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
