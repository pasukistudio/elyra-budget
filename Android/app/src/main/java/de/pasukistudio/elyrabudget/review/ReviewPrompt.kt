package de.pasukistudio.elyrabudget.review

/** Wann die App um eine Bewertung bittet; dieselben Schwellen wie in der iOS-App. */
object ReviewPrompt {
    const val MINIMUM_DAYS = 5
    const val MINIMUM_LAUNCHES = 5
    const val MINIMUM_TRANSACTIONS = 8
    const val DAYS_BETWEEN_REQUESTS = 120

    private const val DAY_MS = 86_400_000L

    /** `firstSeen` und `lastAsked` sind Millisekunden seit 1970; 0 heißt nie. */
    fun shouldAsk(launches: Int, transactions: Int, firstSeen: Long, lastAsked: Long, now: Long): Boolean {
        if (firstSeen <= 0 || now - firstSeen < MINIMUM_DAYS * DAY_MS) return false
        if (launches < MINIMUM_LAUNCHES || transactions < MINIMUM_TRANSACTIONS) return false
        return lastAsked == 0L || now - lastAsked >= DAYS_BETWEEN_REQUESTS * DAY_MS
    }
}
