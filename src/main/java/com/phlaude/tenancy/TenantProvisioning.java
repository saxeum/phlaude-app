package com.phlaude.tenancy;

import com.phlaude.security.AllowlistProperties;
import java.util.List;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * The identity-to-tenant step at sign-in. Tenants are not self-created: a
 * membership comes from an invite (Milestone 3) or from the operator seeding the
 * tenant. This class only makes sure an existing member is recorded and, for the
 * one configured legacy owner, attaches the pre-existing data.
 */
@Service
public class TenantProvisioning {

    /** The tenant the V2 migration seeds with the pre-existing rows. */
    static final long LEGACY_TENANT_ID = 1L;

    private final TenantRepository repository;
    private final TenancyProperties tenancy;
    private final AllowlistProperties allowlist;

    public TenantProvisioning(TenantRepository repository, TenancyProperties tenancy,
            AllowlistProperties allowlist) {
        this.repository = repository;
        this.tenancy = tenancy;
        this.allowlist = allowlist;
    }

    /**
     * Upsert the user and require a membership. Returns the user's id. Throws
     * {@link NotProvisionedException} if the identity has no tenant to belong to.
     */
    @Transactional
    public long onLogin(OidcUser user) {
        String subject = user.getSubject();
        String email = user.getEmail();
        long userId = repository.upsertUser(subject, email, user.getFullName());

        // Accept any open invite for this verified email (#75) before deciding:
        // an invited identity is admitted even with no prior membership, and the
        // invite is consumed. Idempotent — accepting deletes the rows, so a second
        // login finds none.
        repository.acceptInvites(userId, email);

        if (!repository.memberships(userId).isEmpty()) {
            return userId;
        }

        // No membership. The legacy owner is the one exception: if the verified
        // email is configured as the owner of the pre-existing data and the
        // allowlist admits it, attach it. The allowlist (#72) is now the coarse
        // outer gate — membership wins over it, and there is no self-service path
        // that mints a tenant.
        if (allowlist.allows(email)
                && isLegacyOwner(email)
                && repository.tenantExists(LEGACY_TENANT_ID)) {
            repository.addMember(LEGACY_TENANT_ID, userId, "owner");
            return userId;
        }

        throw new NotProvisionedException("No tenant membership for " + email);
    }

    private boolean isLegacyOwner(String email) {
        String configured = tenancy.legacyTenantOwnerEmail();
        return configured != null && !configured.isBlank() && configured.equalsIgnoreCase(email);
    }

    /** The tenants a user belongs to, for the session selection and /me. */
    public List<TenantRef> memberships(long userId) {
        return repository.memberships(userId);
    }
}
