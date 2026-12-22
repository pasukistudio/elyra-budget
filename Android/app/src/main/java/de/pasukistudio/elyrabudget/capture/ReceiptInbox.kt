package de.pasukistudio.elyrabudget.capture

import android.content.ContentResolver
import android.content.Context
import android.net.Uri
import de.pasukistudio.elyrabudget.sync.ReceiptPath
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.UUID

/** Geteilte Belege, bis ihr Editor geschlossen ist. Sie überstehen so auch, dass die App beendet wird. */
class ReceiptInbox(private val directory: File) {
    /** Legt einen Beleg ab: ganz oder gar nicht. Wirft, wenn schon zu viele warten. */
    @Synchronized
    fun add(data: ByteArray, now: Long = System.currentTimeMillis()): File {
        directory.mkdirs()
        if (files().size >= MAX_WAITING) throw IOException("Zu viele wartende Belege")
        // Die Zeit vorn hält die Reihenfolge. Der Name kommt nie von der fremden App.
        val name = "%015d-%s".format(java.util.Locale.ROOT, now, UUID.randomUUID())
        val temp = File(directory, ".$name")
        try {
            temp.writeBytes(data)
            val file = File(directory, name)
            if (!temp.renameTo(file)) throw IOException("Beleg nicht abgelegt")
            return file
        } finally {
            temp.delete()
        }
    }

    /** Die wartenden Belege, älteste zuerst. */
    fun files(): List<File> = directory.listFiles { file -> file.isFile && !file.name.startsWith(".") }.orEmpty().sortedBy { it.name }

    /** Entfernt einen Beleg aus [files]; andere Dateien rührt es nicht an. */
    fun remove(file: File) {
        if (file.parentFile == directory) file.delete()
    }

    companion object {
        const val MAX_WAITING = 10
        /** Ein Foto aus der Kamera passt; mehr gehört nicht in eine Buchung. */
        const val MAX_BYTES = 25 * 1024 * 1024

        /**
         * Liest, was eine andere App geteilt hat; null, wenn es kein Bild und kein PDF ist oder zu groß. Nur Inhalte
         * fremder Apps: Mit einem Verweis auf eine Datei dieser App bekäme sie eine, die ihr nicht gehört.
         */
        fun read(context: Context, uri: Uri): ByteArray? {
            if (uri.scheme != ContentResolver.SCHEME_CONTENT) return null
            val authority = uri.authority.orEmpty().substringAfterLast('@')
            if (authority.isEmpty() || authority.startsWith(context.packageName)) return null
            return try {
                context.contentResolver.openInputStream(uri)?.use { limited(it) }?.takeIf(::isReceipt)
            } catch (error: Exception) {
                // Die fremde App entscheidet, was hier fliegt: fehlendes Recht, Datei weg, eigene Fehler.
                android.util.Log.w("Belege", "Geteilte Datei nicht lesbar", error)
                null
            }
        }

        /** Alles bis [MAX_BYTES], sonst null: Die Größe, die eine App nennt, muss nicht stimmen. */
        fun limited(stream: InputStream, limit: Int = MAX_BYTES): ByteArray? {
            val out = ByteArrayOutputStream()
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = stream.read(buffer)
                if (count < 0) return out.toByteArray()
                if (out.size() + count > limit) return null
                out.write(buffer, 0, count)
            }
        }

        /** Entscheidend ist der Inhalt, nicht der genannte Typ. */
        private fun isReceipt(data: ByteArray): Boolean {
            if (ReceiptPath.contentType(data) == "application/pdf") return true
            val bounds = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeByteArray(data, 0, data.size, bounds)
            return bounds.outWidth > 0 && bounds.outHeight > 0
        }
    }
}
