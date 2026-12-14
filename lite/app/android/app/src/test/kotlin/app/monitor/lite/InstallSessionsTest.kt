package app.monitor.lite

import java.io.IOException
import org.junit.Assert.*
import org.junit.Test

class InstallSessionsTest {
    @Test fun reclaimOnlyInactiveSelfUpdatesAndProtectRecentPrompts() {
        val old = 7 * 3600_000L
        assertTrue(canRetireInstall("app", "app", false, false, null))
        assertTrue(canRetireInstall("app", "app", false, true, old))
        assertFalse(canRetireInstall("app", "app", false, true, null))
        assertFalse(canRetireInstall("app", "app", false, true, 60_000L))
        assertFalse(canRetireInstall("app", "app", true, false, old))
        assertFalse(canRetireInstall("app", "app", true, true, old))
        assertFalse(canRetireInstall("app", "other", false, false, old))
        assertFalse(canRetireInstall("app", null, false, false, old))
    }

    @Test fun failedStagingReleasesItsSlotAndPreservesTheCause() {
        val abandoned = mutableListOf<Int>()
        val failure = IOException("out of space")
        val error = assertThrows(IOException::class.java) {
            stageInstall(42, { abandoned.add(it) }) { throw failure }
        }
        assertSame(failure, error)
        var committed = false
        stageInstall(43, { abandoned.add(it) }) { committed = true }
        assertTrue(committed)
        assertEquals(listOf(42), abandoned)
    }
}
