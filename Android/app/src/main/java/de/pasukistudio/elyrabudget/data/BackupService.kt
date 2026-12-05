package de.pasukistudio.elyrabudget.data

import de.pasukistudio.elyrabudget.AppSettings
import java.time.ZoneId

/** Verbindet das Sicherungsformat mit dem Speicher, den Belegen und den Einstellungen des Geräts. */
class BackupService(
    private val store: RowStore,
    private val receipts: ReceiptStore,
    private val settings: AppSettings,
    private val zone: () -> ZoneId = { ZoneId.systemDefault() },
) {
    fun export(): ByteArray {
        val values = settings.values.value
        return BackupCodec.export(
            store = store,
            receipt = receipts::read,
            profile = BackupProfile(values.name, values.appearance, values.accent, values.customHex, values.currency, BackupNotifications.of(settings.notifications.values.value)),
            zone = zone(),
        )
    }

    /** Prüft die Datei, ohne etwas zu ändern. Wirft `BackupException` bei einer ungültigen Datei. */
    fun check(data: ByteArray): BackupPlan = BackupCodec.parse(data, zone(), shrink = ReceiptStore::prepare)

    /** Ersetzt alle lokalen Daten durch die Sicherung. */
    fun restore(plan: BackupPlan) {
        try {
            BackupCodec.apply(plan, store)
        } catch (error: Exception) {
            throw BackupException.saveFailed(error.message)
        }
        receipts.clear()
        for ((path, data) in plan.receipts) receipts.write(path, data)
        plan.profile?.let { profile ->
            settings.update { copy(name = profile.name, appearance = profile.appearance, accent = profile.accent, customHex = profile.customHex, currency = profile.currency ?: currency) }
            settings.notifications.update { profile.notifications.applyTo(this) }
        }
    }
}
