package org.zelo.admin

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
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
    private var persisted: FailureState? = null
    private var failures = 0
    private var lockedUntil: Long? = null
    private var stateUnavailable = false

    init {
        try {
            persisted = failureState.load(clock.now())
            failures = persisted!!.failures
            lockedUntil = persisted!!.lockedUntilElapsed
        } catch (_: Exception) {
            stateUnavailable = true
        }
    }

    fun hasPin(): Boolean = verifier.isConfigured()

    fun enroll(pin: CharArray): Boolean {
        if (hasPin() || !validPin(pin) || stateUnavailable) return false
        return try {
            failureState.transact(clock.now()) { FailureState(0, null, clock.now(), it.bootCount) }
            verifier.enroll(pin)
            true
        } catch (_: Exception) {
            false
        }
    }

    fun authenticate(pin: CharArray): AuthResult {
        expireIfNeeded()
        if (stateUnavailable) return AuthResult.StorageUnavailable
        val now = clock.now()
        try {
            persisted = failureState.transact(now) { it }
            failures = persisted!!.failures
            lockedUntil = persisted!!.lockedUntilElapsed
        } catch (_: Exception) { return AuthResult.StorageUnavailable }
        val until = lockedUntil
        if (until != null && now < until) return AuthResult.Locked(until - now)
        if (!hasPin()) return AuthResult.NotConfigured
        val verification = verifier.verify(pin)
        if (verification == PinVerification.KeyUnavailable) return AuthResult.RecoveryRequired
        if (verification == PinVerification.Invalid) {
            return try {
                val updated = failureState.transact(now) { current ->
                    val nextFailures = current.failures + 1
                    val untilAt = if (nextFailures >= maxFailures) now + lockoutMs(nextFailures) else null
                    FailureState(nextFailures, untilAt, now, current.bootCount)
                }
                failures = updated.failures
                lockedUntil = updated.lockedUntilElapsed
                if (lockedUntil != null) AuthResult.Locked(lockedUntil!! - now) else AuthResult.Invalid
            } catch (_: Exception) {
                AuthResult.StorageUnavailable
            }
        }
        try {
            failureState.transact(now) { FailureState(0, null, now, it.bootCount) }
        } catch (_: Exception) { return AuthResult.StorageUnavailable }
        failures = 0
        lockedUntil = null
        sessionStartedAt = now
        lastActivityAt = now
        return AuthResult.Authenticated
    }

    fun changePin(current: CharArray, replacement: CharArray): Boolean {
        if (authenticate(current) != AuthResult.Authenticated || !validPin(replacement)) return false
        try { verifier.replace(replacement) } catch (_: Exception) { endSession(); return false }
        endSession()
        return true
    }

    fun changePinInSession(replacement: CharArray): Boolean {
        if (!isSessionActive() || !validPin(replacement)) return false
        try { verifier.replace(replacement) } catch (_: Exception) { endSession(); return false }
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

        fun from(context: Context) = CaregiverAdmin(
            AndroidMonotonicClock,
            KeystorePinVerifier(context),
            try {
                SharedPreferencesFailureStateStore(context)
            } catch (_: Exception) {
                UnavailableFailureStateStore
            }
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
    data object StorageUnavailable : AuthResult
    data class Locked(val retryAfterMs: Long) : AuthResult
}

interface PinVerifier {
    fun isConfigured(): Boolean
    fun set(pin: CharArray)
    fun matches(pin: CharArray): Boolean
    fun verify(pin: CharArray): PinVerification = if (matches(pin)) PinVerification.Valid else PinVerification.Invalid
    fun enroll(pin: CharArray) = set(pin)
    fun replace(pin: CharArray) = set(pin)
}

enum class PinVerification { Valid, Invalid, KeyUnavailable }

data class FailureState(
    val failures: Int,
    val lockedUntilElapsed: Long?,
    val savedAtElapsed: Long,
    val bootCount: Int = 0
)
interface FailureStateStore {
    /** Process-local atomic operation; cross-process callers are deliberately unsupported.
     * A new Android boot clears elapsed-time lockout/counters, so lockout never spans reboots.
     */
    fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState
    fun load(nowElapsed: Long): FailureState
}

private object UnavailableFailureStateStore : FailureStateStore {
    override fun load(nowElapsed: Long): FailureState = error("Attempt state unavailable")
    override fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState =
        error("Attempt state unavailable")
}

class InMemoryFailureStateStore : FailureStateStore {
    private var state: FailureState? = null
    @Synchronized override fun load(nowElapsed: Long): FailureState {
        val saved = state ?: return FailureState(0, null, nowElapsed, 0)
        if (nowElapsed < saved.savedAtElapsed) {
            return FailureState(0, null, nowElapsed, 0).also { state = it }
        }
        return saved
    }
    @Synchronized override fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState {
        val current = load(nowElapsed)
        val next = update(current)
        state = next
        return next
    }
}

/** Commits only attempt metadata, never PIN, salt, verifier, or personal data. */
class SharedPreferencesFailureStateStore(context: Context) : FailureStateStore {
    private val prefs = context.getSharedPreferences("caregiver_attempt_state", Context.MODE_PRIVATE)
    private val bootCount = Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
        .takeIf { it >= 0 } ?: error("Boot identity unavailable")
    override fun load(nowElapsed: Long): FailureState = synchronized(PROCESS_LOCK) { read(nowElapsed) }

    override fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState =
        synchronized(PROCESS_LOCK) {
            val current = read(nowElapsed)
            val next = update(current)
            require(next.failures in 0..MAX_FAILURES && next.savedAtElapsed >= 0)
            require(next.lockedUntilElapsed == null ||
                (next.lockedUntilElapsed >= next.savedAtElapsed &&
                    next.lockedUntilElapsed - next.savedAtElapsed <= MAX_LOCKOUT_MS))
            persist(next.copy(bootCount = bootCount))
            next.copy(bootCount = bootCount)
        }

    private fun read(nowElapsed: Long): FailureState {
        if (!prefs.contains(FAILURES)) return FailureState(0, null, nowElapsed, bootCount)
        try {
            check(prefs.contains(SAVED_AT) && prefs.contains(LOCKED_UNTIL) && prefs.contains(BOOT_COUNT)) {
                "Attempt state incomplete"
            }
            val savedAt = prefs.getLong(SAVED_AT, -1)
            val failures = prefs.getInt(FAILURES, -1)
            val savedBoot = prefs.getInt(BOOT_COUNT, -1)
            val until = prefs.getLong(LOCKED_UNTIL, NO_LOCK).let { if (it == NO_LOCK) null else it }
            if (savedBoot < 0 || savedBoot != bootCount || nowElapsed < savedAt) {
                // Reboot ends the bounded lockout and resets counters; no durable lockout spans boots.
                val reset = FailureState(0, null, nowElapsed, bootCount)
                persist(reset)
                return reset
            }
            if (failures !in 0..MAX_FAILURES || savedAt < 0 ||
                (until != null && (until < savedAt || until - savedAt > MAX_LOCKOUT_MS))
            ) throw IllegalStateException("Attempt state corrupt")
            return FailureState(failures, until, savedAt, savedBoot)
        } catch (e: Exception) {
            throw IllegalStateException("Attempt state unavailable", e)
        }
    }

    private fun persist(state: FailureState) {
        check(prefs.edit()
            .putInt(FAILURES, state.failures)
            .putLong(LOCKED_UNTIL, state.lockedUntilElapsed ?: NO_LOCK)
            .putLong(SAVED_AT, state.savedAtElapsed)
            .putInt(BOOT_COUNT, state.bootCount)
            .commit())
    }

    companion object {
        /** Serializes all instances in this app process; Android's preferences do not coordinate processes. */
        private val PROCESS_LOCK = Any()
        private const val FAILURES = "failures"
        private const val LOCKED_UNTIL = "locked_until_elapsed"
        private const val SAVED_AT = "saved_at_elapsed"
        private const val BOOT_COUNT = "boot_count"
        private const val NO_LOCK = -1L
        private const val MAX_FAILURES = 10_000
        private const val MAX_LOCKOUT_MS = 30_000L shl 5
    }
}

/**
 * Stores only a random salt and HMAC verifier. The HMAC key is non-exportable and kept in
 * Android Keystore; deleting/loss of that key causes verification failure, never PIN bypass.
 * Preferences are deliberately single-process: the process-wide monitor serializes store objects
 * in this app process. Android SharedPreferences does not provide cross-process transactions.
 */
class KeystorePinVerifier(context: Context) : PinVerifier {
    private val prefs = context.getSharedPreferences(PREFERENCES, Context.MODE_PRIVATE)
    private val keyStore = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }

    override fun isConfigured() = prefs.contains(SALT) || prefs.contains(VERIFIER)

    override fun set(pin: CharArray) {
        check(!prefs.contains(SALT) && !prefs.contains(VERIFIER)) {
            "PIN verifier already exists; explicit recovery required"
        }
        writeVerifier(pin)
    }

    override fun replace(pin: CharArray) {
        check(prefs.contains(SALT) && prefs.contains(VERIFIER)) {
            "PIN verifier unavailable; explicit recovery required"
        }
        // One SharedPreferences editor transaction replaces both values; previous pair survives
        // if commit fails. The same Keystore HMAC key is never silently recreated here.
        writeVerifier(pin)
    }

    private fun writeVerifier(pin: CharArray) {
        val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
        var mac: ByteArray? = null
        try {
            val calculated = hmac(pin, salt)
            mac = calculated
            check(prefs.edit().putString(SALT, encode(salt)).putString(VERIFIER, encode(calculated)).commit())
        } finally {
            salt.fill(0)
            mac?.fill(0)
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
        val encoded = Charsets.UTF_8.newEncoder().encode(java.nio.CharBuffer.wrap(pin))
        val pinBytes = ByteArray(encoded.remaining()).also(encoded::get)
        return try { mac.update(salt); mac.doFinal(pinBytes) } finally {
            pinBytes.fill(0)
            if (encoded.hasArray()) encoded.array().fill(0)
        }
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
