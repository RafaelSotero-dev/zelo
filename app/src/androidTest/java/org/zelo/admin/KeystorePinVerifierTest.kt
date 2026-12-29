package org.zelo.admin

import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import android.content.Context
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith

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
        context.getSharedPreferences("caregiver_admin", Context.MODE_PRIVATE).all.values.forEach {
            assertFalse(it.toString().contains("4826"))
        }
        val store = java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.deleteEntry("org.zelo.admin.pin.hmac.v1")
        assertFalse(KeystorePinVerifier(context).matches("4826".toCharArray()))
    }
}
