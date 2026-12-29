package org.zelo

import android.content.pm.ApplicationInfo
import androidx.datastore.core.DataStore
import androidx.datastore.preferences.core.Preferences
import androidx.datastore.preferences.core.PreferenceDataStoreFactory
import androidx.datastore.preferences.core.edit
import androidx.datastore.preferences.core.intPreferencesKey
import androidx.datastore.preferences.core.stringPreferencesKey
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test
import org.junit.runner.RunWith
import org.zelo.profile.ContactReference
import org.zelo.profile.EmergencyCategory
import org.zelo.profile.ProfileStore
import java.io.File
import java.util.UUID

@RunWith(AndroidJUnit4::class)
class ProfileStoreInstrumentedTest {
    @Test
    fun realDataStoreRecoversSavedProfileAfterStoreScopeRestart() = runBlocking {
        val fixture = newStore()
        try {
            val expected = Profile(
                listOf("phone", "org.example.app"), 72,
                listOf(ContactReference("lookup-token", "+5511999999999")),
                mapOf(
                    EmergencyCategory.POLICE to "+1 (202) 555-0101",
                    EmergencyCategory.FIRE to "112",
                    EmergencyCategory.AMBULANCE to "+44 20 1234 5678",
                    EmergencyCategory.CIVIL_DEFENSE to "123 ext. 4"
                )
            )
            fixture.store.save(expected)
            fixture.close()

            val restarted = newStore(fixture.file)
            try {
                assertEquals(expected, restarted.store.load())
            } finally {
                restarted.close()
            }
        } finally {
            fixture.close()
            fixture.file.delete()
        }
    }

    @Test
    fun realDataStoreRejectsPersistedDuplicateDestinations() {
        runBlocking {
            val fixture = newStore()
            try {
                fixture.dataStore.edit {
                    it[stringPreferencesKey("destination_ids")] = "5:phone\u00005:phone"
                    it[stringPreferencesKey("emergency_contacts")] = ""
                    it[stringPreferencesKey("emergency_numbers")] = ""
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[intPreferencesKey("version")] = 3
                }
                assertThrows(IllegalArgumentException::class.java) {
                    runBlocking { fixture.store.load() }
                }
            } finally {
                fixture.close()
                fixture.file.delete()
            }
        }
    }

    @Test
    fun realDataStoreRejectsMalformedAndNonCanonicalPersistedEncoding() {
        runBlocking {
            val fixture = newStore()
            try {
                fixture.dataStore.edit {
                    it[stringPreferencesKey("destination_ids")] = "5:phone\u0000"
                    it[stringPreferencesKey("emergency_contacts")] = ""
                    it[stringPreferencesKey("emergency_numbers")] = ""
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[intPreferencesKey("version")] = 3
                }
                assertThrows(IllegalArgumentException::class.java) {
                    runBlocking { fixture.store.load() }
                }
            } finally {
                fixture.close()
                fixture.file.delete()
            }
        }
    }

