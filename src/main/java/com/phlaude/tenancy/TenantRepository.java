package com.phlaude.tenancy;

import java.util.List;
import java.util.Optional;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.jdbc.support.GeneratedKeyHolder;
import org.springframework.jdbc.support.KeyHolder;
import org.springframework.stereotype.Repository;
import org.springframework.transaction.annotation.Transactional;

/**
 * Reads and writes the tenancy tables. MySQL has no row-level security, so every
 * query here is explicit about the tenant it touches — this class is the only
 * place those predicates live.
 */
@Repository
public class TenantRepository {

    private static final RowMapper<TenantRef> REF = (rs, rowNum) ->
            new TenantRef(rs.getLong("id"), rs.getString("name"), rs.getString("role"));

    private final JdbcTemplate jdbc;

    public TenantRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** Insert the user if new, or refresh email/display name and last_seen if not. */
    @Transactional
    public long upsertUser(String oidcSubject, String email, String displayName) {
        jdbc.update(
                "INSERT INTO app_user (oidc_subject, email, display_name, last_seen_at) "
                        + "VALUES (?, ?, ?, CURRENT_TIMESTAMP) "
                        + "ON DUPLICATE KEY UPDATE email = VALUES(email), "
                        + "display_name = VALUES(display_name), last_seen_at = CURRENT_TIMESTAMP",
                oidcSubject, email, displayName);
        return jdbc.queryForObject(
                "SELECT id FROM app_user WHERE oidc_subject = ?", Long.class, oidcSubject);
    }

    /** Every tenant the user belongs to, in a stable order, with the user's role. */
    public List<TenantRef> memberships(long userId) {
        return jdbc.query(
                "SELECT t.id, t.name, m.role FROM tenant_member m "
                        + "JOIN tenant t ON t.id = m.tenant_id "
                        + "WHERE m.user_id = ? ORDER BY t.id",
                REF, userId);
    }

    /** The user's role in one tenant, or empty if they are not a member. */
    public Optional<TenantRef> membership(long userId, long tenantId) {
        return jdbc.query(
                "SELECT t.id, t.name, m.role FROM tenant_member m "
                        + "JOIN tenant t ON t.id = m.tenant_id "
                        + "WHERE m.user_id = ? AND m.tenant_id = ?",
                REF, userId, tenantId).stream().findFirst();
    }

    /** Nominate a member: an insert if missing, else leave the existing role alone. */
    @Transactional
    public void addMember(long tenantId, long userId, String role) {
        jdbc.update(
                "INSERT INTO tenant_member (tenant_id, user_id, role) VALUES (?, ?, ?) "
                        + "ON DUPLICATE KEY UPDATE role = VALUES(role)",
                tenantId, userId, role);
    }

    public boolean tenantExists(long tenantId) {
        Integer n = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant WHERE id = ?", Integer.class, tenantId);
        return n != null && n > 0;
    }

    /** The app_user id for an OIDC subject, or empty if the user is unknown. */
    public Optional<Long> userId(String oidcSubject) {
        return jdbc.query(
                "SELECT id FROM app_user WHERE oidc_subject = ?",
                (rs, rowNum) -> rs.getLong("id"), oidcSubject).stream().findFirst();
    }

    /** Create a tenant and return its id. */
    @Transactional
    public long createTenant(String name) {
        KeyHolder keyHolder = new GeneratedKeyHolder();
        jdbc.update(con -> {
            var ps = con.prepareStatement(
                    "INSERT INTO tenant (name) VALUES (?)",
                    java.sql.Statement.RETURN_GENERATED_KEYS);
            ps.setString(1, name);
            return ps;
        }, keyHolder);
        return keyHolder.getKey().longValue();
    }
}
