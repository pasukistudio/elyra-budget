package de.pasukistudio.elyrabudget.sync

import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import de.pasukistudio.elyrabudget.data.Currencies
import de.pasukistudio.elyrabudget.data.Row
import de.pasukistudio.elyrabudget.data.str
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import okhttp3.Request
import java.time.Instant
import java.time.OffsetDateTime

/** Ein Mitglied eines Bereichs, wie `AreaMember` in der iOS-App. */
data class AreaMember(
    val id: String,
    val name: String,
    val isOwner: Boolean,
    val isMe: Boolean,
    val joined: Instant?,
) {
    val title: String
        get() {
            val base = name.ifEmpty { Texts.s(R.string.sync_no_name) }
            return if (isMe) Texts.s(R.string.sync_member_you, base) else base
        }
}

/** Was die angemeldete Person mit einem Bereich im Konto tun darf (`AccountAreaStatus`). */
sealed interface AccountAreaStatus {
    data object Checking : AccountAreaStatus

    /** Darf ihn für alle löschen. */
    data class Owner(val others: Int) : AccountAreaStatus

    /** Darf ihn nur verlassen. */
    data object Member : AccountAreaStatus
    data object NotInAccount : AccountAreaStatus

    /** Auf diesem Gerät ist niemand angemeldet. */
    data object SignedOut : AccountAreaStatus

    /** Angemeldet, aber das Konto lässt sich nicht fragen, zum Beispiel offline. */
    data object Unknown : AccountAreaStatus

    companion object {
        /** Eine leere Liste heißt: Das Konto gibt der Person diesen Bereich nicht. */
        fun of(members: List<AreaMember>): AccountAreaStatus {
            val me = members.firstOrNull { it.isMe } ?: return NotInAccount
            return if (me.isOwner) Owner(members.size - 1) else Member
        }
    }
}

/** Die Wörter der Datenbank in verständliches Deutsch (`AccountSharingText.problem`). */
object SharingText {
    /** In einer Pause gehen die letzten Änderungen eines Mitglieds vor dem Verlassen nicht mehr hinaus. */
    fun leaving(area: String, status: SharingStatus?): String {
        val base = Texts.s(R.string.sharing_leave_message, area)
        if (status == null || !status.enforced || status.canSync) return base
        return base + " " + Texts.s(R.string.settings_leave_while_paused)
    }

    fun invitation(area: String, code: String): String =
        // Der Code bleibt im Text, falls der Link die App nicht öffnet.
        Texts.s(R.string.capture_invitation, area, InvitationLink.url(code), code)

    fun problem(message: String): String = when {
        message.contains("row-level security") -> Texts.s(R.string.sync_problem_invite_owner)
        message.contains("Could not find the function") -> Texts.s(R.string.sync_problem_server_missing)
        message.contains("invitation invalid or expired") -> Texts.s(R.string.sync_problem_code_invalid)
        else -> message
    }
}

/** Texte und Knöpfe zum Entfernen eines Bereichs, je nach Stand im Konto (`AccountRemovalText`). */
data class AccountRemovalText(val button: String, val confirm: String, val message: String) {
    companion object {
        /** Null, wo es von hier aus nichts zu entfernen gibt. */
        fun of(status: AccountAreaStatus, name: String, contents: String): AccountRemovalText? {
            val lost = Texts.s(R.string.sync_cannot_undo)
            return when (status) {
                AccountAreaStatus.Checking, AccountAreaStatus.Member -> null
                is AccountAreaStatus.Owner -> {
                    val shared = if (status.others == 0) "" else " " + Texts.s(R.string.sync_removal_others, status.others)
                    AccountRemovalText(
                        Texts.s(R.string.sync_removal_everywhere_button), Texts.s(R.string.sync_removal_everywhere_confirm),
                        Texts.s(R.string.sync_removal_owner, name, contents) + "$shared $lost",
                    )
                }
                AccountAreaStatus.NotInAccount -> AccountRemovalText(
                    Texts.s(R.string.sync_removal_button), Texts.s(R.string.sync_removal_confirm),
                    Texts.s(R.string.sync_removal_not_in_account, name, contents) + " $lost",
                )
                AccountAreaStatus.SignedOut -> AccountRemovalText(
                    Texts.s(R.string.sync_removal_button), Texts.s(R.string.sync_removal_confirm),
                    Texts.s(R.string.sync_removal_signed_out, contents) + " $lost",
                )
                AccountAreaStatus.Unknown -> AccountRemovalText(
                    Texts.s(R.string.sync_removal_device_button), Texts.s(R.string.sync_removal_confirm),
                    Texts.s(R.string.sync_removal_unknown, name, contents),
                )
            }
        }
    }
}

