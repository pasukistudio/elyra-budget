package de.pasukistudio.elyrabudget

import androidx.compose.ui.graphics.Color
import de.pasukistudio.elyrabudget.ui.DesignContrast
import de.pasukistudio.elyrabudget.ui.DonutSector
import de.pasukistudio.elyrabudget.ui.EditorValues
import de.pasukistudio.elyrabudget.ui.Icons2
import de.pasukistudio.elyrabudget.ui.Presets
import de.pasukistudio.elyrabudget.ui.axisAmount
import de.pasukistudio.elyrabudget.ui.axisTicks
import de.pasukistudio.elyrabudget.ui.onColor
import java.math.BigDecimal
import java.util.Locale
import kotlin.math.PI
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Bausteine: Kontrast, Symbole, Diagramme und die Verwerfen-Frage. */
class DesignTest {
    private val colors = Presets.all.map { Color(0xFF000000 or it.second.drop(1).toLong(16)) } +
        listOf(0xFF1D5C43, 0xFF34A87A, 0xFF30D158, 0xFF5E5CE6, 0xFFFFFF00, 0xFF000000, 0xFFFFFFFF).map { Color(it) }

    @Test
    fun readableReachesTheContrast() {
        for (color in colors) for (dark in listOf(false, true)) {
            val text = DesignContrast.readable(color, dark)
            assertTrue("$color page dark=$dark", DesignContrast.ratio(text, DesignContrast.page(dark)) >= 4.5)
            assertTrue("$color card dark=$dark", DesignContrast.ratio(text, DesignContrast.card(dark)) >= 4.5)
        }
        // Was schon lesbar ist, bleibt unverändert.
        assertEquals(Color(0xFF1D5C43), DesignContrast.readable(Color(0xFF1D5C43), dark = false))
    }

    @Test
    fun onColorPicksTheBetterOne() {
        assertEquals(Color.White, Color(0xFF1D5C43).onColor)
        assertEquals(Color(0xFF141414), Color(0xFFFF9500).onColor)
        for (color in colors) assertTrue("$color", DesignContrast.ratio(color.onColor, color) >= 4.0)
    }

    @Test
    fun brandColourAdaptsWhereverItWasChosen() {
        assertEquals("#34A87A", Presets.adaptive("#1D5C43", dark = true))
        assertEquals("#34A87A", Presets.adaptive("1d5c43", dark = true))
        assertEquals("#1D5C43", Presets.adaptive("#1D5C43", dark = false))
        assertEquals("#FF9500", Presets.adaptive("#FF9500", dark = true))
        val custom = AppSettings.Values(accent = "custom", customHex = "#1D5C43")
        assertEquals("#34A87A", Presets.accentHex(custom, dark = true))
        assertEquals("#34A87A", Presets.accentHex(AppSettings.Values(accent = "blue"), dark = true))
    }

    @Test
    fun symbolsOfTheIosAppAreKnown() {
        val names = listOf(
            "archivebox", "arrow.counterclockwise", "arrow.down.left", "arrow.up.arrow.down", "arrow.up.right", "arrow.uturn.backward",
            "banknote.fill", "calendar", "calendar.badge.clock", "chart.pie", "chart.pie.fill", "chart.xyaxis.line", "checkmark",
            "checkmark.circle.fill", "chevron.down", "chevron.left", "chevron.right", "doc.richtext", "doc.viewfinder",
            "exclamationmark.triangle.fill", "gauge.with.dots.needle.67percent", "list.bullet", "list.bullet.rectangle", "minus.circle.fill",
            "paperclip", "pencil", "person.2.fill", "person.crop.circle", "plus", "rectangle.3.group", "repeat", "slider.horizontal.3",
            "sparkles", "square.and.arrow.down", "square.and.arrow.up", "square.grid.2x2", "trash", "tray.full.fill", "xmark",
        )
        assertEquals(emptyList<String>(), names.filter { Icons2.find(it) == null })
    }

    @Test
    fun axisHasRoundStepsAndCoversTheValues() {
        assertEquals(listOf(0.0, 500.0, 1000.0, 1500.0, 2000.0), axisTicks(listOf(1200.0, 1980.0)))
        assertEquals(listOf(0.0, 1.0), axisTicks(emptyList()))
        assertEquals(listOf(0.0, 1.0), axisTicks(listOf(0.0, Double.NaN)))
        for (values in listOf(listOf(0.03), listOf(-40.0, 310.0), listOf(12_345_678.0), listOf(-5.0))) {
            val ticks = axisTicks(values)
            assertTrue("$values: $ticks", ticks.first() <= minOf(0.0, values.min()) && ticks.last() >= maxOf(0.0, values.max()))
            assertTrue("$values: $ticks", ticks.size in 2..7 && 0.0 in ticks)
        }
        assertEquals("1.500", axisAmount(1500.0, Locale.GERMANY))
        assertEquals("1,500", axisAmount(1500.0, Locale.US))
    }

    @Test
    fun donutSectorsStayInsideTheirAngle() {
        for (sweep in listOf(0.0001, 0.01, 0.2, 1.0, PI, 6.0, 2 * PI)) {
            val sector = DonutSector.of(0.0, sweep, inner = 60.0, outer = 100.0, gap = 2.0, corner = 4.0)
            for (value in listOf(sector.innerStart, sector.innerSweep, sector.outerStart, sector.outerSweep)) assertTrue("$sweep", value.isFinite())
            assertTrue("$sweep", sector.innerStart >= 0 && sector.innerStart + sector.innerSweep <= sweep + 1e-9)
            assertTrue("$sweep", sector.outerSweep > 0 && sector.outerStart + sector.outerSweep <= sweep + 1e-9)
            assertTrue("$sweep", sector.outerRadius + sector.corner <= 100.0 + 1e-9 && sector.innerRadius - sector.corner >= 60.0 - 1e-9)
        }
    }

    @Test
    fun editorValuesIgnoreWhatIsNotSaved() {
        assertEquals(EditorValues("Miete", null), EditorValues(" Miete ", ""))
        assertEquals(EditorValues(EditorValues.amount("")), EditorValues(EditorValues.amount("0,00")))
        assertEquals(EditorValues(EditorValues.amount("12,5")), EditorValues(EditorValues.amount("12,50")))
        assertNotEquals(EditorValues(EditorValues.amount("12,5")), EditorValues(EditorValues.amount("12,51")))
        assertNotEquals(EditorValues(EditorValues.amount("")), EditorValues(EditorValues.amount("1,2,3")))
        assertNotEquals(EditorValues("a", true), EditorValues("a", false))
    }
}
