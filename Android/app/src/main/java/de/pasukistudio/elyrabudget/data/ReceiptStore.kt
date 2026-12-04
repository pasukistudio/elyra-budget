package de.pasukistudio.elyrabudget.data

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import de.pasukistudio.elyrabudget.sync.ReceiptFiles
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.io.ByteArrayOutputStream
import java.io.File
import java.security.MessageDigest

/** Belegdateien auf dem Gerät, je Serverpfad eine Datei. */
class ReceiptStore(context: Context) : de.pasukistudio.elyrabudget.sync.AccountTakeover.ReceiptWriter {
    private val dir = File(context.filesDir, "receipts").also { it.mkdirs() }

    private fun file(path: String) = File(dir, fileName(path))

    override fun read(path: String): ByteArray? = file(path).takeIf { it.exists() }?.readBytes()

    override fun write(path: String, data: ByteArray) {
        file(path).writeBytes(data)
    }

    fun remove(path: String) {
        file(path).delete()
    }

    fun clear() {
        dir.listFiles()?.forEach { it.delete() }
    }

    /**
     * Löscht Dateien, die keine Buchung mehr nennt. Was in [keep] steht (neue Belege, die noch in
     * einem offenen Editor liegen), bleibt. Gibt die Zahl der gelöschten Dateien zurück.
     */
    fun prune(referenced: Set<String>, keep: Set<String> = emptySet()): Int {
        val files = dir.listFiles()?.filter { it.isFile }?.associateBy { it.name } ?: return 0
        val stale = staleNames(files.keys, referenced, keep)
        return stale.count { files.getValue(it).delete() }
    }

    companion object {
        /** Dateiname auf dem Gerät: der SHA-256 des Serverpfads, ein Name kann den Ordner nie verlassen. */
        fun fileName(path: String): String =
            MessageDigest.getInstance("SHA-256").digest(path.toByteArray()).joinToString("") { "%02x".format(it) }

        /**
         * Welche der vorhandenen Dateien zu löschen sind: alle, deren Pfad keine Buchung nennt.
         * Nennt gar keine Buchung einen Beleg, bleibt alles stehen, denn dann ist der Speicher
         * womöglich noch nicht geladen.
         */
        fun staleNames(existing: Collection<String>, referenced: Set<String>, keep: Set<String> = emptySet()): List<String> {
            if (referenced.isEmpty()) return emptyList()
            val wanted = (referenced + keep).map(::fileName).toSet()
            return existing.filter { it !in wanted }
        }

        /**
         * Verkleinert ein Foto auf höchstens 2000 Pixel Kantenlänge und senkt die Qualität,
         * bis es in die Grenze von 2 MB passt. PDFs gehen unverändert durch.
         */
        fun prepare(data: ByteArray): ByteArray? {
            if (ReceiptPath.contentType(data) == "application/pdf") {
                return data.takeIf { it.size <= ReceiptPath.SIZE_LIMIT }
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
            if (bounds.outWidth <= 0) return null
            var sample = 1
            while (maxOf(bounds.outWidth, bounds.outHeight) / sample > 4000) sample *= 2
            val decoded = BitmapFactory.decodeByteArray(data, 0, data.size, BitmapFactory.Options().apply { inSampleSize = sample })
                ?: return null
            val scale = 2000f / maxOf(decoded.width, decoded.height)
            val bitmap = if (scale < 1f) {
                Bitmap.createScaledBitmap(decoded, (decoded.width * scale).toInt(), (decoded.height * scale).toInt(), true)
            } else decoded
            for (quality in listOf(80, 65, 50, 35)) {
                val out = ByteArrayOutputStream()
                bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
                if (out.size() <= ReceiptPath.SIZE_LIMIT) return out.toByteArray()
            }
            return null
        }
    }
}
