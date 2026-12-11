package com.phlaude.tenancy;

import jakarta.servlet.http.HttpSession;
import java.util.List;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.stereotype.Service;

/**
 * The active tenant, resolved from the session and re-checked against membership
 * on every request. The session names a tenant; it is not trusted on its own — a
 * revoked membership is refused on the next request, not honoured from the
 * session.
 */
@Service
public class TenantAccess {

    private final TenantProvisioning provisioning;
    private final TenantRepository repository;

    public TenantAccess(TenantProvisioning provisioning, TenantRepository repository) {
        this.provisioning = provisioning;
        this.repository = repository;
    }

    /**
     * The tenant id active for this request. Ensures provisioning, validates the
     * session's tenant against membership, and falls back to the user's first
     * membership when the session names none. A member of no tenant is refused.
     */
    public long requireActive(OidcUser user, HttpSession session) {
        long userId = provisioning.onLogin(user);
        List<TenantRef> memberships = repository.memberships(userId);
        if (memberships.isEmpty()) {
            throw new NotProvisionedException("No tenant membership for " + user.getEmail());
        }

        Object stored = session.getAttribute(TenantSession.ACTIVE_TENANT);
        if (stored instanceof Long tenantId
                && memberships.stream().anyMatch(m -> m.id() == tenantId)) {
            return tenantId;
        }

        long first = memberships.get(0).id();
        session.setAttribute(TenantSession.ACTIVE_TENANT, first);
        return first;
    }

    /**
     * Require the signed-in user to be a member of {@code tenantId}, returning
     * their role in it. Non-membership is a 404 (existence does not leak).
     */
    public String requireMember(OidcUser user, long tenantId) {
        long userId = userId(user);
        return repository.membership(userId, tenantId)
                .map(TenantRef::role)
                .orElseThrow(() -> new NotAMemberException(
                        "Not a member of tenant " + tenantId));
    }

    /** Whether the signed-in user belongs to the tenant. */
    public boolean isMember(OidcUser user, long tenantId) {
        return repository.membership(userId(user), tenantId).isPresent();
    }

    /** As {@link #requireMember}, additionally requiring the {@code owner} role. */
    public void requireOwner(OidcUser user, long tenantId) {
        if (!"owner".equals(requireMember(user, tenantId))) {
            throw new NotOwnerException("Not an owner of tenant " + tenantId);
        }
    }

    /** The app_user id for a signed-in identity, or a refusal if unknown. */
    public long userId(OidcUser user) {
        return repository.userId(user.getSubject())
                .orElseThrow(() -> new NotProvisionedException("Unknown user " + user.getEmail()));
    }

    /** The user's memberships, for /me. */
    public List<TenantRef> memberships(OidcUser user) {
        return repository.memberships(userId(user));
    }

    /** The active tenant ref, or the first membership if the session names none. */
    public TenantRef active(OidcUser user, HttpSession session) {
        long tenantId = requireActive(user, session);
        return repository.membership(userId(user), tenantId)
                .orElseThrow(() -> new NotProvisionedException("Tenant " + tenantId));
    }

}
