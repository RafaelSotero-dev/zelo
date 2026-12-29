package org.zelo

import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import org.zelo.profile.ContactReference
import org.zelo.profile.EmergencyCategory
import org.zelo.profile.ProfileStore
import java.io.File

class ProfileStoreTest {
    @Test
    fun profileDefensivelyCopiesInputAndDoesNotExposeMutableDestinations() {
        val source = mutableListOf("phone", "messages")
        val profile = Profile(source, 64)
        source[0] = "corrupted"
        source += "extra"

        assertEquals(listOf("phone", "messages"), profile.destinationIds)
        assertThrows(UnsupportedOperationException::class.java) {
            @Suppress("UNCHECKED_CAST")
            (profile.destinationIds as MutableList<String>).add("third")
        }
    }

    @Test
    fun concurrentSavesNeverPublishPartialOrInvalidProfiles() = runBlocking {
        val (file, scope, _, store) = newStore()
        try {
            val profiles = (0 until 24).map {
                Profile(
                    listOf("app-$it", "phone"), 56 + it,
                    listOf(ContactReference("lookup-$it", listOf("+1 202-555-0101", "+44 20 1234 5678 ext 9", "123")[it % 3])),
                    mapOf(EmergencyCategory.entries[it % EmergencyCategory.entries.size] to "+1 555 010$it")
                )
            }
            profiles.map { profile ->
                async(Dispatchers.IO) { store.save(profile) }
            }.awaitAll()
            assertTrue(profiles.contains(store.load()))
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun exactProviderPhoneStringsRoundTripWithoutSeparatorCollisions() = runBlocking {
        val variants = listOf(
            "+1 (202) 555-0101",
            "+44 20 1234 5678",
            "123",
            "+55 (11) 99999-9999 ext. 7",
            "tel:1\u0000private:extension"
        )
        val contacts = variants.mapIndexed { index, number ->
            ContactReference("lookup:$index\u0000key", number)
        }
        val (file, scope, _, store) = newStore()
        try {
            val expected = Profile(emptyList(), 64, contacts)
            store.save(expected)
            assertEquals(expected, store.load())
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun emergencyNumbersForAllCategoriesRoundTripAndMissingCategoriesStayEmpty() = runBlocking {
        val all = linkedMapOf(
            EmergencyCategory.POLICE to "+1 (202) 555-0101",
            EmergencyCategory.FIRE to "112\u0000ext:4",
            EmergencyCategory.AMBULANCE to "+44 20 1234 5678",
            EmergencyCategory.CIVIL_DEFENSE to "123 ext. 4"
        )
        val (file, scope, _, store) = newStore()
        try {
            val expected = Profile(emptyList(), 64, emergencyNumbers = all)
            store.save(expected)
            assertEquals(expected, store.load())
            val selected = Profile(emptyList(), 64, emergencyNumbers = mapOf(EmergencyCategory.FIRE to "911"))
            store.save(selected)
            assertEquals(selected, store.load())
            assertEquals(emptyMap<EmergencyCategory, String>(), Profile(emptyList(), 64).emergencyNumbers)
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun persistsAndRecoversAfterStoreRestart() = runBlocking {
        val file = File.createTempFile("zelo-profile", ".preferences_pb").apply { delete() }
        val firstScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val first = ProfileStore(PreferenceDataStoreFactory.create(scope = firstScope) { file })
        val expected = Profile(
            listOf("phone", "org.example.app"), 72,
            listOf(ContactReference("lookup-token", "+5511999999999")),
            mapOf(
                EmergencyCategory.POLICE to "+1 (202) 555-0101",
                EmergencyCategory.CIVIL_DEFENSE to "112 ext 4"
            )
        )
        first.save(expected)
        firstScope.cancel()
        firstScope.coroutineContext[Job]!!.join()

        val secondScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        try {
            val restarted = ProfileStore(PreferenceDataStoreFactory.create(scope = secondScope) { file })
            assertEquals(expected, restarted.load())
        } finally {
            secondScope.cancel()
            file.delete()
        }
    }

    @Test
    fun migratesVersionOneProfileWithoutChangingExistingValues() = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 1
            }
            assertEquals(Profile(listOf("phone"), 68), store.load())
            assertEquals(3, dataStore.data.first()[intPreferencesKey("version")])
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun migratesVersionTwoPreservingContactsAndInitializesNumbersEmpty() = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        val contact = ContactReference("lookup-v2", "+44 20 1234 5678")
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[stringPreferencesKey("emergency_contacts")] = ProfileStore.encodeContacts(listOf(contact))
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 2
            }
            assertEquals(Profile(listOf("phone"), 68, listOf(contact)), store.load())
            assertEquals(3, dataStore.data.first()[intPreferencesKey("version")])
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun corruptVersionOneMigrationLeavesPreferencesByteEquivalent() = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone\u0000"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 1
            }
            val before = dataStore.data.first().asMap().toMap()
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            val after = dataStore.data.first().asMap().toMap()
            assertEquals(before, after)
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun corruptVersionTwoMigrationLeavesPreferencesByteEquivalent() = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[stringPreferencesKey("emergency_contacts")] =
                    "14:lookup-private\u000014:+5511999999999\u000014:lookup-private\u000014:+5511999999999"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 2
            }
            val before = dataStore.data.first().asMap().toMap()
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            assertEquals(before, dataStore.data.first().asMap().toMap())
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun concurrentLegacyLoadsMigrateOnceAndConcurrentContactSavesStayWhole() = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[intPreferencesKey("icon_size_dp")] = 64
                it[intPreferencesKey("version")] = 1
            }
            val migrated = (0 until 8).map { async(Dispatchers.IO) { store.load() } }.awaitAll()
            assertTrue(migrated.all { it == Profile(listOf("phone"), 64) })
            assertEquals(3, dataStore.data.first()[intPreferencesKey("version")])

            val profiles = (0 until 16).map {
                Profile(
                    listOf("app-$it"), 64,
                    listOf(ContactReference("lookup-$it", "+1 555 010$it")),
                    mapOf(EmergencyCategory.entries[it % EmergencyCategory.entries.size] to "+44 20 1234 56$it")
                )
            }
            profiles.map { async(Dispatchers.IO) { store.save(it) } }.awaitAll()
            assertTrue(profiles.contains(store.load()))
        } finally {
            scope.cancel()
            file.delete()
        }
    }

    @Test
    fun rejectsMalformedOrInvalidPersistedEmergencyNumberConfigurations(): Unit = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = ""
                it[stringPreferencesKey("emergency_contacts")] = ""
                it[stringPreferencesKey("emergency_numbers")] = "6:police\u0000"
                it[intPreferencesKey("icon_size_dp")] = 64
                it[intPreferencesKey("version")] = 3
            }
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            dataStore.edit {
                it[stringPreferencesKey("emergency_numbers")] = "6:police\u00001:+"
            }
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            dataStore.edit {
                it[stringPreferencesKey("emergency_numbers")] = "7:unknown\u00003:911"
            }
            assertThrows(IllegalStateException::class.java) { runBlocking { store.load() } }
            dataStore.edit {
                it[stringPreferencesKey("emergency_numbers")] =
                    ProfileStore.encodeIds(listOf("police", "911", "police", "112"))
            }
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
        } finally {
            scope.cancel()
            file.delete()
        }
        Unit
    }

    @Test
    fun rejectsDuplicatePersistedContactReferencesAndIncompleteEncoding(): Unit = runBlocking {
        val (file, scope, dataStore, store) = newStore()
        try {
            dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[stringPreferencesKey("emergency_contacts")] =
                    "14:lookup-private\u000014:+5511999999999\u000014:lookup-private\u000014:+5511999999999"
                it[intPreferencesKey("icon_size_dp")] = 64
                it[stringPreferencesKey("emergency_numbers")] = ""
                it[intPreferencesKey("version")] = 3
            }
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            dataStore.edit { it[stringPreferencesKey("emergency_contacts")] = "14:lookup-private" }
            assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
        } finally {
            scope.cancel()
            file.delete()
        }
        Unit
    }

    @Test
    fun duplicateIdsInPersistedDataAreRejected() {
        runBlocking {
            val (file, scope, dataStore, store) = newStore()
            try {
                dataStore.edit {
                    it[stringPreferencesKey("destination_ids")] = "5:phone\u00005:phone"
                    it[stringPreferencesKey("emergency_contacts")] = ""
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[stringPreferencesKey("emergency_numbers")] = ""
                    it[intPreferencesKey("version")] = 3
                }
                assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            } finally {
                scope.cancel()
                file.delete()
            }
        }
    }

    @Test
    fun malformedPersistedDataIsRejectedRatherThanReplaced() {
        runBlocking {
            val (file, scope, dataStore, store) = newStore()
            try {
                dataStore.edit {
                    it[stringPreferencesKey("destination_ids")] = "bad"
                    it[stringPreferencesKey("emergency_contacts")] = ""
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[stringPreferencesKey("emergency_numbers")] = ""
                    it[intPreferencesKey("version")] = 3
                }
                assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            } finally {
                scope.cancel()
                file.delete()
            }
        }
    }

    @Test
    fun decoderRejectsTrailingSeparatorAndNonCanonicalLengths() {
        assertThrows(IllegalArgumentException::class.java) {
            ProfileStore.decodeIds("5:phone\u0000")
        }
        assertThrows(IllegalArgumentException::class.java) {
            ProfileStore.decodeIds("05:phone")
        }
        assertThrows(IllegalArgumentException::class.java) {
            ProfileStore.decodeIds("0:")
        }
    }

    private fun newStore(): StoreFixture {
        val file = File.createTempFile("zelo-profile", ".preferences_pb").apply { delete() }
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val dataStore: DataStore<Preferences> = PreferenceDataStoreFactory.create(scope = scope) { file }
        return StoreFixture(file, scope, dataStore, ProfileStore(dataStore))
    }

    private data class StoreFixture(
        val file: File,
        val scope: CoroutineScope,
        val dataStore: DataStore<Preferences>,
        val store: ProfileStore
    )
}
