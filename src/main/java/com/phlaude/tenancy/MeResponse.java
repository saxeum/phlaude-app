package com.phlaude.tenancy;

import java.util.List;

/**
 * The {@code /me} shape: who the caller is, the tenant active in their session,
 * and every tenant they belong to. Replaces the earlier email/name map.
 */
public record MeResponse(String email, String name, TenantRef activeTenant, List<TenantRef> tenants) {
}
