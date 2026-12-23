package de.pasukistudio.elyrabudget.capture

import android.graphics.Bitmap
import android.graphics.Color
import android.graphics.pdf.PdfRenderer
import android.os.ParcelFileDescriptor
import com.google.android.gms.tasks.Tasks
import com.google.mlkit.vision.common.InputImage
import com.google.mlkit.vision.text.TextRecognition
import com.google.mlkit.vision.text.latin.TextRecognizerOptions
import de.pasukistudio.elyrabudget.data.ReceiptStore
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.TimeUnit
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** Der Text eines PDFs oder Bilds, auf dem Gerät gelesen. */
object ReceiptRecognizer {
    /** Ein Beleg hat wenige Seiten; ein langes Dokument wird nicht zu Ende gelesen. */
    private const val MAX_PAGES = 3
    private const val MAX_SIDE = 3000

    /** Ein Stück Text mit seiner Lage; der Ursprung ist oben links. */
    data class Piece(val text: String, val left: Float, val midY: Float, val height: Float)

    /** Scheitert das Lesen, bleiben die Angaben leer; der Beleg selbst geht dabei nicht verloren. */
    suspend fun facts(file: File): ReceiptFacts = withContext(Dispatchers.IO) {
        try {
            val data = file.readBytes()
            val lines = if (ReceiptPath.contentType(data) == "application/pdf") pdfLines(file)
            else ReceiptStore.decode(data, MAX_SIDE)?.let(::lines).orEmpty()
            ReceiptParser.parse(lines)
        } catch (error: CancellationException) {
            throw error
        } catch (error: Exception) {
            android.util.Log.w("Belege", "Text des Belegs nicht gelesen", error)
            ReceiptFacts()
        }
    }

    private fun pdfLines(file: File): List<String> =
        ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY).use { descriptor ->
            PdfRenderer(descriptor).use { pdf ->
                (0 until min(pdf.pageCount, MAX_PAGES)).flatMap { index ->
                    val bitmap = pdf.openPage(index).use { page ->
                        val scale = min(3f, MAX_SIDE.toFloat() / max(page.width, page.height).coerceAtLeast(1))
                        Bitmap.createBitmap(max(1, (page.width * scale).toInt()), max(1, (page.height * scale).toInt()), Bitmap.Config.ARGB_8888).also {
                            // Ohne eigenen Hintergrund wäre die Seite durchsichtig, also schwarz auf schwarz.
                            it.eraseColor(Color.WHITE)
                            page.render(it, null, null, PdfRenderer.Page.RENDER_MODE_FOR_DISPLAY)
                        }
                    }
                    lines(bitmap)
                }
            }
        }

    private fun lines(bitmap: Bitmap): List<String> = TextRecognition.getClient(TextRecognizerOptions.DEFAULT_OPTIONS).use { client ->
        val text = Tasks.await(client.process(InputImage.fromBitmap(bitmap, 0)), 30, TimeUnit.SECONDS)
        val found = text.textBlocks.flatMap { it.lines }.filter { it.cornerPoints?.size == 4 && it.boundingBox != null }
        // Ein Foto liegt selten gerade. Die langen Stücke zeigen, wie weit es gekippt ist.
        val slopes = found.mapNotNull { line ->
            val (a, b) = line.cornerPoints!!
            val width = b.x - a.x
            if (width > bitmap.width / 10) (b.y - a.y).toFloat() / width else null
        }.sorted()
        val slope = slopes.getOrElse(slopes.size / 2) { 0f }
        rows(
            found.map { line ->
                // Der Rahmen eines gekippten Stücks ist höher als sein Text.
                val box = line.boundingBox!!
                val height = max(box.height() - abs(slope) * box.width(), box.height() / 3f)
                Piece(line.text, box.left.toFloat(), box.exactCenterY() - slope * box.exactCenterX(), height)
            },
        )
    }

    /** Verbindet Stücke auf einer Höhe: Eine Beschriftung und ihr Betrag am anderen Rand kommen einzeln. */
    fun rows(pieces: List<Piece>): List<String> {
        val rows = mutableListOf<MutableList<Piece>>()
        for (piece in pieces.sortedBy { it.midY }) {
            val first = rows.lastOrNull()?.first()
            if (first != null && abs(first.midY - piece.midY) < min(first.height, piece.height) / 2) rows.last() += piece
            else rows += mutableListOf(piece)
        }
        return rows.map { row -> row.sortedBy { it.left }.joinToString(" ") { it.text } }
    }
}
