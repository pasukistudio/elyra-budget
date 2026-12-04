package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.notify.NotificationPermission
import de.pasukistudio.elyrabudget.notify.NotificationPermission.ALLOWED
import de.pasukistudio.elyrabudget.notify.NotificationPermission.DENIED
import de.pasukistudio.elyrabudget.notify.NotificationPermission.NOT_ASKED
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertNotNull
import org.junit.Test

class NotificationPermissionTest {
    private fun state(
        enabled: Boolean, sdk: Int = 34, granted: Boolean = false, asked: Boolean = false, rationale: Boolean = false,
    ) = NotificationPermission.resolve(enabled, sdk, granted, asked, rationale)

    @Test fun allowedShowsNoHint() {
        assertEquals(ALLOWED, state(enabled = true, granted = true))
        assertNull(ALLOWED.hint)
    }

    @Test fun neverAskedOnAndroid13Asks() {
        assertEquals(NOT_ASKED, state(enabled = false))
        assertNotNull(NOT_ASKED.hint)
    }

    @Test fun deniedOnceAsksAgain() {
        assertEquals(NOT_ASKED, state(enabled = false, asked = true, rationale = true))
    }

    @Test fun deniedTwiceIsPermanent() {
        assertEquals(DENIED, state(enabled = false, asked = true, rationale = false))
    }

    @Test fun grantedButSwitchedOffInSystemIsDenied() {
        assertEquals(DENIED, state(enabled = false, granted = true, asked = true))
    }

    @Test fun beforeAndroid13OnlySettingsHelp() {
        assertEquals(DENIED, state(enabled = false, sdk = 32))
        assertEquals(ALLOWED, state(enabled = true, sdk = 32))
    }

    @Test fun deniedHintPointsToSystemSettings() {
        assert(DENIED.hint!!.contains("Systemeinstellungen"))
    }
}
