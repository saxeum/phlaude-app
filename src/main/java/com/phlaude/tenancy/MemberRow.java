package com.phlaude.tenancy;

/**
 * A member of a tenant: the user id (the stable handle for removal), their email
 * and display name, and their role in this tenant.
 */
public record MemberRow(long id, String email, String displayName, String role) {
}
