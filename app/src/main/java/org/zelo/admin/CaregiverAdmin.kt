package org.zelo.admin

import android.content.Context
import android.os.SystemClock
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.longPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.flow.first
import java.security.KeyStore
import java.security.MessageDigest
import java.security.SecureRandom
import javax.crypto.KeyGenerator
import javax.crypto.Mac
import javax.crypto.SecretKey

private val Context.caregiverAdminDataStore by preferencesDataStore(name = "caregiver_admin_v1")

/** All authentication state transitions are serialized in-process and persisted offline. */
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
    suspend fun hasPin(): Boolean = verifier.isConfigured()

    suspend fun enroll(pin: CharArray): Boolean = PROCESS_AUTH_MUTEX.withLock {
        if (!validPin(pin)) return@withLock false
        try {
            // Check before reading/resetting attempt state. Existing, partial, or orphaned
            // credential state makes enrollment a no-op.
            if (verifier.isConfigured()) return@withLock false
            val now = clock.now()
            val bootCount = failureState.enrollmentBootCount(now)
            verifier.enroll(pin, FailureState.empty(now, bootCount))
            endSession()
            true
        } catch (_: RecoveryNeededException) {
            false
        } catch (_: Exception) {
            false
        }
    }

    suspend fun authenticate(pin: CharArray): AuthResult {
        // Capture before the first suspension (waiting for another admin operation).
        val epoch = ProcessCaregiverSession.generation()
        return PROCESS_AUTH_MUTEX.withLock {
            authenticateLocked(pin, epoch, openSession = true)
        }
    }

    suspend fun changePin(current: CharArray, replacement: CharArray): Boolean {
        val epoch = ProcessCaregiverSession.generation()
        return PROCESS_AUTH_MUTEX.withLock {
            if (authenticateLocked(current, epoch, openSession = false) != AuthResult.Authenticated ||
                !validPin(replacement) || !ProcessCaregiverSession.beginCredentialMutation(epoch)
            ) {
                return@withLock false
            }
            try {
                verifier.replace(replacement)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    suspend fun changePinInSession(replacement: CharArray): Boolean {
        val epoch = ProcessCaregiverSession.generation()
        return PROCESS_AUTH_MUTEX.withLock {
        if (!validPin(replacement) ||
            !ProcessCaregiverSession.beginCredentialMutation(
                epoch, requireActive = true, now = clock.now(), timeoutMs = sessionTimeoutMs
            )
        ) return@withLock false
        try {
            verifier.replace(replacement)
            true
        } catch (_: Exception) {
            false
        }
        }
    }

    fun recordActivity(): Boolean {
        return ProcessCaregiverSession.record(clock.now(), sessionTimeoutMs)
    }

    fun onDeviceLocked() = endSession()

    fun isSessionActive(): Boolean = ProcessCaregiverSession.isActive(clock.now(), sessionTimeoutMs)

    fun endSession() = ProcessCaregiverSession.end()

    private suspend fun authenticateLocked(pin: CharArray, epoch: Long, openSession: Boolean): AuthResult {
        val now = clock.now()
        if (now < 0) return AuthResult.StorageUnavailable
        val state = try {
            failureState.load(now)
        } catch (_: Exception) {
            return AuthResult.StorageUnavailable
        }
        state.lockedUntilElapsed?.let { if (now < it) return AuthResult.Locked(it - now) }

        val verification = try {
            if (!verifier.isConfigured()) return AuthResult.NotConfigured
            verifier.verify(pin)
        } catch (_: Exception) {
            return AuthResult.StorageUnavailable
        }
        when (verification) {
            PinVerification.NotConfigured -> return AuthResult.NotConfigured
            PinVerification.KeyUnavailable -> return AuthResult.RecoveryRequired
            PinVerification.Invalid -> {
                if (!ProcessCaregiverSession.isGenerationCurrent(epoch)) return AuthResult.SessionInvalidated
                return try {
                    val attemptTime = clock.now()
                    val updated = failureState.transact(attemptTime) { current ->
                        val count = current.failures + 1
                        val delay = if (count >= maxFailures) lockoutMs(count).coerceIn(1, MAX_LOCKOUT_MS) else null
                        FailureState(
                            failures = count,
                            lockedUntilElapsed = delay?.let { Math.addExact(attemptTime, it) },
                            savedAtElapsed = attemptTime,
                            bootCount = current.bootCount,
                            lockoutDurationMs = delay ?: 0,
                            rearmedAfterBoot = false
                        )
                    }
                    updated.lockedUntilElapsed?.let { AuthResult.Locked(it - attemptTime) } ?: AuthResult.Invalid
                } catch (_: Exception) {
                    AuthResult.StorageUnavailable
                }
            }
            PinVerification.Valid -> {
                if (!ProcessCaregiverSession.isGenerationCurrent(epoch)) return AuthResult.SessionInvalidated
                try {
                    val successTime = clock.now()
                    failureState.transact(successTime) { FailureState.empty(successTime, it.bootCount) }
                } catch (_: Exception) {
                    return AuthResult.StorageUnavailable
                }
                if (!openSession) return AuthResult.Authenticated
                return if (ProcessCaregiverSession.startIfCurrent(epoch, clock.now())) {
                    AuthResult.Authenticated
                } else {
                    AuthResult.SessionInvalidated
                }
            }
        }
        error("Unreachable PIN verification result")
    }

    private fun validPin(pin: CharArray) =
        pin.size in MIN_PIN_LENGTH..MAX_PIN_LENGTH && pin.all { it in '0'..'9' }

    companion object {
        private val PROCESS_AUTH_MUTEX = Mutex()
        const val SESSION_TIMEOUT_MS = 120_000L
        const val MIN_PIN_LENGTH = 4
        const val MAX_PIN_LENGTH = 12
        const val MAX_LOCKOUT_MS = 30_000L shl 5

        fun from(
            context: Context,
            maxFailures: Int = 5,
            lockoutMs: (Int) -> Long = { failures ->
                30_000L shl (failures - maxFailures).coerceIn(0, 5)
            }
        ) = CaregiverAdmin(
            AndroidMonotonicClock,
            KeystorePinVerifier(context),
            DataStoreFailureStateStore(context.caregiverAdminDataStore) {
                Settings.Global.getInt(context.contentResolver, Settings.Global.BOOT_COUNT, -1)
            },
            maxFailures = maxFailures,
            lockoutMs = lockoutMs
        )
    }
}

/** One in-process caregiver session shared by admin facade instances. */
private object ProcessCaregiverSession {
    private var startedAt: Long? = null
    private var lastActivityAt: Long? = null
    private var generation = 0L

    @Synchronized fun generation() = generation

    @Synchronized fun isGenerationCurrent(expected: Long) = expected == generation

    @Synchronized fun startIfCurrent(expected: Long, now: Long): Boolean {
        if (expected != generation) return false
        startedAt = now
        lastActivityAt = now
        return true
    }

    /** This marks the PIN-transaction start. Later lock callbacks never wait for the transaction. */
    @Synchronized fun beginCredentialMutation(
        expected: Long,
        requireActive: Boolean = false,
        now: Long = 0,
        timeoutMs: Long = CaregiverAdmin.SESSION_TIMEOUT_MS
    ): Boolean {
        if (expected != generation || (requireActive && !active(now, timeoutMs))) return false
        startedAt = null
        lastActivityAt = null
        return true
    }

    @Synchronized fun record(now: Long, timeoutMs: Long): Boolean {
        if (!active(now, timeoutMs)) return false
        lastActivityAt = now
        return true
    }

    @Synchronized fun isActive(now: Long, timeoutMs: Long) = active(now, timeoutMs)

    @Synchronized fun end() {
        generation++
        startedAt = null
        lastActivityAt = null
    }

    private fun active(now: Long, timeoutMs: Long): Boolean {
        val started = startedAt ?: return false
        val last = lastActivityAt ?: run {
            end()
            return false
        }
        if (now < started || now < last || now - last >= timeoutMs) {
            end()
            return false
        }
        return true
    }
}

fun interface MonotonicClock { fun now(): Long }

/** Android elapsedRealtime is monotonic and includes sleep; civil time is never used. */
object AndroidMonotonicClock : MonotonicClock {
    override fun now(): Long = SystemClock.elapsedRealtime()
}

/** Non-authenticated storage/key outcomes are explicit for Z008 diagnostics/recovery integration. */
sealed interface AuthResult {
    data object Authenticated : AuthResult
    data object Invalid : AuthResult
    data object NotConfigured : AuthResult
    data object RecoveryRequired : AuthResult
    data object StorageUnavailable : AuthResult
    data object SessionInvalidated : AuthResult
    data class Locked(val retryAfterMs: Long) : AuthResult
}

interface PinVerifier {
    suspend fun isConfigured(): Boolean
    suspend fun enroll(pin: CharArray, initialState: FailureState)
    suspend fun replace(pin: CharArray)
    suspend fun verify(pin: CharArray): PinVerification
}

enum class PinVerification { Valid, Invalid, NotConfigured, KeyUnavailable }
class RecoveryNeededException : IllegalStateException()

data class FailureState(
    val failures: Int,
    val lockedUntilElapsed: Long?,
    val savedAtElapsed: Long,
    val bootCount: Int,
    val lockoutDurationMs: Long = 0,
    val rearmedAfterBoot: Boolean = false
) {
    companion object {
        fun empty(now: Long, boot: Int) = FailureState(0, null, now, boot)
    }
}

interface FailureStateStore {
    /** Read/validate only; enrollment commits this reset alongside the PIN credential. */
    suspend fun enrollmentBootCount(nowElapsed: Long): Int
    suspend fun load(nowElapsed: Long): FailureState
    suspend fun transact(nowElapsed: Long, update: (FailureState) -> FailureState): FailureState
}

/**
 * Preferences DataStore edit is a serialized atomic transaction. It is intentionally single-process;
 * CaregiverAdmin additionally serializes the entire check/verify/update sequence with a process Mutex.
 * On boot change an active lockout is rearmed once for at most its stored bounded duration. A second
 * reboot during that lockout clears only the active delay and preserves the failure count, preventing
 * repeated reboot from extending the lockout indefinitely. Time receding without BOOT_COUNT changing
 * is corruption and fails closed. Since elapsedRealtime stops over power-off, exact off-time cannot be
 * measured without wall time; the rearmed value is the bounded remainder at the last persisted check.
 */
class DataStoreFailureStateStore(
    private val dataStore: DataStore<Preferences>,
    private val bootCount: () -> Int
) : FailureStateStore {
    override suspend fun enrollmentBootCount(nowElapsed: Long): Int {
        val boot = bootCount().takeIf { it >= 0 } ?: error("Boot identity unavailable")
        val preferences = dataStore.data.first()
        if (preferences.asMap().isNotEmpty()) {
            val state = decode(preferences)
            check(state.failures in 0..MAX_FAILURES && state.savedAtElapsed >= 0 && state.bootCount >= 0)
            check(state.lockoutDurationMs in 0..CaregiverAdmin.MAX_LOCKOUT_MS)
            state.lockedUntilElapsed?.let {
                check(it >= state.savedAtElapsed && it - state.savedAtElapsed <= CaregiverAdmin.MAX_LOCKOUT_MS)
                check(state.lockoutDurationMs > 0)
            } ?: check(state.lockoutDurationMs == 0L)
            if (state.bootCount == boot) check(nowElapsed >= state.savedAtElapsed) {
                "Monotonic clock receded without boot change"
            }
        }
        return boot
    }

    override suspend fun load(nowElapsed: Long): FailureState {
        return transact(nowElapsed) { it }
    }

    override suspend fun transact(
        nowElapsed: Long,
        update: (FailureState) -> FailureState
    ): FailureState {
        val boot = bootCount().takeIf { it >= 0 } ?: error("Boot identity unavailable")
        var result: FailureState? = null
        dataStore.edit { preferences ->
            val stored = if (preferences.asMap().isEmpty()) {
                FailureState.empty(nowElapsed, boot)
            } else {
                decode(preferences)
            }
            val current = transitionBootAndExpire(stored, nowElapsed, boot)
            val next = update(current).copy(bootCount = boot)
            validate(next, nowElapsed)
            // This DataStore also owns PIN verifier keys and may host future admin keys.
            // Mutate only this store's failure-state keys; never clear the shared Preferences.
            preferences[FAILURES] = next.failures
            preferences[SAVED_AT] = next.savedAtElapsed
            preferences[BOOT_COUNT] = next.bootCount
            preferences[LOCKED_UNTIL] = next.lockedUntilElapsed ?: NO_LOCK
            preferences[LOCKOUT_DURATION] = next.lockoutDurationMs
            preferences[REARMED] = next.rearmedAfterBoot
            result = next
        }
        return checkNotNull(result)
    }

    private fun transitionBootAndExpire(
        state: FailureState,
        now: Long,
        currentBoot: Int
    ): FailureState {
        check(state.failures in 0..MAX_FAILURES)
        check(state.savedAtElapsed >= 0 && state.bootCount >= 0)
        check(state.lockoutDurationMs in 0..CaregiverAdmin.MAX_LOCKOUT_MS)
        state.lockedUntilElapsed?.let {
            check(it >= state.savedAtElapsed && it - state.savedAtElapsed <= CaregiverAdmin.MAX_LOCKOUT_MS)
            check(state.lockoutDurationMs > 0)
        } ?: check(state.lockoutDurationMs == 0L)
        check(state.bootCount >= 0) { "Invalid boot count" }
        if (state.bootCount != currentBoot) {
            val rearm = state.lockedUntilElapsed != null && !state.rearmedAfterBoot
            val duration = if (rearm) state.lockoutDurationMs.coerceIn(0, CaregiverAdmin.MAX_LOCKOUT_MS) else 0
            return state.copy(
                lockedUntilElapsed = if (rearm && duration > 0) now + duration else null,
                savedAtElapsed = now,
                bootCount = currentBoot,
                lockoutDurationMs = duration,
                rearmedAfterBoot = true
            )
        }
        validate(state, now, allowExpiredLockout = true)
        if (state.lockedUntilElapsed != null && now >= state.lockedUntilElapsed) {
            return state.copy(
                lockedUntilElapsed = null,
                savedAtElapsed = now,
                lockoutDurationMs = 0
            )
        }
        state.lockedUntilElapsed?.let { until ->
            return state.copy(savedAtElapsed = now, lockoutDurationMs = until - now)
        }
        return state
    }

    private fun decode(preferences: Preferences): FailureState {
        check(preferences.contains(FAILURES) && preferences.contains(SAVED_AT) &&
            preferences.contains(BOOT_COUNT) && preferences.contains(LOCKED_UNTIL) &&
            preferences.contains(LOCKOUT_DURATION) && preferences.contains(REARMED)) {
            "Incomplete attempt state"
        }
        val rawUntil = preferences[LOCKED_UNTIL]!!
        return FailureState(
            failures = preferences[FAILURES]!!,
            lockedUntilElapsed = rawUntil.takeUnless { it == NO_LOCK },
            savedAtElapsed = preferences[SAVED_AT]!!,
            bootCount = preferences[BOOT_COUNT]!!,
            lockoutDurationMs = preferences[LOCKOUT_DURATION]!!,
            rearmedAfterBoot = preferences[REARMED]!!
        )
    }

    private fun validate(state: FailureState, now: Long, allowExpiredLockout: Boolean = false) {
        check(state.failures in 0..MAX_FAILURES)
        check(state.savedAtElapsed >= 0 && state.bootCount >= 0)
        check(now >= state.savedAtElapsed) { "Monotonic clock receded without boot change" }
        check(state.lockoutDurationMs in 0..CaregiverAdmin.MAX_LOCKOUT_MS)
        state.lockedUntilElapsed?.let {
            if (!allowExpiredLockout) check(it >= now) { "Expired lockout must be cleared transactionally" }
            check(it >= state.savedAtElapsed)
            if (it > now) check(it - now <= CaregiverAdmin.MAX_LOCKOUT_MS)
            check(state.lockoutDurationMs > 0)
        }
    }

    companion object {
        private val FAILURES = AttemptKeys.FAILURES
        private val SAVED_AT = AttemptKeys.SAVED_AT
        private val BOOT_COUNT = AttemptKeys.BOOT_COUNT
        private val LOCKED_UNTIL = AttemptKeys.LOCKED_UNTIL
        private val LOCKOUT_DURATION = AttemptKeys.LOCKOUT_DURATION
        private val REARMED = AttemptKeys.REARMED
        private const val NO_LOCK = -1L
        private const val MAX_FAILURES = 10_000
    }
}

private val PIN_SALT = stringPreferencesKey("pin_salt")
private val PIN_VERIFIER = stringPreferencesKey("pin_verifier")

private object AttemptKeys {
    val FAILURES = intPreferencesKey("failures")
    val SAVED_AT = longPreferencesKey("saved_at_elapsed")
    val BOOT_COUNT = intPreferencesKey("boot_count")
    val LOCKED_UNTIL = longPreferencesKey("locked_until_elapsed")
    val LOCKOUT_DURATION = longPreferencesKey("lockout_duration_ms")
    val REARMED = androidx.datastore.preferences.core.booleanPreferencesKey("rearmed")
}

/**
 * HMAC verifier + random salt in DataStore; non-exportable HMAC key in Android Keystore.
 * A Keystore alias without DataStore data, or partial data, requires recovery. It is impossible
 * to distinguish fresh installation from simultaneous loss of both alias and data. Callers provide
 * PIN char arrays; temporary encoded bytes are cleared best-effort, but VM/caller copies cannot
 * be guaranteed erased.
 */
class KeystorePinVerifier(
    private val dataStore: DataStore<Preferences>,
    private val keyStore: () -> KeyStore = {
        KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
    }
) : PinVerifier {
    constructor(context: Context) : this(context.caregiverAdminDataStore)

    override suspend fun isConfigured(): Boolean {
        val prefs = dataStore.data.first()
        return prefs.contains(PIN_SALT) || prefs.contains(PIN_VERIFIER) || keyExists()
    }

    override suspend fun enroll(pin: CharArray, initialState: FailureState) {
        require(
            initialState.failures == 0 && initialState.lockedUntilElapsed == null &&
                initialState.savedAtElapsed >= 0 && initialState.bootCount >= 0 &&
                initialState.lockoutDurationMs == 0L && !initialState.rearmedAfterBoot
        )
        val keyWasAbsent = !keyExists()
        try {
            dataStore.edit { prefs ->
                if (prefs.contains(PIN_SALT) || prefs.contains(PIN_VERIFIER) || keyExists()) {
                    throw RecoveryNeededException()
                }
                val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
                var digest: ByteArray? = null
                try {
                    digest = hmac(pin, salt, createKey = true)
                    prefs[PIN_SALT] = encode(salt)
                    prefs[PIN_VERIFIER] = encode(digest)
                    prefs[AttemptKeys.FAILURES] = initialState.failures
                    prefs[AttemptKeys.SAVED_AT] = initialState.savedAtElapsed
                    prefs[AttemptKeys.BOOT_COUNT] = initialState.bootCount
                    prefs[AttemptKeys.LOCKED_UNTIL] = initialState.lockedUntilElapsed ?: -1L
                    prefs[AttemptKeys.LOCKOUT_DURATION] = initialState.lockoutDurationMs
                    prefs[AttemptKeys.REARMED] = initialState.rearmedAfterBoot
                } finally {
                    salt.fill(0)
                    digest?.fill(0)
                }
            }
        } catch (failure: Exception) {
            // If DataStore proves no credential was published, remove only the key created by this
            // attempted fresh enrollment. If reading is uncertain, keep the key and fail closed.
            if (keyWasAbsent) {
                val state = try { dataStore.data.first() } catch (_: Exception) { null }
                if (state != null && !state.contains(PIN_SALT) && !state.contains(PIN_VERIFIER)) {
                    runCatching { keyStore().deleteEntry(KEY_ALIAS) }
                }
            }
            throw failure
        }
    }

    override suspend fun replace(pin: CharArray) {
        dataStore.edit { prefs ->
            if (!prefs.contains(PIN_SALT) || !prefs.contains(PIN_VERIFIER) || !keyExists()) {
                throw RecoveryNeededException()
            }
            val salt = ByteArray(SALT_BYTES).also(SecureRandom()::nextBytes)
            var digest: ByteArray? = null
            try {
                digest = hmac(pin, salt, createKey = false)
                prefs[PIN_SALT] = encode(salt)
                prefs[PIN_VERIFIER] = encode(digest)
            } finally {
                salt.fill(0)
                digest?.fill(0)
            }
        }
    }

    override suspend fun verify(pin: CharArray): PinVerification {
        val prefs = dataStore.data.first()
        val hasSalt = prefs.contains(PIN_SALT)
        val hasVerifier = prefs.contains(PIN_VERIFIER)
        if (!hasSalt && !hasVerifier) return if (keyExists()) PinVerification.KeyUnavailable else PinVerification.NotConfigured
        if (!hasSalt || !hasVerifier || !keyExists()) return PinVerification.KeyUnavailable
        var decodedSalt: ByteArray? = null
        var decodedExpected: ByteArray? = null
        try {
            decodedSalt = decode(prefs[PIN_SALT]!!)
            decodedExpected = decode(prefs[PIN_VERIFIER]!!)
        } catch (_: Exception) {
            decodedSalt?.fill(0)
            decodedExpected?.fill(0)
            return PinVerification.KeyUnavailable
        }
        val salt = checkNotNull(decodedSalt)
        val expected = checkNotNull(decodedExpected)
        if (salt.size != SALT_BYTES || expected.size != DIGEST_BYTES) {
            salt.fill(0)
            expected.fill(0)
            return PinVerification.KeyUnavailable
        }
        val actual = try { hmac(pin, salt, createKey = false) } catch (_: Exception) {
            salt.fill(0); expected.fill(0)
            return PinVerification.KeyUnavailable
        }
        return try {
            if (MessageDigest.isEqual(expected, actual)) PinVerification.Valid else PinVerification.Invalid
        } finally {
            salt.fill(0); expected.fill(0); actual.fill(0)
        }
    }

    private fun keyExists() = keyStore().getKey(KEY_ALIAS, null) is SecretKey

    private fun hmac(pin: CharArray, salt: ByteArray, createKey: Boolean): ByteArray {
        val keyStoreNow = keyStore()
        val key = keyStoreNow.getKey(KEY_ALIAS, null) as? SecretKey ?: if (createKey) {
            val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_HMAC_SHA256, "AndroidKeyStore")
            generator.init(
                KeyGenParameterSpec.Builder(
                    KEY_ALIAS,
                    KeyProperties.PURPOSE_SIGN or KeyProperties.PURPOSE_VERIFY
                ).setDigests(KeyProperties.DIGEST_SHA256).build()
            )
            generator.generateKey()
        } else {
            throw RecoveryNeededException()
        }
        val mac = Mac.getInstance("HmacSHA256")
        mac.init(key)
        val encoded = Charsets.UTF_8.newEncoder().encode(java.nio.CharBuffer.wrap(pin))
        val pinBytes = ByteArray(encoded.remaining()).also(encoded::get)
        return try { mac.update(salt); mac.doFinal(pinBytes) } finally {
            pinBytes.fill(0)
            if (encoded.hasArray()) encoded.array().fill(0)
        }
    }

    private fun encode(value: ByteArray) = android.util.Base64.encodeToString(value, android.util.Base64.NO_WRAP)
    private fun decode(value: String) = android.util.Base64.decode(value, android.util.Base64.NO_WRAP)

    companion object {
        private const val KEY_ALIAS = "org.zelo.admin.pin.hmac.v1"
        private const val SALT_BYTES = 32
        private const val DIGEST_BYTES = 32
    }
}
