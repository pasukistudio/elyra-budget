package de.pasukistudio.elyrabudget.sync

/** Der Link einer Einladung. Er trägt nur den Code; beitreten muss die Person immer selbst. */
object InvitationLink {
    /** Genau der Link, den [url] baut: keine andere Seite, kein Port, kein Name, keine weiteren Angaben. */
    private val pattern = Regex("https://(?i:pasukistudio\\.de)/budget/join/\\?code=([A-HJ-NP-Z2-9]{12})")

    fun url(code: String): String = "https://pasukistudio.de/budget/join/?code=" + Invitation.normalize(code)

    /** Der Code des Links, null für alles andere. */
    fun code(link: String): String? = pattern.matchEntire(link)?.groupValues?.get(1)
}
