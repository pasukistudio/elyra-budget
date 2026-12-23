package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.data.DeterministicId
import de.pasukistudio.elyrabudget.data.F
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.time.LocalDate
import java.time.ZoneId
import java.util.Locale

/** Absicherungen zu #498 und #508. */
class LogoutAndLocaleTest {
    @Test
    fun signingOutEndsOnlyThisSession() {
        val stub = StubbedAuth()
        runBlocking { stub.auth.signOut() }
        val logout = stub.requests.single { it.encodedPath == "/auth/v1/logout" }
        assertEquals("local", logout.queryParameter("scope"))
    }

    @Test
    fun aNonGregorianLocaleChangesNoDayStringsOrIds() {
        val day = LocalDate.of(2026, 12, 1)
        val moment = day.atStartOfDay(ZoneId.of("Europe/Berlin")).toInstant()
        fun values() = listOf(
            F.day(day).toString(), F.date(day.toString()).toString(), F.timestamp(moment).toString(),
            DeterministicId.marker("abc", day), DeterministicId.allocation("abc", day),
        )
        val before = Locale.getDefault()
        try {
            Locale.setDefault(Locale.GERMANY)
            val expected = values()
            for (tag in listOf("th-TH-u-ca-buddhist", "ar-u-nu-arab", "ja-JP-u-ca-japanese")) {
                Locale.setDefault(Locale.forLanguageTag(tag))
                assertEquals(tag, expected, values())
            }
        } finally {
            Locale.setDefault(before)
        }
    }
}
