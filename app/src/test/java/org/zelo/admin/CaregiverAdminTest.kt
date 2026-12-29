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
    private fun fixture() = Triple(Clock(), Verifier(), Unit)

    @Test fun enrollmentValidationAndSuccessfulAuth() {
        val (clock, verifier) = fixture()
        val admin = CaregiverAdmin(clock, verifier)
        assertFalse(admin.enroll("123".toCharArray()))
        assertFalse(admin.enroll("12a4".toCharArray()))
        assertTrue(admin.enroll("1234".toCharArray()))
        assertEquals(AuthResult.Authenticated, admin.authenticate("1234".toCharArray()))
        assertTrue(admin.isSessionActive())
    }

    @Test fun repeatedErrorsLockOutAndLaterCorrectPinWorks() {
        val (clock, verifier) = fixture()
        val admin = CaregiverAdmin(clock, verifier, lockoutMs = { 5000 })
        admin.enroll("2468".toCharArray())
        repeat(4) { assertEquals(AuthResult.Invalid, admin.authenticate("0000".toCharArray())) }
        assertEquals(AuthResult.Locked(5000), admin.authenticate("0000".toCharArray()))
        assertEquals(AuthResult.Locked(5000), admin.authenticate("2468".toCharArray()))
        clock.time += 5000
        assertEquals(AuthResult.Authenticated, admin.authenticate("2468".toCharArray()))
    }

    @Test fun inactivityAndDeviceLockEndSession() {
        val (clock, verifier) = fixture()
        val admin = CaregiverAdmin(clock, verifier)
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
        val firstProcess = CaregiverAdmin(clock, verifier)
        firstProcess.enroll("2468".toCharArray())
        firstProcess.authenticate("2468".toCharArray())
        val restarted = CaregiverAdmin(clock, verifier)
        assertFalse(restarted.isSessionActive())
        assertFalse(restarted.changePin("0000".toCharArray(), "1357".toCharArray()))
        assertTrue(restarted.changePin("2468".toCharArray(), "1357".toCharArray()))
        assertEquals(AuthResult.Invalid, restarted.authenticate("2468".toCharArray()))
        assertEquals(AuthResult.Authenticated, restarted.authenticate("1357".toCharArray()))
    }
}
