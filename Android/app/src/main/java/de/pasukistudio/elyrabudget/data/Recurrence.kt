package de.pasukistudio.elyrabudget.data

import java.time.LocalDate

/** Wiederholung von Fixkosten und Sparplänen; Rohwerte wie in der iOS-App. */
enum class Frequency(val raw: String, val title: String, val months: Int?) {
    DAILY("daily", "Täglich", null),
    WEEKLY("weekly", "Wöchentlich", null),
    MONTHLY("monthly", "Monatlich", 1),
    QUARTERLY("quarterly", "Vierteljährlich", 3),
    HALF_YEARLY("halfYearly", "Halbjährlich", 6),
    YEARLY("yearly", "Jährlich", 12);

    companion object {
        fun from(raw: String?) = entries.firstOrNull { it.raw == raw } ?: MONTHLY
    }
}

enum class Schedule(val raw: String, val title: String) {
    FIXED_DAY("fixedDay", "Festes Datum"),
    FIRST("firstDayOfMonth", "Erster Tag des Monats"),
    MIDDLE("middleOfMonth", "Mitte des Monats"),
    LAST("lastDayOfMonth", "Letzter Tag des Monats");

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

    fun adding(stored: String, date: LocalDate): String =
        (stored.split(",").filter { it.isNotBlank() }.toSet() + date.toString()).sorted().joinToString(",")
}

/**
 * Der Kalendertag eines Termins, wie `OccurrenceDay` in der iOS-App.
 *
 * Termine liegen auf iOS als Zeitpunkt der Mitternacht in der Zone, in der sie angelegt wurden. In einer
 * Zone weiter westlich fällt dieser Zeitpunkt auf den Vorabend. Ein Zeitpunkt genau auf einer vollen
 * Stunde zwischen 13 und 23 Uhr zählt deshalb als die folgende Mitternacht. Alles andere behält seinen
 * Tag: Mitternacht der eigenen Zone, Vormittag, Mittag und Zeiten mit Minuten oder Sekunden.
 * Marker und IDs ändern sich dadurch für keinen dieser Fälle.
 */
object OccurrenceDay {
    fun of(instant: java.time.Instant, zone: java.time.ZoneId): LocalDate {
        val local = instant.atZone(zone)
        val wholeHour = local.minute == 0 && local.second == 0 && local.nano < 1_000_000
        return if (local.hour >= 13 && wholeHour) local.toLocalDate().plusDays(1) else local.toLocalDate()
    }
}
