package org.zelo.admin

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import java.security.KeyStore
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey
import java.security.MessageDigest
import java.security.SecureRandom

/** PIN/session core. Session timestamps use elapsed realtime, never wall-clock time. */
class CaregiverAdmin(
    private val clock: MonotonicClock,
    private val verifier: PinVerifier,
    private val maxFailures: Int = 5,
    private val sessionTimeoutMs: Long = SESSION_TIMEOUT_MS,
    private val lockoutMs: (Int) -> Long = { failures ->
        (30_000L shl (failures - maxFailures).coerceIn(0, 5))
    }
) {
    private var sessionStartedAt: Long? = null
    private var lastActivityAt: Long? = null
    private var failures = 0
    private var lockedUntil: Long? = null

    fun hasPin(): Boolean = verifier.isConfigured()

    fun enroll(pin: CharArray): Boolean {
        if (hasPin() || !validPin(pin)) return false
        verifier.set(pin)
        failures = 0
        return true
    }

    fun authenticate(pin: CharArray): AuthResult {
        expireIfNeeded()
        val now = clock.now()
        val until = lockedUntil
        if (until != null && now < until) return AuthResult.Locked(until - now)
        if (!hasPin()) return AuthResult.NotConfigured
        if (!verifier.matches(pin)) {
            failures++
            if (failures >= maxFailures) {
                val delay = lockoutMs(failures)
                lockedUntil = now + delay
                return AuthResult.Locked(delay)
            }
            return AuthResult.Invalid
        }
        failures = 0
        lockedUntil = null
        sessionStartedAt = now
        lastActivityAt = now
        return AuthResult.Authenticated
    }

    fun changePin(current: CharArray, replacement: CharArray): Boolean {
        if (authenticate(current) != AuthResult.Authenticated || !validPin(replacement)) return false
        verifier.set(replacement)
        endSession()
        return true
    }

    fun changePinInSession(replacement: CharArray): Boolean {
        if (!isSessionActive() || !validPin(replacement)) return false
        verifier.set(replacement)
        endSession()
        return true
    }

    fun recordActivity(): Boolean {
        if (!isSessionActive()) return false
        lastActivityAt = clock.now()
        return true
    }

    fun onDeviceLocked() = endSession()

    fun isSessionActive(): Boolean {
        expireIfNeeded()
        return sessionStartedAt != null
    }

    fun endSession() {
        sessionStartedAt = null
        lastActivityAt = null
    }

    private fun expireIfNeeded() {
        val started = sessionStartedAt ?: return
        val last = lastActivityAt ?: return endSession()
        val now = clock.now()
        if (now < started || now < last || now - last >= sessionTimeoutMs) endSession()
    }

    private fun validPin(pin: CharArray) =
        pin.size in MIN_PIN_LENGTH..MAX_PIN_LENGTH && pin.all { it in '0'..'9' }

    companion object {
        const val SESSION_TIMEOUT_MS = 120_000L
        const val MIN_PIN_LENGTH = 4
        const val MAX_PIN_LENGTH = 12
    }
}

fun interface MonotonicClock { fun now(): Long }

sealed interface AuthResult {
    data object Authenticated : AuthResult
    data object Invalid : AuthResult
    data object NotConfigured : AuthResult
    data class Locked(val retryAfterMs: Long) : AuthResult
}

interface PinVerifier {
    fun isConfigured(): Boolean
    fun set(pin: CharArray)
    fun matches(pin: CharArray): Boolean
}

/**
 * Stores only a random salt and HMAC verifier. The HMAC key is non-exportable and kept in
 * Android Keystore; deleting/loss of that key causes verification failure, never PIN bypass.
 */
class KeystorePinVerifier(context: Context) : PinVerifier {
    private val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun isConfigured() = prefs.contains(SALT) && prefs.contains(VERIFIER)

    override fun set(pin: CharArray) {
        val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
        val mac = hmac(pin, salt)
        try {
            check(prefs.edit().putString(SALT, encode(salt)).putString(VERIFIER, encode(mac)).commit())
        } finally {
            salt.fill(0)
            mac.fill(0)
        }
    }

    override fun matches(pin: CharArray): Boolean {
        val salt = prefs.getString(SALT, null)?.let(::decode) ?: return false
        val expected = prefs.getString(VERIFIER, null)?.let(::decode) ?: return false
        val actual = try { hmac(pin, salt) } catch (_: Exception) { return false }
        return try { MessageDigest.isEqual(expected, actual) } finally {
            salt.fill(0)
            expected.fill(0)
            actual.fill(0)
        }
    }

    private fun hmac(pin: CharArray, salt: ByteArray): ByteArray {
        val key = key()
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(key)
        val pinBytes = String(pin).toByteArray(Charsets.UTF_8)
        return try { mac.update(salt); mac.doFinal(pinBytes) } finally { pinBytes.fill(0) }
    }

    private fun key(): SecretKey {
        (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY)
                .setDigests(KeyProperties.DIGEST_SHA256)
                .build()
        )
        return generator.generateKey()
    }

    private fun encode(value: ByteArray) = android.util.Base64.encodeToString(value, android.util.Base64.NO_WRAP)
    private fun decode(value: String) = android.util.Base64.decode(value, android.util.Base64.NO_WRAP)

    companion object {
        private const val PREFERENCES = "caregiver_admin"
        private const val SALT = "pin_salt"
        private const val VERIFIER = "pin_verifier"
        private const val KEY_ALIAS = "org.zelo.admin.pin.hmac.v1"
        private const val SALT_BYTES = 32
    }
}
