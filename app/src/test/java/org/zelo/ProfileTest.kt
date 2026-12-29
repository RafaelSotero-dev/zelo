package org.zelo

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertThrows
import org.junit.Test
import org.zelo.profile.ContactReference
import org.zelo.profile.EmergencyCategory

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
        val reference = ContactReference("lookup-private", "+55 (11) 99999-9999 ext. 7")
        assertEquals("ContactReference([redacted])", reference.toString())
        assertThrows(IllegalArgumentException::class.java) {
            ContactReference("lookup-private", "+")
        }
        assertThrows(IllegalArgumentException::class.java) { ContactReference("lookup-private", "ext.") }
        assertFalse(reference.toString().contains("lookup-private"))
        assertFalse(reference.toString().contains("99999"))
    }

    @Test
    fun profileDefensivelyCopiesEmergencyContactListAndRedactsItsString() {
        val source = mutableListOf(ContactReference("private-lookup", "+44 20 1234 5678"))
        val profile = Profile(emptyList(), 64, source)
        source.clear()

        assertEquals(1, profile.emergencyContacts.size)
        assertFalse(profile.toString().contains("private-lookup"))
        assertFalse(profile.toString().contains("1234"))
        assertThrows(UnsupportedOperationException::class.java) {
            @Suppress("UNCHECKED_CAST")
            (profile.emergencyContacts as MutableList<ContactReference>).clear()
        }
    }

    @Test
    fun emergencyNumberConfigurationIsOptionalAndDefensivelyCopied() {
        val source = linkedMapOf(
            EmergencyCategory.POLICE to "+1 (202) 555-0101",
            EmergencyCategory.CIVIL_DEFENSE to "112 ext 4"
        )
        val profile = Profile(emptyList(), 64, emergencyNumbers = source)
        source[EmergencyCategory.POLICE] = "999"
        source[EmergencyCategory.FIRE] = "911"

        assertEquals(
            mapOf(
                EmergencyCategory.POLICE to "+1 (202) 555-0101",
                EmergencyCategory.CIVIL_DEFENSE to "112 ext 4"
            ),
            profile.emergencyNumbers
        )
        assertEquals(0, Profile(emptyList(), 64).emergencyNumbers.size)
        assertFalse(profile.toString().contains("555-0101"))
        assertThrows(UnsupportedOperationException::class.java) {
            @Suppress("UNCHECKED_CAST")
            (profile.emergencyNumbers as MutableMap<EmergencyCategory, String>)[EmergencyCategory.FIRE] = "911"
        }
    }

    @Test
    fun emergencyNumbersRequireNonWhitespaceAndAtLeastOneDigitWithoutNormalizing() {
        assertEquals(
            "+55 (11) 99999-9999 ramal 7",
            Profile(
                emptyList(), 64,
                emergencyNumbers = mapOf(EmergencyCategory.AMBULANCE to "+55 (11) 99999-9999 ramal 7")
            ).emergencyNumbers[EmergencyCategory.AMBULANCE]
        )
        assertThrows(IllegalArgumentException::class.java) {
            Profile(emptyList(), 64, emergencyNumbers = mapOf(EmergencyCategory.POLICE to "  "))
        }
        assertThrows(IllegalArgumentException::class.java) {
            Profile(emptyList(), 64, emergencyNumbers = mapOf(EmergencyCategory.POLICE to "+"))
        }
    }
}
