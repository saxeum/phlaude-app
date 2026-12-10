package com.phlaude.tenancy;

/** The session attribute that names the active tenant. Stores the id, not the
 * tenant record: a rename or role change must not be stale in the session. */
public final class TenantSession {

    public static final String ACTIVE_TENANT = "ACTIVE_TENANT";

    private TenantSession() {
    }
}
