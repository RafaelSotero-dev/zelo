package org.zelo.profile

/**
 * Persistable selector for one phone belonging to a Contacts Provider lookup key.
 *
 * phoneNumberKey is the selected provider number in canonical digits form (optional leading +).
 * It is an identity check, not a dial destination: Z009 must resolve the lookup key and verify
 * that this number still exists before showing a confirmation. It intentionally has no data-class
 * toString(), because both fields are personal contact data.
 */
class ContactReference(val lookupKey: String, val phoneNumberKey: String) {
    init {
        require(lookupKey.isNotBlank())
        require(phoneNumberKey.isNotBlank())
        require(phoneNumberKey.all { it in '0'..'9' || it == '+' })
        require(phoneNumberKey.count { it == '+' } <= 1)
        require(!phoneNumberKey.drop(1).contains('+'))
    }

    override fun equals(other: Any?): Boolean =
        other is ContactReference && lookupKey == other.lookupKey && phoneNumberKey == other.phoneNumberKey

    override fun hashCode(): Int = 31 * lookupKey.hashCode() + phoneNumberKey.hashCode()

    override fun toString(): String = "ContactReference([redacted])"
}