/** Was eine Einladung vor dem Beitritt über den Bereich sagt (`InvitationPreview` in iOS). */
data class InvitationPreview(val name: String, val currency: String) {
    /** Der Name der Währung in der Sprache der App mit Zeichen; ein Code, den diese Version nicht kennt, bleibt, wie er ist. */
    val currencyTitle: String get() = Currencies.title(currency)

    companion object {
        /** Liest die Antwort von `invitation_preview`: eine Liste mit einer Zeile oder keiner. Alles andere ist null. */
        fun first(text: String): InvitationPreview? = runCatching {
            val row = (Json.parseToJsonElement(text) as JsonArray).firstOrNull()?.jsonObject ?: return null
            val name = row.str("name") ?: return null
            InvitationPreview(name, row.str("currency")?.takeIf { it.isNotEmpty() } ?: Currencies.DEFAULT)
        }.getOrNull()

        /**
         * Name und Währung des Bereichs hinter einem Code. Null, wenn der Code nicht stimmt, niemand angemeldet ist
         * oder der Server die Funktion noch nicht hat: Beitreten geht auch ohne vorher zu sehen. `rpc` bekommt den
         * bereinigten Code und liefert die Antwort des Servers.
         */
        suspend fun load(code: String, rpc: suspend (String) -> String): InvitationPreview? = try {
            first(rpc(Invitation.normalize(code)))
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            null
        }
    }
}

/** Wer einen Bereich teilt und wie man es beendet (`AreaMembers` und `AreaOwnership`). */
class SharingApi(private val backend: SupabaseBackend) {

    /** Leer für einen Bereich, den das Konto noch nicht hat. */
    suspend fun members(household: String, me: String): List<AreaMember> {
        val rows = backend.parseRows(
            backend.call {
                Request.Builder().url(backend.url("/rest/v1/household_members") {
                    addQueryParameter("select", "user_id,role,created_at")
                    addQueryParameter("household_id", "eq.$household")
                    addQueryParameter("order", "created_at")
                }).get().build()
            },
        )
        if (rows.isEmpty()) return emptyList()
        val ids = rows.mapNotNull { it.str("user_id") }
        val profiles = backend.parseRows(
            backend.call {
                Request.Builder().url(backend.url("/rest/v1/profiles") {
                    addQueryParameter("select", "id,display_name")
                    addQueryParameter("id", "in.(${ids.joinToString(",")})")
                }).get().build()
            },
        )
        return AreaMembersMapping.members(rows, profiles, me)
    }

    /** Name und Währung des Bereichs hinter einem Code; null ohne Antwort (siehe [InvitationPreview.load]). */
    suspend fun invitationPreview(code: String): InvitationPreview? = InvitationPreview.load(code) { normalized ->
        backend.call {
            Request.Builder().url(backend.url("/rest/v1/rpc/invitation_preview"))
                .post(backend.body(buildJsonObject { put("code", JsonPrimitive(normalized)) })).build()
        }
    }

    /** Entfernt jemand anderen, oder sich selbst beim Verlassen. */
    suspend fun remove(user: String, household: String) {
        // Die Zugriffsregeln lehnen still ab, deshalb fragen, was gelöscht wurde.
        val removed = backend.parseRows(
            backend.call {
                Request.Builder().url(backend.url("/rest/v1/household_members") {
                    addQueryParameter("household_id", "eq.$household")
                    addQueryParameter("user_id", "eq.$user")
                    addQueryParameter("select", "user_id")
                }).header("Prefer", "return=representation").delete().build()
            },
        )
        if (removed.isEmpty()) throw AreaMemberError()
    }

