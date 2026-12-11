package com.phlaude.tenancy;

/**
 * A pending invite as read for the invite list: who was invited and with what
 * role. {@code TenantInvite} is the same row plus the tenant, used when accepting
 * invites by verified email (the tenant is not known up front there).
 */
public record InviteRow(long id, String email, String role) {

    /** An open invite with its tenant, for acceptance at sign-in. */
    public record TenantInvite(long id, long tenantId, String role) {
    }
}
