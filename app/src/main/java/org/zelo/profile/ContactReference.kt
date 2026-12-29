package org.zelo.profile

/**
 * Persistable selector for one phone belonging to a Contacts Provider lookup key.
 *
 * Stores the exact selected provider phone string without normalization; formatting changes or
 * removal can invalidate it. If the selected phone is missing or changed, do not open a call and
 * require the caregiver to select it again. Following the resolved contact is subject to provider
 * limitations and does not guarantee stable identity. Z009 must implement picker selection,
 * consent/denial for contact queries, current resolution, and confirmation before opening the dialer.
 * This reference intentionally has no data-class toString(), because its fields are personal data.
 */
class ContactReference(val lookupKey: String, val phoneNumberKey: String) {
    init {
        require(lookupKey.isNotBlank())
        require(phoneNumberKey.isNotBlank())
        require(phoneNumberKey.any { it.isDigit() })
    }

    override fun equals(other: Any?): Boolean =
        other is ContactReference && lookupKey == other.lookupKey && phoneNumberKey == other.phoneNumberKey

    override fun hashCode(): Int = 31 * lookupKey.hashCode() + phoneNumberKey.hashCode()

    override fun toString(): String = "ContactReference([redacted])"
}
