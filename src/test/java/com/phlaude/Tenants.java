package com.phlaude;

import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.oidcLogin;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.OidcLoginRequestPostProcessor;

/**
 * Test support for tenancy. Builds an OIDC principal with a stable {@code sub}
 * (what provisioning keys on, not the email) and seeds the tenant tables the way
 * the operator would.
 */
final class Tenants {

    private Tenants() {
    }

    /** An authenticated OIDC caller with a subject and a verified email. */
    static OidcLoginRequestPostProcessor oidc(String subject, String email) {
        return oidcLogin().idToken(t -> t
                .claim("sub", subject)
                .claim("email", email)
                .claim("email_verified", true));
    }

    /**
     * Seed one tenant with one owner and return the tenant id. Idempotent: if the
     * subject already has a membership, that tenant is returned and nothing is
     * created.
     */
    static long seed(JdbcTemplate jdbc, String subject, String email, String tenantName) {
        jdbc.update(
                "INSERT INTO app_user (oidc_subject, email, display_name) VALUES (?, ?, ?) "
                        + "ON DUPLICATE KEY UPDATE email = VALUES(email)",
                subject, email, email);
        long userId = jdbc.queryForObject(
                "SELECT id FROM app_user WHERE oidc_subject = ?", Long.class, subject);

        Long existing = jdbc.query(
                "SELECT tenant_id FROM tenant_member WHERE user_id = ? ORDER BY tenant_id",
                (rs, n) -> rs.getLong(1), userId).stream().findFirst().orElse(null);
        if (existing != null) {
            return existing;
        }

        KeyHolder keyHolder = new GeneratedKeyHolder();
        jdbc.update(con -> {
            var ps = con.prepareStatement(
                    "INSERT INTO tenant (name) VALUES (?)",
                    java.sql.Statement.RETURN_GENERATED_KEYS);
            ps.setString(1, tenantName);
            return ps;
        }, keyHolder);
        long tenantId = keyHolder.getKey().longValue();
        jdbc.update(
                "INSERT INTO tenant_member (tenant_id, user_id, role) VALUES (?, ?, 'owner')",
                tenantId, userId);
        return tenantId;
    }

    /** The app_user id for a subject. */
    static long userId(JdbcTemplate jdbc, String subject) {
        return jdbc.queryForObject(
                "SELECT id FROM app_user WHERE oidc_subject = ?", Long.class, subject);
    }
}
