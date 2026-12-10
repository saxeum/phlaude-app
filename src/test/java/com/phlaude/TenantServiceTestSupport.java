package com.phlaude;

import org.springframework.jdbc.core.JdbcTemplate;

/** Tiny helpers shared by the tenancy tests. */
final class TenantServiceTestSupport {
    private TenantServiceTestSupport() {
    }

    static long userId(JdbcTemplate jdbc, String subject) {
        return jdbc.queryForObject(
                "SELECT id FROM app_user WHERE oidc_subject = ?", Long.class, subject);
    }
}
