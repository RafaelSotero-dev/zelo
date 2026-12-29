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
        override suspend fun enroll(pin: CharArray, initialState: FailureState) { this.pin = String(pin) }
        override suspend fun replace(pin: CharArray) { this.pin = String(pin) }
        override suspend fun verify(pin: CharArray) =
            if (this.pin == String(pin)) PinVerification.Valid else PinVerification.Invalid
    }
    private class GatedVerifier : Verifier() {
        var verificationEntered: CompletableDeferred<Unit>? = null
        var releaseVerification: CompletableDeferred<Unit>? = null
        var replacementEntered: CompletableDeferred<Unit>? = null
        var releaseReplacement: CompletableDeferred<Unit>? = null
        var replacementCount = 0
        override suspend fun verify(pin: CharArray): PinVerification {
            verificationEntered?.complete(Unit)
            releaseVerification?.await()
            return super.verify(pin)
        }
        override suspend fun replace(pin: CharArray) {
            replacementCount++
            replacementEntered?.complete(Unit)
            releaseReplacement?.await()
            super.replace(pin)
        }
    }
    private class MemoryState : FailureStateStore {
        private var current: FailureState? = null
        @Synchronized fun put(state: FailureState) { current = state }
        @Synchronized fun snapshot() = current
        override suspend fun enrollmentBootCount(nowElapsed: Long): Int = synchronized(this) {
            current?.bootCount ?: 1
        }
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

    @Test fun lockDuringSuspendedAuthenticationInvalidatesBeforeSessionStart() = runBlocking {
        val clock = Clock()
        val verifier = GatedVerifier()
        verifier.enroll("2468".toCharArray(), FailureState.empty(clock.time, 1))
        val entered = CompletableDeferred<Unit>()
        val release = CompletableDeferred<Unit>()
        verifier.verificationEntered = entered
        verifier.releaseVerification = release
        val state = MemoryState()
        val first = CaregiverAdmin(clock, verifier, state)
        val second = CaregiverAdmin(clock, verifier, state)
        val auth = async { first.authenticate("2468".toCharArray()) }
        entered.await()
        second.onDeviceLocked() // synchronous callback: does not wait for PROCESS_AUTH_MUTEX
        release.complete(Unit)
        assertEquals(AuthResult.SessionInvalidated, auth.await())
        assertFalse(first.isSessionActive())
        assertFalse(second.isSessionActive())
    }

    @Test fun lockBeforePinCommitCancelsButLockDuringStartedReplaceDoesNotReopenSession() = runBlocking {
        val clock = Clock()
        val verifier = GatedVerifier()
        verifier.enroll("2468".toCharArray(), FailureState.empty(clock.time, 1))
        val state = MemoryState()
        val admin = CaregiverAdmin(clock, verifier, state)
        val second = CaregiverAdmin(clock, verifier, state)

        val verifyEntered = CompletableDeferred<Unit>()
        val releaseVerify = CompletableDeferred<Unit>()
        verifier.verificationEntered = verifyEntered
        verifier.releaseVerification = releaseVerify
        val cancelledChange = async { admin.changePin("2468".toCharArray(), "1357".toCharArray()) }
        verifyEntered.await()
        second.onDeviceLocked()
        releaseVerify.complete(Unit)
        assertFalse(cancelledChange.await())
        assertEquals(0, verifier.replacementCount)
        assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))

        verifier.verificationEntered = null
        verifier.releaseVerification = null
        assertEquals(AuthResult.Authenticated, admin.authenticate("2468".toCharArray()))
        val replaceEntered = CompletableDeferred<Unit>()
        val releaseReplace = CompletableDeferred<Unit>()
        verifier.replacementEntered = replaceEntered
        verifier.releaseReplacement = releaseReplace
        val startedChange = async { second.changePinInSession("1357".toCharArray()) }
        replaceEntered.await() // reached the documented PIN-transaction start boundary
        admin.onDeviceLocked()
        releaseReplace.complete(Unit)
        assertTrue(startedChange.await()) // in-flight DataStore edit may commit
        assertFalse(admin.isSessionActive())
        assertFalse(second.isSessionActive())
        assertEquals(PinVerification.Valid, verifier.verify("1357".toCharArray()))
        assertEquals(1, verifier.replacementCount)
    }

    @Test fun storageFailureAtLoadOrCommitNeverAuthorizes() = runBlocking {
        val clock = Clock()
        val verifier = Verifier()
        verifier.enroll("2468".toCharArray(), FailureState.empty(10, 1))
        val broken = object : FailureStateStore {
            override suspend fun enrollmentBootCount(nowElapsed: Long): Int = error("corrupt")
            override suspend fun load(nowElapsed: Long): FailureState = error("corrupt")
            override suspend fun transact(
                nowElapsed: Long, update: (FailureState) -> FailureState
            ): FailureState = error("commit failed")
        }
        val admin = CaregiverAdmin(clock, verifier, broken)
        assertEquals(AuthResult.StorageUnavailable, admin.authenticate("2468".toCharArray()))
        assertFalse(admin.isSessionActive())

        val failCommit = object : FailureStateStore {
            override suspend fun enrollmentBootCount(nowElapsed: Long) = 1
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

    @Test fun refusedEnrollmentWithExistingPinLeavesLockoutAndSessionUntouched() = runBlocking {
        val clock = Clock()
        val verifier = Verifier()
        verifier.enroll("2468".toCharArray(), FailureState.empty(clock.time, 1))
        val state = MemoryState()
        val locked = FailureState(8, clock.time + 20_000, clock.time, 1, 20_000, false)
        state.put(locked)
        val admin = CaregiverAdmin(clock, verifier, state)
        assertEquals(AuthResult.Locked(20_000), admin.authenticate("2468".toCharArray()))
        assertFalse(admin.enroll("1357".toCharArray()))
        assertEquals(locked, state.snapshot())
        assertFalse(admin.isSessionActive())
        assertEquals(PinVerification.Valid, verifier.verify("2468".toCharArray()))
    }

    @Test fun enrollmentStateStorageFailureDoesNotCallVerifierOrMutateState() = runBlocking {
        val clock = Clock()
        val verifier = Verifier()
        val brokenState = object : FailureStateStore {
            override suspend fun enrollmentBootCount(nowElapsed: Long): Int = error("state read failed")
            override suspend fun load(nowElapsed: Long) = FailureState(4, null, nowElapsed, 1)
            override suspend fun transact(
                nowElapsed: Long, update: (FailureState) -> FailureState
            ): FailureState = error("unexpected state write")
        }
        val admin = CaregiverAdmin(clock, verifier, brokenState)
        assertFalse(admin.enroll("1357".toCharArray()))
        assertFalse(verifier.isConfigured())
        assertFalse(admin.isSessionActive())
    }
}
