package org.zelo.admin

import org.junit.Assert.*
import org.junit.Test

class CaregiverAdminTest {
    private class Clock(var time: Long = 0) : MonotonicClock { override fun now() = time }
    private class Verifier : PinVerifier {
        private var value: String? = null
        override fun isConfigured() = value != null
        override fun set(pin: CharArray) { value = String(pin) }
        override fun matches(pin: CharArray) = value == String(pin)
    }
    private fun fixture() = Triple(Clock(), Verifier(), InMemoryFailureStateStore())

    @Test fun enrollmentValidationAndSuccessfulAuth() {
        val (clock, verifier) = fixture()
        val admin = CaregiverAdmin(clock, verifier, InMemoryFailureStateStore())
        assertFalse(admin.enroll("123".toCharArray()))
        assertFalse(admin.enroll("12a4".toCharArray()))
        assertTrue(admin.enroll("1234".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("1234".toCharArray()))
        assertTrue(admin.isSessionActive())
    }

    @Test fun repeatedErrorsLockOutAndLaterCorrectPinWorks() {
        val (clock, verifier, state) = fixture()
        val admin = CaregiverAdmin(clock, verifier, state, lockoutMs = { 5000 })
        admin.enroll("2468".toCharArray())
        repeat(4) { assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray())) }
        assertEquals(AuthResult.Locked(5000), admin.authenticate("0000".toCharArray()))
        assertEquals(AuthResult.Locked(5000), admin.authenticate("2468".toCharArray()))
        clock.time += 5000
        assertEquals(AuthResult.Authenticated, admin.authenticate("2468".toCharArray()))
    }

    @Test fun concurrentInstancesSerializeAttemptIncrement() {
        val (clock, verifier, state) = fixture()
        val setup = CaregiverAdmin(clock, verifier, state, maxFailures = 20, lockoutMs = { 10_000 })
        setup.enroll("2468".toCharArray())
        val workers = (1..20).map {
            Thread { CaregiverAdmin(clock, verifier, state, maxFailures = 20, lockoutMs = { 10_000 })
                .authenticate("0000".toCharArray()) }
        }
        workers.forEach(Thread::start)
        workers.forEach(Thread::join)
        assertEquals(AuthResult.Locked(10_000),
            CaregiverAdmin(clock, verifier, state, maxFailures = 20, lockoutMs = { 10_000 })
                .authenticate("2468".toCharArray()))
    }

    @Test fun attemptStorageFailureNeverAuthorizesOrSilentlyResets() {
        val (clock, verifier, _) = fixture()
        verifier.set("2468".toCharArray())
        val broken = object : FailureStateStore {
            override fun load(nowElapsed: Long): FailureState = throw IllegalStateException("corrupt")
            override fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState =
                throw IllegalStateException("commit failed")
        }
        val admin = CaregiverAdmin(clock, verifier, broken)
        assertEquals(AuthResult.StorageUnavailable, admin.authenticate("2468".toCharArray()))
        assertFalse(admin.isSessionActive())
    }

    @Test fun persistedFailuresProgressAndSurviveRecreatedAdmin() {
        val (clock, verifier, state) = fixture()
        val admin = CaregiverAdmin(clock, verifier, state, lockoutMs = { 1000L * it })
        admin.enroll("2468".toCharArray())
        repeat(4) { assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray())) }
        assertEquals(AuthResult.Locked(5000), admin.authenticate("0000".toCharArray()))
        val restarted = CaregiverAdmin(clock, verifier, state, lockoutMs = { 1000L * it })
        assertEquals(AuthResult.Locked(5000), restarted.authenticate("2468".toCharArray()))
        clock.time += 5000
        assertEquals(AuthResult.Authenticated, restarted.authenticate("2468".toCharArray()))
    }

    @Test fun persistedLockoutClearsOnElapsedClockDiscontinuity() {
        val (clock, verifier, state) = fixture()
        clock.time = 80_000
        val admin = CaregiverAdmin(clock, verifier, state, lockoutMs = { 60_000 })
        admin.enroll("2468".toCharArray())
        repeat(5) { admin.authenticate("0000".toCharArray()) }
        assertEquals(AuthResult.Locked(60_000), admin.authenticate("2468".toCharArray()))
        clock.time = 1 // models elapsedRealtime resetting at reboot
        val afterReboot = CaregiverAdmin(clock, verifier, state, lockoutMs = { 60_000 })
        assertEquals(AuthResult.Authenticated, afterReboot.authenticate("2468".toCharArray()))
    }

    @Test fun authenticatedFailureCountProgressesWithRestartAndResetsOnSuccess() {
        val (clock, verifier, state) = fixture()
        val admin = CaregiverAdmin(clock, verifier, state, maxFailures = 2, lockoutMs = { 1000L * it })
        admin.enroll("2468".toCharArray())
        assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray()))
        assertEquals(AuthResult.Locked(2000), CaregiverAdmin(clock, verifier, state,
            maxFailures = 2, lockoutMs = { 1000L * it }).authenticate("0000".toCharArray()))
        clock.time += 2000
        val next = CaregiverAdmin(clock, verifier, state, maxFailures = 2, lockoutMs = { 1000L * it })
        assertEquals(AuthResult.Authenticated, next.authenticate("2468".toCharArray()))
        assertEquals(AuthResult.Invalid, CaregiverAdmin(clock, verifier, state,
            maxFailures = 2, lockoutMs = { 1000L * it }).authenticate("0000".toCharArray()))
    }

    @Test fun inactivityAndDeviceLockEndSession() {
        val (clock, verifier, state) = fixture()
        val admin = CaregiverAdmin(clock, verifier, state)
        admin.enroll("2468".toCharArray())
        admin.authenticate("2468".toCharArray())
        clock.time = 119_999
        assertTrue(admin.recordActivity())
        clock.time = 239_998
        assertTrue(admin.isSessionActive())
        clock.time++
        assertFalse(admin.isSessionActive())
        admin.authenticate("2468".toCharArray())
        admin.onDeviceLocked()
        assertFalse(admin.isSessionActive())
    }

    @Test fun processRestartHasNoSessionAndPinChangeRequiresCurrent() {
        val clock = Clock()
        val verifier = Verifier()
        val state = InMemoryFailureStateStore()
        val firstProcess = CaregiverAdmin(clock, verifier, state)
        firstProcess.enroll("2468".toCharArray())
        firstProcess.authenticate("2468".toCharArray())
        val restarted = CaregiverAdmin(clock, verifier, state)
        assertFalse(restarted.isSessionActive())
        assertFalse(restarted.changePin("0000".toCharArray(), "1357".toCharArray()))
        assertTrue(restarted.changePin("2468".toCharArray(), "1357".toCharArray()))
        assertEquals(AuthResult.Invalid, restarted.authenticate("2468".toCharArray()))
        assertEquals(AuthResult.Authenticated, restarted.authenticate("1357".toCharArray()))
    }
}
