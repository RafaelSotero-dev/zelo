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
import kotlinx.coroutines.cancel
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.zelo.profile.ProfileStore
import java.io.File

class ProfileStoreTest {
    @Test
    fun persistsAndRecoversAfterStoreRestart() = runBlocking {
        val file = File.createTempFile("zelo-profile", ".preferences_pb").apply { delete() }
        val firstScope = CoroutineScope(Dispatchers.IO + SupervisorJob())
        val first = ProfileStore(PreferenceDataStoreFactory.create(scope = firstScope) { file })
        val expected = Profile(listOf("phone", "org.example.app"), 72)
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
    fun duplicateIdsInPersistedDataAreRejected() {
        runBlocking {
            val (file, scope, dataStore, store) = newStore()
            try {
                dataStore.edit {
                    it[stringPreferencesKey("destination_ids")] = "5:phone\u00005:phone"
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[intPreferencesKey("version")] = 1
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
                    it[intPreferencesKey("icon_size_dp")] = 64
                    it[intPreferencesKey("version")] = 1
                }
                assertThrows(IllegalArgumentException::class.java) { runBlocking { store.load() } }
            } finally {
                scope.cancel()
                file.delete()
            }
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