    @Test
    fun realDataStoreMigratesVersionOneProfileAndKeepsItAcrossRestart() = runBlocking {
        val fixture = newStore()
        try {
            fixture.dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 1
            }
            assertEquals(Profile(listOf("phone"), 68), fixture.store.load())
            assertEquals(3, fixture.dataStore.data.first()[intPreferencesKey("version")])
            fixture.close()

            val restarted = newStore(fixture.file)
            try {
                assertEquals(Profile(listOf("phone"), 68), restarted.store.load())
            } finally {
                restarted.close()
            }
        } finally {
            fixture.close()
            fixture.file.delete()
        }
    }

    @Test
    fun realDataStoreMigratesVersionTwoPreservingContactsAndRestartsWithEmptyNumbers() = runBlocking {
        val fixture = newStore()
        val contact = ContactReference("lookup-v2", "+44 20 1234 5678")
        try {
            fixture.dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[stringPreferencesKey("emergency_contacts")] = ProfileStore.encodeContacts(listOf(contact))
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 2
            }
            assertEquals(Profile(listOf("phone"), 68, listOf(contact)), fixture.store.load())
            fixture.close()
            val restarted = newStore(fixture.file)
            try {
                assertEquals(Profile(listOf("phone"), 68, listOf(contact)), restarted.store.load())
            } finally {
                restarted.close()
            }
        } finally {
            fixture.close()
            fixture.file.delete()
        }
    }

    @Test
    fun realDataStoreDoesNotMutateCorruptVersionTwoPreferences() = runBlocking {
        val fixture = newStore()
        try {
            fixture.dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone"
                it[stringPreferencesKey("emergency_contacts")] =
                    "14:lookup-private\u000014:+5511999999999\u000014:lookup-private\u000014:+5511999999999"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 2
            }
            val before = fixture.dataStore.data.first().asMap().toMap()
            assertThrows(IllegalArgumentException::class.java) {
                runBlocking { fixture.store.load() }
            }
            assertEquals(before, fixture.dataStore.data.first().asMap().toMap())
        } finally {
            fixture.close()
            fixture.file.delete()
        }
    }

    @Test
    fun realDataStoreDoesNotMutateCorruptVersionOnePreferences() = runBlocking {
        val fixture = newStore()
        try {
            fixture.dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = "5:phone\u0000"
                it[intPreferencesKey("icon_size_dp")] = 68
                it[intPreferencesKey("version")] = 1
            }
            val before = fixture.dataStore.data.first().asMap().toMap()
            assertThrows(IllegalArgumentException::class.java) {
                runBlocking { fixture.store.load() }
            }
            assertEquals(before, fixture.dataStore.data.first().asMap().toMap())
        } finally {
            fixture.close()
            fixture.file.delete()
        }
    }

    @Test
    fun realDataStoreRejectsInvalidEmergencyPhoneValue(): Unit = runBlocking {
        val fixture = newStore()
        try {
            fixture.dataStore.edit {
                it[stringPreferencesKey("destination_ids")] = ""
                it[stringPreferencesKey("emergency_contacts")] = ""
                it[stringPreferencesKey("emergency_numbers")] = "6:police\u00001:+"
                it[intPreferencesKey("icon_size_dp")] = 64
                it[intPreferencesKey("version")] = 3
            }
            assertThrows(IllegalArgumentException::class.java) {
                runBlocking { fixture.store.load() }
            }
        } finally {
            fixture.close()
            fixture.file.delete()
        }
        Unit
    }

    @Test
    fun realDataStorePersistsOnlyConfiguredEmergencyCategories(): Unit = runBlocking {
        val fixture = newStore()
        try {
            val expected = Profile(
                emptyList(), 64,
                emergencyNumbers = mapOf(EmergencyCategory.CIVIL_DEFENSE to "+55 (61) 1234-5678")
            )
            fixture.store.save(expected)
            assertEquals(expected, fixture.store.load())
        } finally {
            fixture.close()
            fixture.file.delete()
        }
        Unit
    }

    @Test
    fun applicationProfileBackupIsDisabled() {
        val appInfo = InstrumentationRegistry.getInstrumentation().targetContext.applicationInfo
        assertFalse(appInfo.flags and ApplicationInfo.FLAG_ALLOW_BACKUP != 0)
    }

    private fun newStore(file: File = newTestFile()): StoreFixture {
        val scope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val dataStore: DataStore<Preferences> =
            PreferenceDataStoreFactory.create(scope = scope) { file }
        return StoreFixture(file, scope, dataStore, ProfileStore(dataStore))
    }

    private fun newTestFile(): File {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val directory = File(context.cacheDir, "profile-store-instrumented-test")
        check(directory.mkdirs() || directory.isDirectory)
        return File(directory, "${UUID.randomUUID()}.preferences_pb")
    }

    private data class StoreFixture(
        val file: File,
        val scope: CoroutineScope,
        val dataStore: DataStore<Preferences>,
        val store: ProfileStore
    ) {
        suspend fun close() {
            scope.coroutineContext[Job]!!.cancelAndJoin()
        }
    }
}