    suspend fun handOver(household: String, successor: String) {
        backend.call {
            Request.Builder().url(backend.url("/rest/v1/rpc/transfer_household"))
                .post(backend.body(buildJsonObject {
                    put("household", JsonPrimitive(household))
                    put("successor", JsonPrimitive(successor))
                })).build()
        }
    }

    suspend fun status(household: String, me: String?): AccountAreaStatus {
        if (me == null) return AccountAreaStatus.SignedOut
        return try {
            AccountAreaStatus.of(members(household, me))
        } catch (error: kotlinx.coroutines.CancellationException) {
            throw error
        } catch (error: Exception) {
            AccountAreaStatus.Unknown
        }
    }

    /**
     * Löscht den Bereich im Konto in der Reihenfolge von [AreaDeletionOrder]; die Belegdateien
     * gehen über denselben Weg wie beim Löschen des Kontos (mit Fortschrittsprüfung).
     */
    suspend fun deleteInAccount(household: String) {
        val params = buildJsonObject { put("household", JsonPrimitive(household)) }
        suspend fun rpc(name: String) = backend.call {
            Request.Builder().url(backend.url("/rest/v1/rpc/$name")).post(backend.body(params)).build()
        }
        AreaDeletionOrder.run(
            deleteNoted = {
                try {
                    rpc("delete_household_noted"); true
                } catch (error: HttpFailure) {
                    // Der Server kennt die Funktion noch nicht.
                    if (error.code == "PGRST202") false else throw error
                }
            },
            mayDelete = { rpc("can_delete_household").trim() == "true" },
            deleteFiles = { backend.deleteReceiptsOf(household) },
            deleteArea = { rpc("delete_household") },
            finish = { rpc("finish_household_deletion") },
        )
    }
}

/**
 * In welcher Reihenfolge ein Bereich und seine Belegdateien gehen (wie `AreaDeletionOrder` in iOS).
 * Mit `delete_household_noted` verschwindet zuerst der Bereich, der Server merkt sich die Dateien;
 * ein Fehler danach lässt den Bereich trotzdem gelöscht. Ein älterer Server kennt das nicht: dann
 * zuerst die Dateien, dann der Bereich.
 */
object AreaDeletionOrder {
    suspend fun run(
        deleteNoted: suspend () -> Boolean,
        mayDelete: suspend () -> Boolean,
        deleteFiles: suspend () -> Unit,
        deleteArea: suspend () -> Unit,
        finish: suspend () -> Unit,
    ) {
        if (deleteNoted()) {
            try {
                deleteFiles()
                finish()
            } catch (error: kotlinx.coroutines.CancellationException) {
                throw error
            } catch (error: Exception) {
                // Der Bereich ist ohnehin weg; der Merkzettel des Servers nennt die übrigen Dateien.
            }
            return
        }
        if (!mayDelete()) throw AreaOwnershipError()
        deleteFiles()
        deleteArea()
    }
}

class AreaMemberError : Exception(Texts.s(R.string.sync_member_error))

class AreaOwnershipError : Exception(Texts.s(R.string.sync_ownership_error))

object AreaMembersMapping {
    fun members(rows: List<Row>, profiles: List<Row>, me: String): List<AreaMember> {
        val names = profiles.mapNotNull { p -> p.str("id")?.let { it.lowercase() to p.str("display_name").orEmpty() } }.toMap()
        return rows.mapNotNull { row ->
            val id = row.str("user_id") ?: return@mapNotNull null
            AreaMember(
                id = id,
                name = names[id.lowercase()].orEmpty(),
                isOwner = row.str("role") == "owner",
                isMe = id.equals(me, ignoreCase = true),
                joined = parseTimestamp(row.str("created_at")),
            )
        }
    }

    /** Postgres schreibt etwa `2026-12-01T10:00:00.123456+00:00`. */
    fun parseTimestamp(text: String?): Instant? {
        if (text.isNullOrBlank()) return null
        return runCatching { OffsetDateTime.parse(text).toInstant() }.getOrNull()
            ?: runCatching { Instant.parse(text) }.getOrNull()
    }
}
