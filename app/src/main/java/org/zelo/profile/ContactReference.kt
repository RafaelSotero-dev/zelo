package org.zelo.profile

/**
 * Persistable selector for one phone belonging to a Contacts Provider lookup key.
 *
 * phoneNumberKey is the exact selected provider string, persisted opaquely without normalization.
 * It is not a dial destination: Z009 must resolve the lookup key and verify this exact string is
 * still present before showing confirmation. Formatting-only edits can conservatively invalidate
 * a shortcut; this is not a guaranteed identity for a phone-number row. Z009 must retain this
 * exact-match behavior unless a later product decision explicitly defines a normalization policy.
 * It intentionally has no data-class toString(), because both fields are personal contact data.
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
