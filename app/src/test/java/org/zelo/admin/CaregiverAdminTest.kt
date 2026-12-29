package org.zelo.admin

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import org.junit.Assert.*
import org.junit.Before
import org.junit.Test

class CaregiverAdminTest {
    private class Clock(var time: Long = 10) : MonotonicClock { override fun now() = time }
    private open class Verifier : PinVerifier {
        protected var pin: String? = null
        override suspend fun isConfigured() = pin != null
        override suspend fun enroll(pin: CharArray) { this.pin = String(pin) }
        override suspend fun replace(pin: CharArray) { this.pin = String(pin) }
        override suspend fun verify(pin: CharArray) =
            if (this.pin == String(pin)) PinVerification.Valid else PinVerification.Invalid
    }
    private class MemoryState : FailureStateStore {
        private var current: FailureState? = null
        override suspend fun load(nowElapsed: Long): FailureState = synchronized(this) {
            current ?: FailureState.empty(nowElapsed, 1)
        }
        override suspend fun transact(
            nowElapsed: Long, update: (FailureState) -> FailureState
        ): FailureState = synchronized(this) {
            val next = update(current ?: FailureState.empty(nowElapsed, 1))
            current = next
            next
        }
    }

    @Before fun clearProcessSession() {
        CaregiverAdmin(Clock(), Verifier(), MemoryState()).endSession()
    }

    @Test fun enrollmentValidationSessionTimeoutAndDeviceLock() = runBlocking {
        val clock = Clock()
        val verifier = Verifier()
        val admin = CaregiverAdmin(clock, verifier, MemoryState())
        assertFalse(admin.enroll("123".toCharArray()))
        assertFalse(admin.enroll("12a4".toCharArray()))
        assertTrue(admin.enroll("1234".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("1234".toCharArray()))
        clock.time += 119_999
        assertTrue(admin.recordActivity())
        assertTrue(CaregiverAdmin(clock, verifier, MemoryState()).isSessionActive())
        clock.time += 120_000
        assertFalse(admin.isSessionActive())
        assertEquals(AuthResult.Authenticated, admin.authenticate("1234".toCharArray()))
        admin.onDeviceLocked()
        assertFalse(admin.isSessionActive())
    }

    @Test fun repeatedFailuresProgressAcrossRecreatedAdminAndEventuallyAllowCorrectPin() = runBlocking {
        val clock = Clock()
        val verifier = Verifier()
        val state = MemoryState()
        val first = CaregiverAdmin(clock, verifier, state, lockoutMs = { 1_000L * it })
        assertTrue(first.enroll("2468".toCharArray()))
        repeat(4) { assertEquals(AuthResult.Invalid, first.authenticate("0000".toCharArray())) }
        assertEquals(AuthResult.Locked(5_000), first.authenticate("0000".toCharArray()))
        val afterRestart = CaregiverAdmin(clock, verifier, state, lockoutMs = { 1_000L * it })
        assertEquals(AuthResult.Locked(5_000), afterRestart.authenticate("2468".toCharArray()))
        clock.time += 5_000
        assertEquals(AuthResult.Authenticated, afterRestart.authenticate("2468".toCharArray()))
    }

    @Test fun processMutexSerializesCorrectPinAgainstLastWrongAttempt() = runBlocking {
        val clock = Clock()
        val enteredWrong = CompletableDeferred<Unit>()
        val releaseWrong = CompletableDeferred<Unit>()
        val verifier = object : Verifier() {
            override suspend fun verify(pin: CharArray): PinVerification {
                if (pin.contentEquals("0000".toCharArray())) {
                    enteredWrong.complete(Unit)
                    releaseWrong.await()
                }
                return super.verify(pin)
            }
        }
        val state = MemoryState()
        state.transact(clock.time) { FailureState(4, null, clock.time, 1) }
        val setup = CaregiverAdmin(clock, verifier, state, lockoutMs = { 5_000 })
        assertTrue(setup.enroll("2468".toCharArray()))
        // Enrollment resets failures, so restore a one-before-threshold state for the race.
        state.transact(clock.time) { FailureState(4, null, clock.time, 1) }
        val wrong = async { setup.authenticate("0000".toCharArray()) }
        enteredWrong.await()
        val secondAdmin = CaregiverAdmin(clock, verifier, state, lockoutMs = { 5_000 })
        val correct = async { secondAdmin.authenticate("2468".toCharArray()) }
        releaseWrong.complete(Unit)
        assertEquals(AuthResult.Locked(5_000), wrong.await())
        assertEquals(AuthResult.Locked(5_000), correct.await())
        assertFalse(setup.isSessionActive())
    }

    @Test fun storageFailureAtLoadOrCommitNeverAuthorizes() = runBlocking {
        val clock = Clock()
        val verifier = Verifier().also { it.enroll("2468".toCharArray()) }
        val broken = object : FailureStateStore {
            override suspend fun load(nowElapsed: Long): FailureState = error("corrupt")
            override suspend fun transact(
                nowElapsed: Long, update: (FailureState) -> FailureState
            ): FailureState = error("commit failed")
        }
        val admin = CaregiverAdmin(clock, verifier, broken)
        assertEquals(AuthResult.StorageUnavailable, admin.authenticate("2468".toCharArray()))
        assertFalse(admin.isSessionActive())

        val failCommit = object : FailureStateStore {
            override suspend fun load(nowElapsed: Long) = FailureState.empty(nowElapsed, 1)
            override suspend fun transact(
                nowElapsed: Long, update: (FailureState) -> FailureState
            ): FailureState = error("write failed")
        }
        assertEquals(
            AuthResult.StorageUnavailable,
            CaregiverAdmin(clock, verifier, failCommit).authenticate("2468".toCharArray())
        )
    }

    @Test fun replacementStorageFailureDoesNotCreateSession() = runBlocking {
        val clock = Clock()
        val verifier = object : Verifier() {
            override suspend fun replace(pin: CharArray) { error("DataStore write failed") }
        }
        val admin = CaregiverAdmin(clock, verifier, MemoryState())
        assertTrue(admin.enroll("2468".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("2468".toCharArray()))
        assertFalse(admin.changePinInSession("8642".toCharArray()))
        assertFalse(admin.isSessionActive())
        assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
    }
}
