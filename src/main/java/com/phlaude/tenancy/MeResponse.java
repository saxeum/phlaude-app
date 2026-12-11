package com.phlaude.tenancy;

import java.util.List;

/**
 * The {@code /me} shape: who the caller is, the tenant active in their session,
 * and every tenant they belong to. Replaces the earlier email/name map.
 *
 * <p>{@code id} is the caller's {@code app_user} id. The SPA needs it to match its
 * own row in the member roster — to hide actions it must not offer, such as an
 * owner removing themselves.
 */
public record MeResponse(long id, String email, String name, TenantRef activeTenant,
        List<TenantRef> tenants) {
}
