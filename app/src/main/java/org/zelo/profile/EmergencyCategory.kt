package org.zelo.profile

/** Stable profile categories; regional phone numbers are caregiver-provided, never defaults. */
enum class EmergencyCategory(val storageId: String) {
    POLICE("police"),
    FIRE("fire"),
    AMBULANCE("ambulance"),
    CIVIL_DEFENSE("civil_defense");

    companion object {
        fun fromStorageId(value: String): EmergencyCategory =
            entries.firstOrNull { it.storageId == value }
                ?: error("Unknown emergency category")
    }
}

/**
 * Immutable category-to-exact caregiver-string configuration. Empty map means manual entry.
 * Values are persisted verbatim and are not ready-made dial URIs; Z017 must safely encode/validate
 * a configured value for the platform dialer without silently changing its meaning.
 */
class EmergencyNumbers(numbers: Map<EmergencyCategory, String> = emptyMap()) {
    val values: Map<EmergencyCategory, String> =
        java.util.Collections.unmodifiableMap(LinkedHashMap(numbers))

    init {
        require(values.values.all { number ->
            number.isNotBlank() && number.any { it.isDigit() }
        })
    }

    override fun equals(other: Any?): Boolean = other is EmergencyNumbers && values == other.values

    override fun hashCode(): Int = values.hashCode()

    override fun toString(): String = "EmergencyNumbers(configuredCategories=${values.size})"
}
