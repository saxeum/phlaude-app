package com.phlaude.security;

import com.phlaude.tenancy.MeResponse;
import com.phlaude.tenancy.TenantAccess;
import jakarta.servlet.http.HttpSession;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * The SPA's session probe (#54, reshaped for tenancy): who am I, which tenant is
 * active, and which tenants I belong to. Anonymous callers get 401 (the security
 * config's API entry point), which the app reads as "signed out".
 */
@RestController
public class MeController {

    private final TenantAccess tenantAccess;

    public MeController(TenantAccess tenantAccess) {
        this.tenantAccess = tenantAccess;
    }

    @GetMapping("/me")
    public MeResponse me(@AuthenticationPrincipal OidcUser user, HttpSession session) {
        return new MeResponse(
                tenantAccess.userId(user),
                user.getEmail(),
                user.getFullName() == null ? user.getEmail() : user.getFullName(),
                tenantAccess.active(user, session),
                tenantAccess.memberships(user));
    }
}
