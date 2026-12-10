package com.phlaude.tenancy;

/**
 * A tenant as seen by one user: the id, the label, and the user's role in it.
 * Small record shared by the controllers and {@code /me}.
 */
public record TenantRef(long id, String name, String role) {
}
