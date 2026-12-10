package com.phlaude.tenancy;

import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Creates a tenant together with its first owner — the operator seed.
 *
 * <p>Tenants are not self-created: whoever holds database write runs this (by hand
 * today; a guarded non-public admin API later) so a tenant is never ownerless. The
 * same method is the seam a future admin app wraps, which is why the insert lives
 * here and not in the controller or the migration.
 */
@Service
public class TenantService {

    private final TenantRepository repository;

    public TenantService(TenantRepository repository) {
        this.repository = repository;
    }

    /**
     * Create a tenant named {@code name} and nominate one owner. The owner is
     * identified by OIDC subject and email; the user is upserted so the seed works
     * whether or not they have signed in before. Returns the new tenant id.
     */
    @Transactional
    public long create(String name, String ownerSubject, String ownerEmail) {
        long tenantId = repository.createTenant(name);
        long userId = repository.upsertUser(ownerSubject, ownerEmail, null);
        repository.addMember(tenantId, userId, "owner");
        return tenantId;
    }
}
