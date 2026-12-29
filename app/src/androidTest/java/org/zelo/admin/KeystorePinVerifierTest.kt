package org.zelo.admin

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class KeystorePinVerifierTest {
    private val context get() = ApplicationProvider.getApplicationContext<Context>()

    @Test fun realKeystoreEnrollmentReplacementAndProcessRestart() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val verifier = KeystorePinVerifier(fixture.pinStore)
            val admin = CaregiverAdmin(FixedClock(50), verifier, DataStoreFailureStateStore(fixture.attemptStore) { 7 })
            assertFalse(verifier.isConfigured())
            assertTrue(admin.enroll("4826".toCharArray()))
            assertEquals(AuthResult.Authenticated, admin.authenticate("4826".toCharArray()))
            assertTrue(admin.changePinInSession("7391".toCharArray()))
            assertEquals(PinVerification.Invalid, verifier.verify("4826".toCharArray()))
            assertEquals(PinVerification.Valid, verifier.verify("7391".toCharArray()))
            assertFalse(admin.isSessionActive())
            fixture.close()
            val restarted = newFixture(fixture.pinFile, fixture.attemptFile)
            try {
                val restartedVerifier = KeystorePinVerifier(restarted.pinStore)
                val restartedAdmin = CaregiverAdmin(
                    FixedClock(60), restartedVerifier, DataStoreFailureStateStore(restarted.attemptStore) { 7 }
                )
                assertEquals(AuthResult.Authenticated, restartedAdmin.authenticate("7391".toCharArray()))
                assertEquals(AuthResult.Invalid, restartedAdmin.authenticate("4826".toCharArray()))
            } finally { restarted.close() }
        } finally {
            fixture.close()
            fixture.deleteFiles()
            deleteKey()
        }
    }

    @Test fun missingKeyWithVerifierAndOrphanKeyWithoutVerifierRequireRecovery() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val verifier = KeystorePinVerifier(fixture.pinStore)
            assertTrue(CaregiverAdmin(FixedClock(1), verifier,
                DataStoreFailureStateStore(fixture.attemptStore) { 1 }).enroll("1234".toCharArray()))
            deleteKey()
            assertTrue(verifier.isConfigured())
            assertEquals(PinVerification.KeyUnavailable, verifier.verify("1234".toCharArray()))
            assertEquals(AuthResult.RecoveryRequired, CaregiverAdmin(
                FixedClock(2), verifier, DataStoreFailureStateStore(fixture.attemptStore) { 1 }
            ).authenticate("1234".toCharArray()))
            fixture.close()
            val orphan = newFixture()
            try {
                val orphanVerifier = KeystorePinVerifier(orphan.pinStore)
                orphanVerifier.enroll("5678".toCharArray()) // creates a valid Keystore alias
                orphan.close()
                val freshDataOnly = newFixture()
                try {
                    assertTrue(KeystorePinVerifier(freshDataOnly.pinStore).isConfigured())
                    assertFalse(CaregiverAdmin(FixedClock(1), KeystorePinVerifier(freshDataOnly.pinStore),
                        DataStoreFailureStateStore(freshDataOnly.attemptStore) { 1 })
                        .enroll("9999".toCharArray()))
                } finally { freshDataOnly.close() }
            } finally { orphan.close(); orphan.deleteFiles() }
        } finally {
            fixture.close()
            fixture.deleteFiles()
            deleteKey()
        }
    }

    @Test fun failedPinWritePreservesPriorCredential() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val verifier = KeystorePinVerifier(fixture.pinStore)
            verifier.enroll("2468".toCharArray())
            val failingStore = object : DataStore<Preferences> by fixture.pinStore {
                override suspend fun updateData(transform: suspend (Preferences) -> Preferences): Preferences {
                    transform(fixture.pinStore.data.first()) // derive the complete replacement but do not commit it
                    error("injected DataStore write failure")
                }
            }
            try {
                KeystorePinVerifier(failingStore).replace("1357".toCharArray())
                fail("injected transaction must fail")
            } catch (_: IllegalStateException) { }
            assertEquals(PinVerification.Invalid, verifier.verify("1357".toCharArray()))
            assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
        } finally { fixture.close(); fixture.deleteFiles(); deleteKey() }
    }

    @Test fun failedInitialPinTransactionRollsBackOrphanedKeystoreAlias() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val failingStore = object : DataStore<Preferences> by fixture.pinStore {
                override suspend fun updateData(transform: suspend (Preferences) -> Preferences): Preferences {
                    transform(fixture.pinStore.data.first()) // runs key generation and stages both verifier fields
                    error("injected initial DataStore failure")
                }
            }
            try {
                KeystorePinVerifier(failingStore).enroll("2468".toCharArray())
                fail("initial transaction must fail")
            } catch (_: IllegalStateException) { }
            assertFalse(java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                .containsAlias("org.zelo.admin.pin.hmac.v1"))
            val verifier = KeystorePinVerifier(fixture.pinStore)
            verifier.enroll("2468".toCharArray())
            assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
        } finally { fixture.close(); fixture.deleteFiles(); deleteKey() }
    }

    @Test fun datastoreRejectsPartialStateAndBootRearmIsBoundedAndOneShot() = runBlocking {
        val fixture = newFixture()
        try {
            val store = DataStoreFailureStateStore(fixture.attemptStore) { 11 }
            fixture.attemptStore.edit { it[intPreferencesKey("failures")] = 4 }
            try {
                store.load(500)
                fail("partial state should be rejected")
            } catch (_: IllegalStateException) { }
            fixture.attemptStore.edit { it.clear() }
            store.transact(10_000) {
                FailureState(7, 10_000 + 500_000, 10_000, 11, 500_000, false)
            }
            try {
                store.load(9_999)
                fail("same-boot monotonic clock receding must fail closed")
            } catch (_: IllegalStateException) { }
            val bootTwo = DataStoreFailureStateStore(fixture.attemptStore) { 12 }.load(10)
            assertEquals(7, bootTwo.failures)
            assertEquals(500_010, bootTwo.lockedUntilElapsed)
            assertTrue(bootTwo.rearmedAfterBoot)
            val bootThree = DataStoreFailureStateStore(fixture.attemptStore) { 13 }.load(2)
            assertEquals(7, bootThree.failures)
            assertNull(bootThree.lockedUntilElapsed)
            assertEquals(bootThree, DataStoreFailureStateStore(fixture.attemptStore) { 13 }.load(3))
        } finally { fixture.close(); fixture.deleteFiles() }
    }

    @Test fun datastoreTransactionsRetainEveryConcurrentIncrement() = runBlocking {
        val fixture = newFixture()
        try {
            coroutineScope {
                (0 until 8).map {
                    async(Dispatchers.IO) {
                        val store = DataStoreFailureStateStore(fixture.attemptStore) { 21 }
                        repeat(50) {
                            store.transact(100) { state -> state.copy(failures = state.failures + 1) }
                        }
                    }
                }.awaitAll()
            }
            assertEquals(400, DataStoreFailureStateStore(fixture.attemptStore) { 21 }.load(100).failures)
        } finally { fixture.close(); fixture.deleteFiles() }
    }

    private fun deleteKey() {
        java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
            .deleteEntry("org.zelo.admin.pin.hmac.v1")
    }

    private fun newFixture(pin: File? = null, attempts: File? = null): Fixture {
        val directory = File(context.cacheDir, "admin-datastore-tests").apply { mkdirs() }
        val pinFile = pin ?: File(directory, "${UUID.randomUUID()}-pin.preferences_pb")
        val attemptFile = attempts ?: File(directory, "${UUID.randomUUID()}-attempts.preferences_pb")
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val pinStore = PreferenceDataStoreFactory.create(scope = scope) { pinFile }
        val attemptStore = PreferenceDataStoreFactory.create(scope = scope) { attemptFile }
        return Fixture(pinFile, attemptFile, scope, pinStore, attemptStore)
    }

    private data class Fixture(
        val pinFile: File,
        val attemptFile: File,
        val scope: CoroutineScope,
        val pinStore: DataStore<Preferences>,
        val attemptStore: DataStore<Preferences>
    ) {
        suspend fun close() { scope.coroutineContext[Job]!!.cancelAndJoin() }
        fun deleteFiles() { pinFile.delete(); attemptFile.delete() }
    }

    private class FixedClock(private val value: Long) : MonotonicClock { override fun now() = value }
}
