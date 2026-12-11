package com.phlaude.tenancy;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpSession;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

/**
 * Switch the active tenant for the session (#77). Handwritten, not in the OpenAPI
 * spec: it is about the BFF session, not a tenant resource.
 *
 * <p>Validation is the same rule as everywhere else — membership, re-read from the
 * database — and a non-member tenant is a {@code 403} rather than a 404: the
 * client named a tenant it is trying to switch to, so the answer is "not yours",
 * not "no such thing". The switch replaces the session attribute; the next
 * {@code /customers} read is the new tenant's list. Because the session lives in
 * MySQL, the choice survives across the two ECS tasks.
 */
@RestController
public class SessionController {

    private final TenantAccess access;

    public SessionController(TenantAccess access) {
        this.access = access;
    }

    @PutMapping("/session/tenant")
    public ResponseEntity<Void> switchTenant(@RequestBody SwitchTenantRequest body,
            HttpServletRequest request, HttpSession session) {
        Authentication auth = (Authentication) request.getUserPrincipal();
        OidcUser user = (OidcUser) auth.getPrincipal();

        if (!access.isMember(user, body.tenantId())) {
            throw new ForbiddenException("Not a member of tenant " + body.tenantId());
        }

        session.setAttribute(TenantSession.ACTIVE_TENANT, body.tenantId());
        return ResponseEntity.noContent().build();
    }

    /** The request body: the tenant to make active. */
    public record SwitchTenantRequest(long tenantId) {
    }
}
