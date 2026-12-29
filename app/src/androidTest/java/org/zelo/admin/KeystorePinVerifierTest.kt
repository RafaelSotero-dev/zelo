package org.zelo.admin

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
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
            val restarted = newFixture(fixture.pinFile)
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

    @Test fun sharedDataStoreMutationsPreserveRealKeystoreVerifierPair() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        val clock = MutableClock(100)
        try {
            val verifier = KeystorePinVerifier(fixture.dataStore)
            val attempts = DataStoreFailureStateStore(fixture.dataStore) { 41 }
            val admin = CaregiverAdmin(clock, verifier, attempts, maxFailures = 3, lockoutMs = { 1_000 })
            assertTrue(admin.enroll("4826".toCharArray()))
            val pinPair = verifierPair(fixture.dataStore)
            assertTrue(pinPair.first != null && pinPair.second != null)
            assertEquals(AuthResult.Authenticated, admin.authenticate("4826".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))

            assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))
            assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))
            assertEquals(AuthResult.Locked(1_000), admin.authenticate("0000".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))

            val lockedSnapshot = fixture.dataStore.data.first()
            assertFalse(admin.enroll("1357".toCharArray()))
            assertEquals(lockedSnapshot, fixture.dataStore.data.first())
            assertEquals(pinPair, verifierPair(fixture.dataStore))

            clock.value += 1_000
            val secondInstance = CaregiverAdmin(clock, verifier, attempts, maxFailures = 3, lockoutMs = { 1_000 })
            assertEquals(AuthResult.Authenticated, secondInstance.authenticate("4826".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))
            assertEquals(AuthResult.Invalid, secondInstance.authenticate("0000".toCharArray()))
            assertEquals(pinPair, verifierPair(fixture.dataStore))
            secondInstance.endSession()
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
                orphanVerifier.enroll("5678".toCharArray(), FailureState.empty(1, 1))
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
            verifier.enroll("2468".toCharArray(), FailureState.empty(1, 1))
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
                KeystorePinVerifier(failingStore).enroll("2468".toCharArray(), FailureState.empty(1, 1))
                fail("initial transaction must fail")
            } catch (_: IllegalStateException) { }
            assertFalse(java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                .containsAlias("org.zelo.admin.pin.hmac.v1"))
            val verifier = KeystorePinVerifier(fixture.pinStore)
            verifier.enroll("2468".toCharArray(), FailureState.empty(1, 1))
            assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
        } finally { fixture.close(); fixture.deleteFiles(); deleteKey() }
    }

    @Test fun existingPinAndActiveLockoutRemainUntouchedWhenEnrollmentIsRefused() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val verifier = KeystorePinVerifier(fixture.dataStore)
            verifier.enroll("2468".toCharArray(), FailureState.empty(100, 31))
            val stateStore = DataStoreFailureStateStore(fixture.dataStore) { 31 }
            stateStore.transact(200) { FailureState(9, 20_200, 200, 31, 20_000, false) }
            val before = fixture.dataStore.data.first()
            val admin = CaregiverAdmin(FixedClock(200), verifier, stateStore)
            assertFalse(admin.enroll("1357".toCharArray()))
            assertEquals(before, fixture.dataStore.data.first())
            assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
            assertEquals(PinVerification.Invalid, verifier.verify("1357".toCharArray()))
            assertFalse(admin.isSessionActive())
        } finally { fixture.close(); fixture.deleteFiles(); deleteKey() }
    }

    @Test fun failedEnrollmentTransactionPreservesActiveLockoutAndDoesNotLeaveKey() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val stateStore = DataStoreFailureStateStore(fixture.dataStore) { 32 }
            stateStore.transact(100) { FailureState(7, 10_100, 100, 32, 10_000, false) }
            val before = fixture.dataStore.data.first()
            val failingStore = object : DataStore<Preferences> by fixture.dataStore {
                override suspend fun updateData(transform: suspend (Preferences) -> Preferences): Preferences {
                    transform(fixture.dataStore.data.first())
                    error("simulated atomic transaction failure")
                }
            }
            val admin = CaregiverAdmin(
                FixedClock(200), KeystorePinVerifier(failingStore), stateStore
            )
            assertFalse(admin.enroll("8642".toCharArray()))
            assertEquals(before, fixture.dataStore.data.first())
            assertFalse(java.security.KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
                .containsAlias("org.zelo.admin.pin.hmac.v1"))
            assertFalse(admin.isSessionActive())
        } finally { fixture.close(); fixture.deleteFiles(); deleteKey() }
    }

    @Test fun successfulFreshEnrollmentAtomicallyResetsOldAttemptState() = runBlocking {
        deleteKey()
        val fixture = newFixture()
        try {
            val stateStore = DataStoreFailureStateStore(fixture.dataStore) { 33 }
            stateStore.transact(500) {
                FailureState(12, 20_500, 500, 33, 20_000, false)
            }
            val admin = CaregiverAdmin(
                FixedClock(600), KeystorePinVerifier(fixture.dataStore), stateStore
            )
            assertTrue(admin.enroll("1357".toCharArray()))
            val after = stateStore.load(601)
            assertEquals(0, after.failures)
            assertNull(after.lockedUntilElapsed)
            assertEquals(PinVerification.Valid, KeystorePinVerifier(fixture.dataStore).verify("1357".toCharArray()))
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

    private suspend fun verifierPair(store: DataStore<Preferences>): Pair<String?, String?> {
        val preferences = store.data.first()
        return preferences[stringPreferencesKey("pin_salt")] to
            preferences[stringPreferencesKey("pin_verifier")]
    }

    private fun newFixture(file: File? = null): Fixture {
        val directory = File(context.cacheDir, "admin-datastore-tests").apply { mkdirs() }
        val dataFile = file ?: File(directory, "${UUID.randomUUID()}-admin.preferences_pb")
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val dataStore = PreferenceDataStoreFactory.create(scope = scope) { dataFile }
        return Fixture(dataFile, scope, dataStore)
    }

    private data class Fixture(
        val dataFile: File,
        val scope: CoroutineScope,
        val dataStore: DataStore<Preferences>
    ) {
        suspend fun close() { scope.coroutineContext[Job]!!.cancelAndJoin() }
        val pinFile get() = dataFile
        val pinStore get() = dataStore
        val attemptStore get() = dataStore
        fun deleteFiles() { dataFile.delete() }
    }

    private class FixedClock(private val value: Long) : MonotonicClock { override fun now() = value }
    private class MutableClock(var value: Long) : MonotonicClock { override fun now() = value }
}
