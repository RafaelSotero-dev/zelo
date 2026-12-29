package org.zelo.profile

import android.content.Context
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.preferencesDataStore
import kotlinx.coroutines.flow.first
import org.zelo.Profile

private val Context.profileDataStore by preferencesDataStore(name = "profile")

/**
 * Stores only validated profiles. IDs use length-prefixed encoding so arbitrary app identifiers are
 * preserved without delimiter ambiguity. A malformed persisted profile is surfaced, never
 * silently replaced with a default or partially published.
 */
class ProfileStore(private val dataStore: DataStore<Preferences>) {
    suspend fun save(profile: Profile) {
        // Revalidate a detached snapshot before entering the single DataStore transaction.
        val snapshot = Profile(
            profile.destinationIds.toList(),
            profile.iconSizeDp,
            profile.emergencyContacts.toList()
        )
        dataStore.edit { preferences ->
            preferences[DESTINATIONS] = encodeIds(snapshot.destinationIds)
            preferences[EMERGENCY_CONTACTS] = encodeContacts(snapshot.emergencyContacts)
            preferences[ICON_SIZE] = snapshot.iconSizeDp
            preferences[VERSION] = CURRENT_VERSION
        }
    }

    suspend fun load(): Profile? {
        var preferences = dataStore.data.first()
        if (preferences.asMap().isEmpty()) return null
        if (preferences[VERSION] == LEGACY_VERSION) {
            // Reject corrupt v1 snapshots before entering a transaction that could migrate them.
            validateLegacy(preferences)
            dataStore.edit { current ->
                if (current[VERSION] == LEGACY_VERSION) {
                    // Revalidate the transaction's current snapshot, so a concurrent change cannot
                    // cause corrupted v1 values to be stamped as v2.
                    validateLegacy(current)
                    // Version 1 had no contact field. Preserve all existing profile values.
                    current[EMERGENCY_CONTACTS] = ""
                    current[VERSION] = CURRENT_VERSION
                }
            }
            preferences = dataStore.data.first()
        }
        check(preferences[VERSION] == CURRENT_VERSION) { "Unsupported profile version" }
        val ids = decodeIds(checkNotNull(preferences[DESTINATIONS]) { "Missing destinations" })
        val size = checkNotNull(preferences[ICON_SIZE]) { "Missing icon size" }
        val contacts = decodeContacts(
            checkNotNull(preferences[EMERGENCY_CONTACTS]) { "Missing emergency contacts" }
        )
        return Profile(ids, size, contacts)
    }

    companion object {
        private const val LEGACY_VERSION = 1
        private const val CURRENT_VERSION = 2
        private val DESTINATIONS = stringPreferencesKey("destination_ids")
        private val EMERGENCY_CONTACTS = stringPreferencesKey("emergency_contacts")
        private val ICON_SIZE = intPreferencesKey("icon_size_dp")
        private val VERSION = intPreferencesKey("version")

        fun from(context: Context) = ProfileStore(context.profileDataStore)

        private fun validateLegacy(preferences: Preferences) {
            val ids = decodeIds(checkNotNull(preferences[DESTINATIONS]) { "Missing destinations" })
            val size = checkNotNull(preferences[ICON_SIZE]) { "Missing icon size" }
            Profile(ids, size)
        }

        internal fun encodeIds(ids: List<String>): String =
            ids.joinToString(separator = "\u0000") { it.length.toString() + ":" + it }

        internal fun decodeIds(encoded: String): List<String> {
            val result = mutableListOf<String>()
            var offset = 0
            while (offset < encoded.length) {
                val separator = encoded.indexOf(':', offset)
                require(separator > offset) { "Invalid profile encoding" }
                val lengthText = encoded.substring(offset, separator)
                require(lengthText.all { it in '0'..'9' }) { "Invalid profile ID length" }
                require(lengthText == "0" || lengthText[0] != '0') { "Non-canonical profile ID length" }
                val length = lengthText.toIntOrNull()
                    ?: error("Invalid profile ID length")
                require(length >= 0) { "Invalid profile ID length" }
                val start = separator + 1
                val end = start + length
                require(end <= encoded.length) { "Truncated profile ID" }
                val id = encoded.substring(start, end)
                require(id.isNotBlank()) { "Empty profile destination ID" }
                result += id
                offset = end
                if (offset < encoded.length) {
                    require(encoded[offset] == '\u0000') { "Invalid profile separator" }
                    offset++
                    require(offset < encoded.length) { "Trailing profile separator" }
                }
            }
            return result
        }

        internal fun encodeContacts(contacts: List<ContactReference>): String =
            encodeIds(contacts.flatMap { listOf(it.lookupKey, it.phoneNumberKey) })

        internal fun decodeContacts(encoded: String): List<ContactReference> {
            val fields = decodeIds(encoded)
            require(fields.size % 2 == 0) { "Incomplete contact reference" }
            val contacts = fields.chunked(2).map { ContactReference(it[0], it[1]) }
            require(contacts.distinct().size == contacts.size) { "Duplicate contact references" }
            return contacts
        }
    }
}
