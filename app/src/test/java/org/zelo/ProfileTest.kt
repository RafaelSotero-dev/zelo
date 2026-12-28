package org.zelo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test

class ProfileTest {
    @Test
    fun acceptsOrderedDestinationsAndPositiveIconSize() {
        val profile = Profile(listOf("phone", "messages"), iconSizeDp = 64)

        assertEquals(listOf("phone", "messages"), profile.destinationIds)
        assertEquals(64, profile.iconSizeDp)
    }

    @Test
    fun acceptsEmptyDestinationList() {
        assertEquals(Profile(emptyList(), 64), Profile(emptyList(), 64))
    }

    @Test
    fun rejectsDuplicateDestinations() {
        assertThrows(IllegalArgumentException::class.java) {
            Profile(listOf("phone", "phone"), iconSizeDp = 64)
        }
    }

    @Test
    fun rejectsZeroIconSize() {
        assertThrows(IllegalArgumentException::class.java) {
            Profile(listOf("phone"), iconSizeDp = 0)
        }
    }

    @Test
    fun rejectsNegativeIconSize() {
        assertThrows(IllegalArgumentException::class.java) {
            Profile(listOf("phone"), iconSizeDp = -1)
        }
    }
}
