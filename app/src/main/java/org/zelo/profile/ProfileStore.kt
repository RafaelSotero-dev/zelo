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
            profile.emergencyContacts.toList(),
            profile.emergencyNumbers.toMap()
        )
        dataStore.edit { preferences ->
            preferences[DESTINATIONS] = encodeIds(snapshot.destinationIds)
            preferences[EMERGENCY_CONTACTS] = encodeContacts(snapshot.emergencyContacts)
            preferences[EMERGENCY_NUMBERS] = encodeEmergencyNumbers(snapshot.emergencyNumbers)
            preferences[ICON_SIZE] = snapshot.iconSizeDp
            preferences[VERSION] = CURRENT_VERSION
        }
    }

    suspend fun load(): Profile? {
        var preferences = dataStore.data.first()
        if (preferences.asMap().isEmpty()) return null
        val initialVersion = preferences[VERSION]
        if (initialVersion == VERSION_1 || initialVersion == VERSION_2) {
            // Reject corrupt legacy snapshots before entering a transaction that could migrate them.
            validateLegacy(preferences, initialVersion)
            dataStore.edit { current ->
                if (current[VERSION] == initialVersion) {
                    // Revalidate the transaction's current snapshot, so a concurrent change cannot
                    // cause corrupted v1/v2 values to be stamped as v3.
                    validateLegacy(current, initialVersion)
                    if (initialVersion == VERSION_1) current[EMERGENCY_CONTACTS] = ""
                    // Both legacy versions had no category phone configuration.
                    current[EMERGENCY_NUMBERS] = ""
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
        val numbers = decodeEmergencyNumbers(
            checkNotNull(preferences[EMERGENCY_NUMBERS]) { "Missing emergency numbers" }
        )
        return Profile(ids, size, contacts, numbers)
    }

    companion object {
        private const val VERSION_1 = 1
        private const val VERSION_2 = 2
        private const val CURRENT_VERSION = 3
        private val DESTINATIONS = stringPreferencesKey("destination_ids")
        private val EMERGENCY_CONTACTS = stringPreferencesKey("emergency_contacts")
        private val EMERGENCY_NUMBERS = stringPreferencesKey("emergency_numbers")
        private val ICON_SIZE = intPreferencesKey("icon_size_dp")
        private val VERSION = intPreferencesKey("version")

        fun from(context: Context) = ProfileStore(context.profileDataStore)

        private fun validateLegacy(preferences: Preferences, version: Int) {
            val ids = decodeIds(checkNotNull(preferences[DESTINATIONS]) { "Missing destinations" })
            val size = checkNotNull(preferences[ICON_SIZE]) { "Missing icon size" }
            val contacts = if (version == VERSION_2) {
                decodeContacts(checkNotNull(preferences[EMERGENCY_CONTACTS]) { "Missing emergency contacts" })
            } else {
                emptyList()
            }
            Profile(ids, size, contacts)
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

        internal fun encodeEmergencyNumbers(numbers: Map<EmergencyCategory, String>): String =
            encodeIds(numbers.flatMap { (category, number) -> listOf(category.storageId, number) })

        internal fun decodeEmergencyNumbers(encoded: String): Map<EmergencyCategory, String> {
            val fields = decodeIds(encoded)
            require(fields.size % 2 == 0) { "Incomplete emergency number configuration" }
            val numbers = LinkedHashMap<EmergencyCategory, String>()
            fields.chunked(2).forEach { (categoryId, number) ->
                val category = EmergencyCategory.fromStorageId(categoryId)
                require(numbers.put(category, number) == null) { "Duplicate emergency category" }
            }
            return org.zelo.profile.EmergencyNumbers(numbers).values
        }
    }
}
