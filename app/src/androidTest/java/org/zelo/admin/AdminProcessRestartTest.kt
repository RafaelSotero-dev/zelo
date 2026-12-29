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
 * Two-phase test driven by scripts/run-admin-process-restart-test.sh on a fresh disposable AVD.
 * Phase two runs only after the harness force-stops both app packages and reboots that AVD.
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

    @Test fun verifyProcessRestartRetainsAttemptsAndKeystoreButNotSession() = runBlocking {
        requireDedicatedHarness()
        assertTrue("missing stage marker", marker.isFile)
        val fields = marker.readText().trim().lines()
        assertEquals(3, fields.size)
        fields[0].toInt() // recorded old process id; it is metadata only and never targeted by host tools
        fields[1].toLong() // old boot's monotonic timestamp; never compared across boots
        val stagedBootCount = fields[2].toInt()
        val currentBootCount = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        assertTrue("harness must reboot the disposable AVD", currentBootCount > stagedBootCount)

        val admin = CaregiverAdmin.from(context, maxFailures = 6, lockoutMs = { 5_000 })
        assertFalse("in-memory session must not survive process death", admin.isSessionActive())
        val firstFailure = admin.authenticate(charArrayOf('0', '0', '0', '0'))
        assertTrue("persisted lockout or failure count was lost", firstFailure is AuthResult.Locked)
        val firstDelay = (firstFailure as AuthResult.Locked).retryAfterMs
        assertTrue(firstDelay in 1..CaregiverAdmin.MAX_LOCKOUT_MS)
        delay(firstDelay + 25)

        val secondFailure = admin.authenticate(charArrayOf('0', '0', '0', '0'))
        assertTrue("failure count did not survive process/reboot", secondFailure is AuthResult.Locked)
        val secondDelay = (secondFailure as AuthResult.Locked).retryAfterMs
        assertTrue(secondDelay in 1..CaregiverAdmin.MAX_LOCKOUT_MS)
        delay(secondDelay + 25)

        assertEquals(AuthResult.Authenticated, admin.authenticate(charArrayOf('4', '8', '2', '6')))
        assertTrue("Keystore verifier did not authenticate after restart", admin.isSessionActive())
        admin.endSession()
        marker.delete()
    }
}
