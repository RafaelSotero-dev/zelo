package org.zelo.admin

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import android.content.Context
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.junit.Assert.assertEquals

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
        val storeA = SharedPreferencesFailureStateStore(context)
        storeA.save(FailureState(4, 90_000, 80_000))
        assertEquals(FailureState(4, 90_000, 80_000),
            SharedPreferencesFailureStateStore(context).load(85_000))
        assertEquals(FailureState(0, null, 1),
            SharedPreferencesFailureStateStore(context).load(1))
    }
}
