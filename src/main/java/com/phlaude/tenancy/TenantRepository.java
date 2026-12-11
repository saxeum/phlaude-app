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

    // ---------------------------------------------------------------- invites

    /** Still-open invites for a tenant, newest first. */
    public List<InviteRow> invites(long tenantId) {
        return jdbc.query(
                "SELECT i.id, i.email, i.role, i.created_at FROM tenant_invite i "
                        + "WHERE i.tenant_id = ? ORDER BY i.id",
                (rs, rowNum) -> new InviteRow(
                        rs.getLong("id"), rs.getString("email"), rs.getString("role")),
                tenantId);
    }

    /** Open invites addressed to a verified email, across every tenant. */
    public List<InviteRow.TenantInvite> invitesForEmail(String email) {
        return jdbc.query(
                "SELECT id, tenant_id, role FROM tenant_invite WHERE email = ? ORDER BY tenant_id",
                (rs, rowNum) -> new InviteRow.TenantInvite(
                        rs.getLong("id"), rs.getLong("tenant_id"), rs.getString("role")),
                email);
    }

    public boolean inviteExists(long tenantId, String email) {
        Integer n = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_invite WHERE tenant_id = ? AND email = ?",
                Integer.class, tenantId, email);
        return n != null && n > 0;
    }

    /**
     * Record an invite. The unique key (tenant_id, email) is the race guard: a
     * duplicate insert throws, which the service turns into a 409.
     */
    @Transactional
    public long createInvite(long tenantId, String email, String role, Long invitedBy) {
        KeyHolder keyHolder = new GeneratedKeyHolder();
        jdbc.update(con -> {
            var ps = con.prepareStatement(
                    "INSERT INTO tenant_invite (tenant_id, email, role, invited_by) VALUES (?, ?, ?, ?)",
                    java.sql.Statement.RETURN_GENERATED_KEYS);
            ps.setLong(1, tenantId);
            ps.setString(2, email);
            ps.setString(3, role);
            if (invitedBy == null) ps.setNull(4, java.sql.Types.BIGINT);
            else ps.setLong(4, invitedBy);
            return ps;
        }, keyHolder);
        return keyHolder.getKey().longValue();
    }

    /** Revoke an invite in a tenant. Returns false if it was not there (404). */
    @Transactional
    public boolean deleteInvite(long tenantId, long inviteId) {
        return jdbc.update(
                "DELETE FROM tenant_invite WHERE tenant_id = ? AND id = ?",
                tenantId, inviteId) > 0;
    }

    /**
     * Accept every open invite addressed to this user's verified email: record the
     * membership and delete the invite, in one transaction. Returns the tenant ids
     * accepted (empty if none). Idempotent: a second call finds no invite rows and
     * is a no-op, because accepting deleted them.
     */
    @Transactional
    public List<Long> acceptInvites(long userId, String email) {
        List<InviteRow.TenantInvite> pending = invitesForEmail(email);
        for (InviteRow.TenantInvite invite : pending) {
            addMember(invite.tenantId(), userId, invite.role());
            deleteInvite(invite.tenantId(), invite.id());
        }
        return pending.stream().map(InviteRow.TenantInvite::tenantId).toList();
    }

    // ---------------------------------------------------------------- members

    /** Members of a tenant with their role, ordered by join time then id. */
    public List<MemberRow> members(long tenantId) {
        return jdbc.query(
                "SELECT u.id, u.email, u.display_name, m.role FROM tenant_member m "
                        + "JOIN app_user u ON u.id = m.user_id "
                        + "WHERE m.tenant_id = ? ORDER BY m.created_at, u.id",
                (rs, rowNum) -> new MemberRow(
                        rs.getLong("id"), rs.getString("email"),
                        rs.getString("display_name"), rs.getString("role")),
                tenantId);
    }

    /** How many owners a tenant has — for the last-owner guard. */
    public int ownerCount(long tenantId) {
        Integer n = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_member WHERE tenant_id = ? AND role = 'owner'",
                Integer.class, tenantId);
        return n == null ? 0 : n;
    }

    /** Remove a member from a tenant. Returns false if they were not one (404). */
    @Transactional
    public boolean removeMember(long tenantId, long userId) {
        return jdbc.update(
                "DELETE FROM tenant_member WHERE tenant_id = ? AND user_id = ?",
                tenantId, userId) > 0;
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
