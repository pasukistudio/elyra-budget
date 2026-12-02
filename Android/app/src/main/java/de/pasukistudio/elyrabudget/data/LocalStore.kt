package de.pasukistudio.elyrabudget.data

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject

/** Was der Abgleich und die App vom lokalen Speicher brauchen. */
interface RowStore {
    fun all(table: Table, household: String? = null): List<Row>
    fun get(table: Table, id: String): Row?
    fun put(table: Table, row: Row)
    fun delete(table: Table, id: String)
    fun <T> transaction(block: () -> T): T
}

/**
 * Lokale Kopie als Zeilen, genau so wie sie der Server führt. Die App läuft
 * damit ohne Netz, und der Abgleich muss nichts umrechnen.
 */
class LocalStore(context: Context, name: String = "elyra.db") : RowStore {
    private val helper = object : SQLiteOpenHelper(context, name, null, 1) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL(
                "CREATE TABLE rows (tbl TEXT NOT NULL, id TEXT NOT NULL, household_id TEXT, " +
                    "json TEXT NOT NULL, PRIMARY KEY (tbl, id))",
            )
            db.execSQL("CREATE INDEX rows_household ON rows (tbl, household_id)")
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }

    private val db: SQLiteDatabase get() = helper.writableDatabase
    private val json = Json

    private val _version = MutableStateFlow(0L)

    /** Ändert sich nach jedem Schreiben; die Oberfläche liest dann neu. */
    val version: StateFlow<Long> = _version

    override fun all(table: Table, household: String?): List<Row> {
        val cursor = if (household == null) {
            db.rawQuery("SELECT json FROM rows WHERE tbl = ?", arrayOf(table.raw))
        } else {
            db.rawQuery("SELECT json FROM rows WHERE tbl = ? AND household_id = ?", arrayOf(table.raw, household))
        }
        return cursor.use {
            buildList { while (it.moveToNext()) add(json.decodeFromString<JsonObject>(it.getString(0))) }
        }
    }

    override fun get(table: Table, id: String): Row? =
        db.rawQuery("SELECT json FROM rows WHERE tbl = ? AND id = ?", arrayOf(table.raw, id)).use {
            if (it.moveToFirst()) json.decodeFromString<JsonObject>(it.getString(0)) else null
        }

    override fun put(table: Table, row: Row) {
        val values = ContentValues().apply {
            put("tbl", table.raw)
            put("id", row.id())
            put("household_id", row.str(table.householdColumn))
            put("json", json.encodeToString(JsonObject.serializer(), JsonObject(row)))
        }
        db.insertWithOnConflict("rows", null, values, SQLiteDatabase.CONFLICT_REPLACE)
        if (!db.inTransaction()) _version.value++
    }

    override fun delete(table: Table, id: String) {
        db.delete("rows", "tbl = ? AND id = ?", arrayOf(table.raw, id))
        if (!db.inTransaction()) _version.value++
    }

    override fun <T> transaction(block: () -> T): T {
        if (db.inTransaction()) return block()
        db.beginTransaction()
        try {
            val result = block()
            db.setTransactionSuccessful()
            return result
        } finally {
            db.endTransaction()
            _version.value++
        }
    }

    /** Entfernt alles; für „Konto-Daten vom Gerät löschen“. */
    fun clear() {
        db.delete("rows", null, null)
        _version.value++
    }
}
