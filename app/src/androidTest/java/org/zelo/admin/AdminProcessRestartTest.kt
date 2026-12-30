package org.zelo.admin

import android.os.Process
import android.os.SystemClock
import android.provider.Settings
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assume.assumeTrue
import org.junit.Assert.*
import org.junit.Test
import java.io.File

/**
 * Three-phase test driven by the reviewed Z007 workflow on a fresh disposable AVD.
 * The harness proves process death before reboot, then separately proves reboot persistence.
 */
class AdminProcessRestartTest {
    private val context get() = InstrumentationRegistry.getInstrumentation().targetContext
    private val marker get() = File(context.filesDir, "z007-process-restart-marker")
    private fun requireDedicatedHarness() {
        assumeTrue(
            "requires the isolated reboot harness",
            InstrumentationRegistry.getArguments().getString("z007_reboot_harness") == "confirmed"
        )
    }

    @Test fun stageSessionAndPersistentLockoutBeforeHarnessKillsProcess() = runBlocking {
        requireDedicatedHarness()
        val admin = CaregiverAdmin.from(context)
        assertFalse("disposable AVD must start without a PIN", admin.hasPin())
        assertTrue(admin.enroll(charArrayOf('4', '8', '2', '6')))
        assertEquals(AuthResult.Authenticated, admin.authenticate(charArrayOf('4', '8', '2', '6')))
        assertTrue(admin.isSessionActive())
        repeat(4) {
            assertEquals(AuthResult.Invalid, admin.authenticate(charArrayOf('0', '0', '0', '0')))
        }
        assertTrue(admin.authenticate(charArrayOf('0', '0', '0', '0')) is AuthResult.Locked)
        assertTrue(admin.isSessionActive())
        val bootCount = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        assertTrue(bootCount >= 0)
        marker.writeText("${Process.myPid()}\n${SystemClock.elapsedRealtime()}\n$bootCount")
    }

    @Test fun verifyForceStoppedProcessRestartRetainsAttemptsButNotSession() = runBlocking {
        requireDedicatedHarness()
        assertTrue("missing stage marker", marker.isFile)
        val fields = marker.readText().trim().lines()
        assertEquals(3, fields.size)
        val oldPid = fields[0].toInt()
        fields[1].toLong() // old boot's monotonic timestamp; never compared across boots
        val stagedBootCount = fields[2].toInt()
        val currentBootCount = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        assertEquals("reboot must happen only after process-death proof", stagedBootCount, currentBootCount)
        assertNotEquals("instrumentation must run in a new process", oldPid, Process.myPid())

        val admin = CaregiverAdmin.from(context, maxFailures = 6, lockoutMs = { 5_000 })
        assertFalse("in-memory session must not survive process death", admin.isSessionActive())
        val firstFailure = admin.authenticate(charArrayOf('0', '0', '0', '0'))
        assertTrue("persisted lockout or failure count was lost", firstFailure is AuthResult.Locked)
        marker.appendText("\nprocess-restart-verified")
    }

    @Test fun verifyRebootRetainsAttemptsAndKeystoreButNotSession() = runBlocking {
        requireDedicatedHarness()
        assertTrue("missing stage marker", marker.isFile)
        val fields = marker.readText().trim().lines()
        assertEquals(4, fields.size)
        val stagedBootCount = fields[2].toInt()
        assertEquals("force-stop phase must complete before reboot", "process-restart-verified", fields[3])
        val currentBootCount = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        assertTrue("harness must reboot the disposable AVD", currentBootCount > stagedBootCount)

        val admin = CaregiverAdmin.from(context, maxFailures = 6, lockoutMs = { 5_000 })
        assertFalse("in-memory session must not survive reboot", admin.isSessionActive())
        val persistedFailure = admin.authenticate(charArrayOf('0', '0', '0', '0'))
        assertTrue("lockout/failure count or Keystore verifier was lost", persistedFailure is AuthResult.Locked)
        val retryAfter = (persistedFailure as AuthResult.Locked).retryAfterMs
        assertTrue(retryAfter in 1..CaregiverAdmin.MAX_LOCKOUT_MS)
        delay(retryAfter + 25)
        assertEquals(AuthResult.Authenticated, admin.authenticate(charArrayOf('4', '8', '2', '6')))
        assertTrue("Keystore verifier did not authenticate after restart", admin.isSessionActive())
        admin.endSession()
        marker.delete()
    }
}
