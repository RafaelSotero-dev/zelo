package org.zelo.admin

import android.content.Context
import android.os.SystemClock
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
    private val failureState: FailureStateStore,
    private val maxFailures: Int = 5,
    private val sessionTimeoutMs: Long = SESSION_TIMEOUT_MS,
    private val lockoutMs: (Int) -> Long = { failures ->
        (30_000L shl (failures - maxFailures).coerceIn(0, 5))
    }
) {
    private var sessionStartedAt: Long? = null
    private var lastActivityAt: Long? = null
    private var persisted = failureState.load(clock.now())
    private var failures = persisted.failures
    private var lockedUntil: Long? = persisted.lockedUntilElapsed

    fun hasPin(): Boolean = verifier.isConfigured()

    fun enroll(pin: CharArray): Boolean {
        if (hasPin() || !validPin(pin)) return false
        verifier.set(pin)
        clearFailures()
        return true
    }

    fun authenticate(pin: CharArray): AuthResult {
        expireIfNeeded()
        val now = clock.now()
        val until = lockedUntil
        if (until != null && now < until) return AuthResult.Locked(until - now)
        if (!hasPin()) return AuthResult.NotConfigured
        val verification = verifier.verify(pin)
        if (verification == PinVerification.KeyUnavailable) return AuthResult.RecoveryRequired
        if (verification == PinVerification.Invalid) {
            failures++
            if (failures >= maxFailures) {
                val delay = lockoutMs(failures)
                lockedUntil = now + delay
                saveFailureState(now)
                return AuthResult.Locked(delay)
            }
            saveFailureState(now)
            return AuthResult.Invalid
        }
        clearFailures()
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

    private fun clearFailures() {
        failures = 0
        lockedUntil = null
        saveFailureState(clock.now())
    }

    private fun saveFailureState(now: Long) {
        persisted = FailureState(failures, lockedUntil, now)
        failureState.save(persisted)
    }

    companion object {
        const val SESSION_TIMEOUT_MS = 120_000L
        const val MIN_PIN_LENGTH = 4
        const val MAX_PIN_LENGTH = 12

        fun from(context: Context) = CaregiverAdmin(
            AndroidMonotonicClock,
            KeystorePinVerifier(context),
            SharedPreferencesFailureStateStore(context)
        )
    }
}

fun interface MonotonicClock { fun now(): Long }

/** Android elapsedRealtime is monotonic and includes sleep; never use wall-clock time here. */
object AndroidMonotonicClock : MonotonicClock {
    override fun now(): Long = SystemClock.elapsedRealtime()
}

sealed interface AuthResult {
    data object Authenticated : AuthResult
    data object Invalid : AuthResult
    data object NotConfigured : AuthResult
    data object RecoveryRequired : AuthResult
    data class Locked(val retryAfterMs: Long) : AuthResult
}

interface PinVerifier {
    fun isConfigured(): Boolean
    fun set(pin: CharArray)
    fun matches(pin: CharArray): Boolean
    fun verify(pin: CharArray): PinVerification = if (matches(pin)) PinVerification.Valid else PinVerification.Invalid
}

enum class PinVerification { Valid, Invalid, KeyUnavailable }

data class FailureState(val failures: Int, val lockedUntilElapsed: Long?, val savedAtElapsed: Long)
interface FailureStateStore {
    /** Drops stale lockout after reboot/elapsed clock discontinuity; session is never persisted. */
    fun load(nowElapsed: Long): FailureState
    fun save(state: FailureState)
}

class InMemoryFailureStateStore : FailureStateStore {
    private var state: FailureState? = null
    override fun load(nowElapsed: Long): FailureState {
        val saved = state ?: return FailureState(0, null, nowElapsed)
        return if (nowElapsed < saved.savedAtElapsed) FailureState(0, null, nowElapsed) else saved
    }
    override fun save(state: FailureState) { this.state = state }
}

/** Commits only attempt metadata, never PIN, salt, verifier, or personal data. */
class SharedPreferencesFailureStateStore(context: Context) : FailureStateStore {
    private val prefs = context.getSharedPreferences("caregiver_attempt_state", Context.MODE_PRIVATE)
    override fun load(nowElapsed: Long): FailureState {
        if (!prefs.contains(FAILURES)) return FailureState(0, null, nowElapsed)
        val savedAt = prefs.getLong(SAVED_AT, Long.MAX_VALUE)
        val failures = prefs.getInt(FAILURES, -1)
        val until = prefs.getLong(LOCKED_UNTIL, NO_LOCK).let { if (it == NO_LOCK) null else it }
        if (failures !in 0..MAX_FAILURES || savedAt < 0 || nowElapsed < savedAt ||
            (until != null && (until < savedAt || until - savedAt > MAX_LOCKOUT_MS))
        ) {
            clear()
            return FailureState(0, null, nowElapsed)
        }
        return FailureState(failures, until, savedAt)
    }

    override fun save(state: FailureState) {
        check(prefs.edit()
            .putInt(FAILURES, state.failures)
            .putLong(LOCKED_UNTIL, state.lockedUntilElapsed ?: NO_LOCK)
            .putLong(SAVED_AT, state.savedAtElapsed)
            .commit())
    }

    private fun clear() { prefs.edit().clear().commit() }

    companion object {
        private const val FAILURES = "failures"
        private const val LOCKED_UNTIL = "locked_until_elapsed"
        private const val SAVED_AT = "saved_at_elapsed"
        private const val NO_LOCK = -1L
        private const val MAX_FAILURES = 10_000
        private const val MAX_LOCKOUT_MS = 30_000L shl 5
    }
}

/**
 * Stores only a random salt and HMAC verifier. The HMAC key is non-exportable and kept in
 * Android Keystore; deleting/loss of that key causes verification failure, never PIN bypass.
 */
class KeystorePinVerifier(context: Context) : PinVerifier {
    private val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun isConfigured() = prefs.contains(SALT) || prefs.contains(VERIFIER)

    override fun set(pin: CharArray) {
        check(!prefs.contains(SALT) && !prefs.contains(VERIFIER)) {
            "PIN verifier already exists; explicit recovery required"
        }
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
        return verify(pin) == PinVerification.Valid
    }

    override fun verify(pin: CharArray): PinVerification {
        if (!isConfigured()) return PinVerification.Invalid
        if (!prefs.contains(SALT) || !prefs.contains(VERIFIER)) {
            return PinVerification.KeyUnavailable
        }
        val salt: ByteArray
        val expected: ByteArray
        try {
            salt = prefs.getString(SALT, null)?.let(::decode) ?: return PinVerification.KeyUnavailable
            expected = prefs.getString(VERIFIER, null)?.let(::decode) ?: return PinVerification.KeyUnavailable
        } catch (_: Exception) { return PinVerification.KeyUnavailable }
        val actual = try { hmac(pin, salt) } catch (_: Exception) {
            salt.fill(0)
            expected.fill(0)
            return PinVerification.KeyUnavailable
        }
        return try {
            if (MessageDigest.isEqual(expected, actual)) PinVerification.Valid else PinVerification.Invalid
        } finally {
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
        if (isConfigured()) {
            return (keyStore.getKey(KEY_ALIAS, null) as? SecretKey)
                ?: throw IllegalStateException("PIN key unavailable")
        }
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
