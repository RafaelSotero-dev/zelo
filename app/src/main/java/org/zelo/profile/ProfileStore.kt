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
        dataStore.edit { preferences ->
            preferences[DESTINATIONS] = encodeIds(profile.destinationIds)
            preferences[ICON_SIZE] = profile.iconSizeDp
            preferences[VERSION] = CURRENT_VERSION
        }
    }

    suspend fun load(): Profile? {
        val preferences = dataStore.data.first()
        if (preferences.asMap().isEmpty()) return null
        check(preferences[VERSION] == CURRENT_VERSION) { "Unsupported profile version" }
        val ids = decodeIds(checkNotNull(preferences[DESTINATIONS]) { "Missing destinations" })
        val size = checkNotNull(preferences[ICON_SIZE]) { "Missing icon size" }
        return Profile(ids, size)
    }

    companion object {
        private const val CURRENT_VERSION = 1
        private val DESTINATIONS = stringPreferencesKey("destination_ids")
        private val ICON_SIZE = intPreferencesKey("icon_size_dp")
        private val VERSION = intPreferencesKey("version")

        fun from(context: Context) = ProfileStore(context.profileDataStore)

        internal fun encodeIds(ids: List<String>): String =
            ids.joinToString(separator = "\u0000") { it.length.toString() + ":" + it }

        internal fun decodeIds(encoded: String): List<String> {
            val result = mutableListOf<String>()
            var offset = 0
            while (offset < encoded.length) {
                val separator = encoded.indexOf(':', offset)
                require(separator > offset) { "Invalid profile encoding" }
                val length = encoded.substring(offset, separator).toIntOrNull()
                    ?: error("Invalid profile ID length")
                require(length >= 0) { "Invalid profile ID length" }
                val start = separator + 1
                val end = start + length
                require(end <= encoded.length) { "Truncated profile ID" }
                result += encoded.substring(start, end)
                offset = end
                if (offset < encoded.length) {
                    require(encoded[offset] == '\u0000') { "Invalid profile separator" }
                    offset++
                }
            }
            return result
        }
    }
}
