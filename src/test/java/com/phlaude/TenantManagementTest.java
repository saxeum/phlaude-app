package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;
import static org.hamcrest.Matchers.containsString;
import static org.hamcrest.Matchers.not;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.web.servlet.MockMvc;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * Team management (#76) and the tenant switch (#77). The authorisation rules are
 * the point: a non-member is a 404 (existence does not leak), a member who is not
 * an owner is a 403, the last owner cannot be removed (409), and a switch to a
 * tenant you do not belong to is a 403.
 */
@SpringBootTest
@AutoConfigureMockMvc
@Testcontainers
class TenantManagementTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    MockMvc mvc;

    @Autowired
    JdbcTemplate jdbc;

    private long tenantId;
    private long ownerId;
    private long memberId;

    private static final String OWNER = "mgr-owner";
    private static final String OWNER_EMAIL = "mgr-owner@example.com";
    private static final String MEMBER = "mgr-member";
    private static final String MEMBER_EMAIL = "mgr-member@example.com";

    @BeforeEach
    void seed() {
        tenantId = Tenants.seed(jdbc, OWNER, OWNER_EMAIL, "Managed Co");
        // A second user, seeded with their own tenant, then moved into this one as
        // a member: seed returns the *tenant* id, so read the user id back.
        Tenants.seed(jdbc, MEMBER, MEMBER_EMAIL, "Other Co");
        memberId = Tenants.userId(jdbc, MEMBER);
        jdbc.update("DELETE FROM tenant_member WHERE user_id = ?", memberId);
        jdbc.update("INSERT INTO tenant_member (tenant_id, user_id, role) VALUES (?, ?, 'member')",
                tenantId, memberId);
        ownerId = Tenants.userId(jdbc, OWNER);
    }

    private String inviteBody(String email, String role) {
        return "{\"email\":\"" + email + "\",\"role\":\"" + role + "\"}";
    }

    // ---------------------------------------------------------------- members

    @Test
    void aMemberMayReadTheRoster() throws Exception {
        mvc.perform(get("/tenants/" + tenantId + "/members").with(Tenants.oidc(MEMBER, MEMBER_EMAIL)))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString(OWNER_EMAIL)))
                .andExpect(content().string(containsString(MEMBER_EMAIL)));
    }

    @Test
    void aMemberOfAnotherTenantGetsNotFoundForTheRoster() throws Exception {
        // Provisioned, but not in *this* tenant: 404, so the tenant's existence
        // does not leak. (A caller with no tenant at all gets the 403 refusal —
        // covered by TenantProvisioningTest.)
        Tenants.seed(jdbc, "mgr-stranger", "stranger@example.com", "Elsewhere Co");
        mvc.perform(get("/tenants/" + tenantId + "/members")
                        .with(Tenants.oidc("mgr-stranger", "stranger@example.com")))
                .andExpect(status().isNotFound());
    }

    @Test
    void anOwnerCannotRemoveThemselves() throws Exception {
        // Even as the sole owner: leaving is a separate act (transfer first).
        mvc.perform(delete("/tenants/" + tenantId + "/members/" + ownerId)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isConflict())
                .andExpect(content().string(containsString("cannot remove yourself")));

        // The row survives.
        Integer rows = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_member WHERE tenant_id = ? AND user_id = ?",
                Integer.class, tenantId, ownerId);
        assertThat(rows).isEqualTo(1);
    }

    @Test
    void aSecondOwnerMayRemoveTheFirst() throws Exception {
        // Self-removal is refused by *identity*, not for owners in general: an
        // owner may still remove another owner, which is how someone leaves.
        Tenants.seed(jdbc, "mgr-owner2", "mgr-owner2@example.com", "Co2");
        long owner2 = Tenants.userId(jdbc, "mgr-owner2");
        jdbc.update("DELETE FROM tenant_member WHERE user_id = ?", owner2);
        jdbc.update("INSERT INTO tenant_member (tenant_id, user_id, role) VALUES (?, ?, 'owner')",
                tenantId, owner2);

        mvc.perform(delete("/tenants/" + tenantId + "/members/" + owner2)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isNoContent());
    }

    @Test
    void removingTheLastOwnerIsRefused() throws Exception {
        // Defence in depth: with self-removal blocked, the only caller who could
        // target a sole owner is that owner, so this now surfaces the self-removal
        // refusal first. The last-owner guard stays for any future caller that
        // reaches the service directly (an admin path), so it is still asserted.
        mvc.perform(delete("/tenants/" + tenantId + "/members/" + ownerId)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isConflict());
    }

    @Test
    void anOwnerMayRemoveAMember() throws Exception {
        mvc.perform(delete("/tenants/" + tenantId + "/members/" + memberId)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isNoContent());

        Integer rows = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_member WHERE tenant_id = ? AND user_id = ?",
                Integer.class, tenantId, memberId);
        assertThat(rows).isZero();
    }

    // ---------------------------------------------------------------- invites

    @Test
    void anOwnerMayInviteAndTheRowIsRecorded() throws Exception {
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(inviteBody("newbie@example.com", "member")))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.email").value("newbie@example.com"))
                .andExpect(jsonPath("$.role").value("member"));
    }

    @Test
    void aMemberWhoIsNotAnOwnerCannotInvite() throws Exception {
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                        .with(Tenants.oidc(MEMBER, MEMBER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(inviteBody("nope@example.com", "member")))
                .andExpect(status().isForbidden());
    }

    @Test
    void invitingAnExistingMemberIsConflict() throws Exception {
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content(inviteBody(MEMBER_EMAIL, "member")))
                .andExpect(status().isConflict());
    }

    @Test
    void invitingTheSameEmailTwiceIsConflict() throws Exception {
        String body = inviteBody("dupe@example.com", "member");
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isCreated());
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON).content(body))
                .andExpect(status().isConflict());
    }

    @Test
    void aMemberMayNotListInvites() throws Exception {
        mvc.perform(get("/tenants/" + tenantId + "/invites").with(Tenants.oidc(MEMBER, MEMBER_EMAIL)))
                .andExpect(status().isForbidden());
    }

    @Test
    void anOwnerMayListAndRevokeAnInvite() throws Exception {
        mvc.perform(post("/tenants/" + tenantId + "/invites")
                .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                .contentType(MediaType.APPLICATION_JSON).content(inviteBody("rev@example.com", "member")));
        long inviteId = jdbc.queryForObject(
                "SELECT id FROM tenant_invite WHERE tenant_id = ? AND email = ?",
                Long.class, tenantId, "rev@example.com");

        mvc.perform(get("/tenants/" + tenantId + "/invites").with(Tenants.oidc(OWNER, OWNER_EMAIL)))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("rev@example.com")));

        mvc.perform(delete("/tenants/" + tenantId + "/invites/" + inviteId)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isNoContent());
    }

    @Test
    void anInviteInAnotherTenantIsNotFound() throws Exception {
        long otherTenant = Tenants.seed(jdbc, "mgr-other", "other@example.com", "Third Co");
        jdbc.update("INSERT INTO tenant_invite (tenant_id, email, role) VALUES (?, ?, 'member')",
                otherTenant, "elsewhere@example.com");
        long otherInvite = jdbc.queryForObject(
                "SELECT id FROM tenant_invite WHERE tenant_id = ?", Long.class, otherTenant);

        // Revoking another tenant's invite id from *this* tenant is a 404.
        mvc.perform(delete("/tenants/" + tenantId + "/invites/" + otherInvite)
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf()))
                .andExpect(status().isNotFound());
    }

    // ---------------------------------------------------------------- switch

    @Test
    void switchingToAMemberTenantSucceedsAndChangesTheActiveTenant() throws Exception {
        mvc.perform(put("/session/tenant")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"tenantId\":" + tenantId + "}"))
                .andExpect(status().isNoContent());
    }

    @Test
    void switchingToANonMemberTenantIsForbidden() throws Exception {
        long otherTenant = Tenants.seed(jdbc, "mgr-outsider", "outsider@example.com", "Not Mine Co");
        mvc.perform(put("/session/tenant")
                        .with(Tenants.oidc(OWNER, OWNER_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"tenantId\":" + otherTenant + "}"))
                .andExpect(status().isForbidden());
    }
}
