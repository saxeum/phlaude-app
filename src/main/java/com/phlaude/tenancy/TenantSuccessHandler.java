package com.phlaude.tenancy;

import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.servlet.http.HttpSession;
import java.io.IOException;
import java.util.List;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.security.web.authentication.AuthenticationSuccessHandler;
import org.springframework.stereotype.Component;

/**
 * On a successful Google sign-in, provision the user and select the tenant active
 * for the new session. The id is stored, not the tenant record: a rename or role
 * change must not be stale in the session.
 *
 * <p>An identity with no tenant to belong to is refused here — the user was
 * verified by Google but has no invite and no seeded membership — and is sent to
 * the sign-in error path rather than into the app.
 */
@Component
public class TenantSuccessHandler implements AuthenticationSuccessHandler {

    private final TenantProvisioning provisioning;
    private final TenantRepository repository;

    public TenantSuccessHandler(TenantProvisioning provisioning, TenantRepository repository) {
        this.provisioning = provisioning;
        this.repository = repository;
    }

    @Override
    public void onAuthenticationSuccess(HttpServletRequest request, HttpServletResponse response,
            Authentication authentication) throws IOException {
        OidcUser user = (OidcUser) authentication.getPrincipal();

        long userId;
        try {
            userId = provisioning.onLogin(user);
        } catch (NotProvisionedException e) {
            response.sendRedirect("/?login_error");
            return;
        }

        List<TenantRef> memberships = repository.memberships(userId);
        if (memberships.isEmpty()) {
            response.sendRedirect("/?login_error");
            return;
        }

        HttpSession session = request.getSession(true);
        session.setAttribute(TenantSession.ACTIVE_TENANT, memberships.get(0).id());
        response.sendRedirect("/");
    }
}
