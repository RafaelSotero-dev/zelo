package org.zelo.admin

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import android.content.Context
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.Assert.assertEquals
import android.os.SystemClock

@RunWith(AndroidJUnit4::class)
class KeystorePinVerifierTest {
    private val context get() = ApplicationProvider.getApplicationContext<Context>()

    @Test fun persistsOnlyVerifierAndFailsClosedWhenKeyIsLost() {
        context.deleteSharedPreferences("caregiver_admin")
        val verifier = KeystorePinVerifier(context)
        assertFalse(verifier.isConfigured())
        verifier.set("4826".toCharArray())
        assertTrue(verifier.isConfigured())
        assertTrue(KeystorePinVerifier(context).matches("4826".toCharArray()))
        assertFalse(verifier.matches("0000".toCharArray()))
        assertEquals(PinVerification.Valid, verifier.verify("4826".toCharArray()))
        context.getSharedPreferences("caregiver_admin", Context.MODE_PRIVATE).all.values.forEach {
            assertFalse(it.toString().contains("4826"))
        }
        val store = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.deleteEntry("org.zelo.admin.pin.hmac.v1")
        assertFalse(KeystorePinVerifier(context).matches("4826".toCharArray()))
        assertEquals(PinVerification.KeyUnavailable, KeystorePinVerifier(context).verify("4826".toCharArray()))
        assertEquals(AuthResult.RecoveryRequired, CaregiverAdmin(
            AndroidMonotonicClock, KeystorePinVerifier(context), SharedPreferencesFailureStateStore(context)
        ).authenticate("4826".toCharArray()))
        assertTrue("Existing verifier must remain intact", context
            .getSharedPreferences("caregiver_admin", Context.MODE_PRIVATE).contains("pin_verifier"))
    }

    @Test fun attemptStatePersistsAcrossInstancesAndClearsOnElapsedDiscontinuity() {
        context.deleteSharedPreferences("caregiver_attempt_state")
        val now = SystemClock.elapsedRealtime()
        val storeA = SharedPreferencesFailureStateStore(context)
        storeA.transact(now) { FailureState(4, now + 30_000, now, it.bootCount) }
        val loaded = SharedPreferencesFailureStateStore(context).load(now + 1)
        assertEquals(4, loaded.failures)
        assertEquals(now + 30_000, loaded.lockedUntilElapsed)
        context.getSharedPreferences("caregiver_attempt_state", Context.MODE_PRIVATE)
            .edit().putInt("boot_count", loaded.bootCount - 1).commit()
        val afterReboot = SharedPreferencesFailureStateStore(context).load(1)
        assertEquals(0, afterReboot.failures)
        assertNull(afterReboot.lockedUntilElapsed)
    }

    @Test fun authenticatedPinChangeUsesKeystoreAndReplacesBothVerifierValues() {
        context.deleteSharedPreferences("caregiver_admin")
        val store = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.deleteEntry("org.zelo.admin.pin.hmac.v1")
        val verifier = KeystorePinVerifier(context)
        val admin = CaregiverAdmin(
            AndroidMonotonicClock, verifier, SharedPreferencesFailureStateStore(context)
        )
        assertTrue(admin.enroll("4826".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("4826".toCharArray()))
        assertTrue(admin.changePinInSession("7391".toCharArray()))
        assertEquals(PinVerification.Invalid, verifier.verify("4826".toCharArray()))
        assertEquals(PinVerification.Valid, verifier.verify("7391".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("7391".toCharArray()))
        assertFalse(admin.authenticate("4826".toCharArray()) == AuthResult.Authenticated)
    }

    @Test fun sharedPreferencesAttemptTransactionsSerializeInstancesInProcess() {
        context.deleteSharedPreferences("caregiver_attempt_state")
        val now = SystemClock.elapsedRealtime()
        val stores = (0 until 8).map { SharedPreferencesFailureStateStore(context) }
        val threads = stores.map { store ->
            Thread { repeat(50) {
                store.transact(now + it) { state ->
                    state.copy(failures = state.failures + 1, savedAtElapsed = now + it)
                }
            } }
        }
        threads.forEach(Thread::start)
        threads.forEach(Thread::join)
        assertEquals(400, SharedPreferencesFailureStateStore(context).load(now + 100).failures)
    }

    @Test fun corruptAttemptStateIsReportedAndNotSilentlyCleared() {
        context.deleteSharedPreferences("caregiver_attempt_state")
        context.getSharedPreferences("caregiver_attempt_state", Context.MODE_PRIVATE).edit()
            .putInt("failures", -4).putLong("locked_until_elapsed", -1)
            .putLong("saved_at_elapsed", SystemClock.elapsedRealtime())
            .putInt("boot_count", android.provider.Settings.Global.getInt(
                context.contentResolver, android.provider.Settings.Global.BOOT_COUNT
            )).commit()
        val admin = CaregiverAdmin.from(context)
        assertEquals(AuthResult.StorageUnavailable, admin.authenticate("0000".toCharArray()))
        assertEquals(-4, context.getSharedPreferences("caregiver_attempt_state", Context.MODE_PRIVATE)
            .getInt("failures", 0))
    }
}
