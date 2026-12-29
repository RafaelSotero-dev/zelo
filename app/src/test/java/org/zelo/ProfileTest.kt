package org.zelo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import org.zelo.profile.ContactReference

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

    @Test
    fun rejectsDuplicateEmergencyContactReferences() {
        val reference = ContactReference("lookup-token", "+5511999999999")
        assertThrows(IllegalArgumentException::class.java) {
            Profile(emptyList(), 64, listOf(reference, reference))
        }
    }

    @Test
    fun contactReferenceValidationAndStringRepresentationProtectPersonalData() {
        val reference = ContactReference("lookup-private", "+5511999999999")
        assertEquals("ContactReference([redacted])", reference.toString())
        assertThrows(IllegalArgumentException::class.java) {
            ContactReference("lookup-private", "+55+11999999999")
        }
        assertThrows(IllegalArgumentException::class.java) {
            ContactReference("lookup-private", "11 (99999) 9999")
        }
    }
}
