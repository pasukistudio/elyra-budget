package de.pasukistudio.elyrabudget.data

import androidx.annotation.StringRes
import de.pasukistudio.elyrabudget.R
import de.pasukistudio.elyrabudget.Texts
import java.time.LocalDate

/** Wiederholung von Fixkosten und Sparplänen; Rohwerte wie in der iOS-App. */
enum class Frequency(val raw: String, @StringRes private val titleRes: Int, val months: Int?) {
    DAILY("daily", R.string.editors_freq_daily, null),
    WEEKLY("weekly", R.string.editors_freq_weekly, null),
    MONTHLY("monthly", R.string.editors_freq_monthly, 1),
    QUARTERLY("quarterly", R.string.editors_freq_quarterly, 3),
    HALF_YEARLY("halfYearly", R.string.editors_freq_half_yearly, 6),
    YEARLY("yearly", R.string.editors_freq_yearly, 12);

    val title: String get() = Texts.s(titleRes)

    companion object {
        fun from(raw: String?) = entries.firstOrNull { it.raw == raw } ?: MONTHLY
    }
}

enum class Schedule(val raw: String, @StringRes private val titleRes: Int) {
    FIXED_DAY("fixedDay", R.string.editors_schedule_fixed_day),
    FIRST("firstDayOfMonth", R.string.editors_schedule_first),
    MIDDLE("middleOfMonth", R.string.editors_schedule_middle),
    LAST("lastDayOfMonth", R.string.editors_schedule_last);

    val title: String get() = Texts.s(titleRes)

    companion object {
        fun from(raw: String?) = entries.firstOrNull { it.raw == raw } ?: FIXED_DAY
    }
}

/** Datumsrechnung wie `RecurrenceCalendar` in der iOS-App. */
object Recurrence {
    fun first(anchor: LocalDate, frequency: Frequency, schedule: Schedule, dayOfMonth: Int): LocalDate {
        if (frequency.months == null) return anchor
        return scheduled(anchor, schedule, dayOfMonth)
    }

    fun next(after: LocalDate, frequency: Frequency, schedule: Schedule, dayOfMonth: Int): LocalDate =
        when (frequency) {
            Frequency.DAILY -> after.plusDays(1)
            Frequency.WEEKLY -> after.plusDays(7)
            else -> scheduled(after.plusMonths(frequency.months!!.toLong()), schedule, dayOfMonth)
        }

    fun scheduled(inMonth: LocalDate, schedule: Schedule, dayOfMonth: Int): LocalDate {
        val length = inMonth.lengthOfMonth()
        val day = when (schedule) {
            Schedule.FIRST -> 1
            Schedule.MIDDLE -> 15
            Schedule.LAST -> length
            Schedule.FIXED_DAY -> dayOfMonth.coerceIn(1, length)
        }
        return inMonth.withDayOfMonth(day)
    }

    /** Alle Termine bis einschließlich `end`, ab `lowerBound`. */
    fun dates(
        anchor: LocalDate,
        frequency: Frequency,
        schedule: Schedule,
        dayOfMonth: Int,
        lowerBound: LocalDate,
        end: LocalDate,
        accept: (LocalDate) -> Boolean = { true },
    ): List<LocalDate> {
        val result = mutableListOf<LocalDate>()
        var occurrence = first(anchor, frequency, schedule, dayOfMonth)
        var guard = 0
        while (occurrence <= end && guard < 5000) {
            if (occurrence >= lowerBound && accept(occurrence)) result += occurrence
            guard++
            occurrence = next(occurrence, frequency, schedule, dayOfMonth)
        }
        return result
    }
}

/** Übersprungene Termine, als "2026-12-01,2026-11-01" gespeichert. */
object Skipped {
    fun contains(stored: String, date: LocalDate) = stored.split(",").contains(date.toString())

    fun adding(stored: String, date: LocalDate): String = adding(stored, listOf(date))

    fun adding(stored: String, dates: List<LocalDate>): String =
        (stored.split(",").filter { it.isNotBlank() }.toSet() + dates.map { it.toString() }).sorted().joinToString(",")

    fun removing(stored: String, date: LocalDate): String =
        stored.split(",").filter { it.isNotBlank() && it != date.toString() }.joinToString(",")
}

/**
 * Der Kalendertag eines Termins, wie `OccurrenceDay` in der iOS-App.
 *
 * Termine liegen auf iOS als Zeitpunkt der Mitternacht in der Zone, in der sie angelegt wurden. In einer
 * Zone weiter westlich fällt dieser Zeitpunkt auf den Vorabend. Ein Zeitpunkt genau auf einer vollen
 * Stunde zwischen 13 und 23 Uhr zählt deshalb als die folgende Mitternacht, wenn eine Zone ihn so angelegt
 * haben kann. Alles andere behält seinen
 * Tag: Mitternacht der eigenen Zone, Vormittag, Mittag und Zeiten mit Minuten oder Sekunden.
 * Marker und IDs ändern sich dadurch für keinen dieser Fälle.
 */
object OccurrenceDay {
    fun of(instant: java.time.Instant, zone: java.time.ZoneId): LocalDate {
        val local = instant.atZone(zone)
        val wholeHour = local.minute == 0 && local.second == 0 && local.nano < 1_000_000
        // Nur wenn es eine Zone gibt, in der dieser Zeitpunkt die folgende Mitternacht war (höchstens UTC+13): Weit
        // nach Osten gereist ist ein Abend die Mitternacht einer Zone weit dahinter und zeigt schon den richtigen Tag.
        val madeElsewhere = local.offset.totalSeconds + (24 - local.hour) * 3600 <= EASTERNMOST_OFFSET
        return if (local.hour >= 13 && wholeHour && madeElsewhere) local.toLocalDate().plusDays(1) else local.toLocalDate()
    }

    /** UTC+13, Neuseeland im Sommer. Weiter östlich liegen nur wenige Inseln. */
    private const val EASTERNMOST_OFFSET = 13 * 3600

    /**
     * Der Tag, unter dem eine Buchung oder Einzahlung zählt: der Termin [occurrences], wenn [bookedAt] nach [of]
     * genau auf ihn fällt, sonst der Tag von [bookedAt] in [zone]. So bleibt eine automatische Buchung nach einem
     * Zonenwechsel in ihrem Monat. Der Vergleich ist nötig: Aufrundungen tragen ebenfalls einen Termin-Tag, aber
     * die echte Uhrzeit, und nach einer Datumsänderung kann der Termin ein anderer Tag sein.
     */
    fun ofBooking(bookedAt: java.time.Instant, zone: java.time.ZoneId, vararg occurrences: LocalDate?): LocalDate {
        val day = of(bookedAt, zone)
        return if (day in occurrences) day else bookedAt.atZone(zone).toLocalDate()
    }
}
