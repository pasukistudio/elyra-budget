package de.pasukistudio.elyrabudget

import de.pasukistudio.elyrabudget.sync.deleteAccountWithFiles
import de.pasukistudio.elyrabudget.sync.leaveDeletedAccount
import kotlinx.coroutines.test.runTest
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Assert.fail
import org.junit.Test

class AccountDeletionTest {
    @Test
    fun theAccountGoesBeforeItsFiles() = runTest {
        val steps = mutableListOf<String>()
        val complete = deleteAccountWithFiles(
            households = { steps += "read"; listOf("a", "b") },
            deleteAccount = { steps += "account" },
            deleteFiles = { steps += "files $it" },
            finish = { steps += "finish" },
        )
        assertTrue(complete)
        assertEquals(listOf("read", "account", "files a", "files b", "finish"), steps)
    }

    @Test
    fun nothingIsTouchedIfTheAccountCannotBeDeleted() = runTest {
        var touched = false
        try {
            deleteAccountWithFiles(
                households = { listOf("a") },
                deleteAccount = { throw IllegalStateException("offline") },
                deleteFiles = { touched = true },
                finish = { touched = true },
            )
            fail("The failure must reach the caller")
        } catch (_: IllegalStateException) {
        }
        assertFalse(touched)
    }

    @Test
    fun aFileThatStaysKeepsTheServersNote() = runTest {
        val attempted = mutableListOf<String>()
        var finished = false
        val logged = mutableListOf<String>()
        val complete = deleteAccountWithFiles(
            households = { listOf("a", "b") },
            deleteAccount = {},
            deleteFiles = { attempted += it; if (it == "a") throw RuntimeException("403") },
            finish = { finished = true },
            log = { logged += it },
        )
        assertFalse(complete)
        assertFalse(finished)
        assertEquals(listOf("a", "b"), attempted)
        assertEquals(1, logged.size)
    }

    @Test
    fun afterTheDeletionOnlyTheAccountStateGoes() = runTest {
        val steps = mutableListOf<String>()
        leaveDeletedAccount(
            forgetSyncState = { steps += "sync state" },
            signOut = { steps += "sign out" },
            forgetDataOwner = { steps += "owner" },
        )
        assertEquals(listOf("sync state", "sign out", "owner"), steps)
    }

    @Test
    fun aFailedLocalSignOutDoesNotKeepTheDeviceTiedToTheDeletedAccount() = runTest {
        val steps = mutableListOf<String>()
        leaveDeletedAccount(
            forgetSyncState = { steps += "sync state" },
            signOut = { throw IllegalStateException("session already gone") },
            forgetDataOwner = { steps += "owner" },
        )
        assertEquals(listOf("sync state", "owner"), steps)
    }
}
