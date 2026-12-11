package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import com.phlaude.tenancy.NotProvisionedException;
import com.phlaude.tenancy.TenantProvisioning;
import com.phlaude.tenancy.TenantRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * Provisioning (#69, #73). Tenants are not self-created: a login with no invite
 * and no seeded membership is refused, a seeded member is admitted, and the
 * configured legacy owner takes ownership of the pre-existing data.
 */
@SpringBootTest(properties = "app.tenancy.legacy-tenant-owner-email=legacy-owner@example.com")
@AutoConfigureMockMvc
@Testcontainers
class TenantProvisioningTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    TenantProvisioning provisioning;

    @Autowired
    TenantRepository repository;

    @Autowired
    JdbcTemplate jdbc;

    @Autowired
    MockMvc mvc;

    private static OidcUser user(String subject, String email) {
        var idToken = org.springframework.security.oauth2.core.oidc.OidcIdToken
                .withTokenValue("test-token")
                .issuer("https://accounts.google.com")
                .subject(subject)
                .claim("email", email)
                .claim("email_verified", true)
                .build();
        return new org.springframework.security.oauth2.core.oidc.user.DefaultOidcUser(
                java.util.List.of(), idToken);
    }

    @Test
    void seededMemberIsAdmittedAndNotDuplicated() {
        long tenantId = Tenants.seed(jdbc, "prov-seeded", "seeded@example.com", "Seeded Co");

        long first = provisioning.onLogin(user("prov-seeded", "seeded@example.com"));
        long second = provisioning.onLogin(user("prov-seeded", "seeded@example.com"));

        assertThat(second).isEqualTo(first);
        assertThat(repository.memberships(first))
                .extracting(t -> t.id()).containsExactly(tenantId);
        // One app_user, not two.
        Integer users = jdbc.queryForObject(
                "SELECT COUNT(*) FROM app_user WHERE oidc_subject = ?", Integer.class, "prov-seeded");
        assertThat(users).isEqualTo(1);
    }

    @Test
    void aLoginWithNoMembershipIsRefusedAndMintsNoTenant() {
        assertThatThrownBy(() -> provisioning.onLogin(user("prov-stranger", "stranger@example.com")))
                .isInstanceOf(NotProvisionedException.class);

        // No user row and no membership were created for the stranger.
        assertThat(repository.userId("prov-stranger")).isEmpty();
        assertThat(jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_member m JOIN app_user u ON u.id = m.user_id "
                        + "WHERE u.oidc_subject = ?", Integer.class, "prov-stranger")).isZero();
    }

    @Test
    void anInvitedEmailGetsMembershipAndTheInviteIsConsumed() {
        long tenantId = Tenants.seed(jdbc, "prov-owner", "owner@example.com", "Invite Co");
        jdbc.update(
                "INSERT INTO tenant_invite (tenant_id, email, role) VALUES (?, ?, 'member')",
                tenantId, "invited@example.com");

        // The invited identity has no membership before sign-in.
        long userId = provisioning.onLogin(user("prov-invited", "invited@example.com"));

        assertThat(repository.memberships(userId))
                .extracting(t -> t.id()).containsExactly(tenantId);
        assertThat(repository.memberships(userId))
                .extracting(t -> t.role()).containsExactly("member");
        // The invite row is gone.
        Integer invites = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_invite WHERE tenant_id = ? AND email = ?",
                Integer.class, tenantId, "invited@example.com");
        assertThat(invites).isZero();
    }

    @Test
    void acceptingAnInviteTwiceIsIdempotentAndCreatesNoDuplicate() {
        long tenantId = Tenants.seed(jdbc, "prov-owner2", "owner2@example.com", "Invite Co 2");
        jdbc.update(
                "INSERT INTO tenant_invite (tenant_id, email, role) VALUES (?, ?, 'member')",
                tenantId, "invited2@example.com");

        long first = provisioning.onLogin(user("prov-invited2", "invited2@example.com"));
        long second = provisioning.onLogin(user("prov-invited2", "invited2@example.com"));

        assertThat(second).isEqualTo(first);
        assertThat(repository.memberships(first))
                .extracting(t -> t.id()).containsExactly(tenantId);
        Integer rows = jdbc.queryForObject(
                "SELECT COUNT(*) FROM tenant_member m JOIN app_user u ON u.id = m.user_id "
                        + "WHERE u.oidc_subject = ?", Integer.class, "prov-invited2");
        assertThat(rows).isEqualTo(1);
    }

    @Test
    void theLegacyOwnerTakesOwnershipOfThePreExistingData() throws Exception {
        // The V2 migration seeds tenant 1 named Legacy; the owner is set here.
        assertThat(repository.tenantExists(1L)).isTrue();

        long userId = provisioning.onLogin(user("prov-legacy", "legacy-owner@example.com"));

        assertThat(repository.memberships(userId))
                .extracting(t -> t.id()).containsExactly(1L);
        assertThat(repository.memberships(userId))
                .extracting(t -> t.role()).containsExactly("owner");
    }

    @Test
    void meForAUserWithNoMembershipIsForbidden() throws Exception {
        // A verified identity with no tenant is refused at the request boundary
        // rather than served an empty list.
        mvc.perform(get("/me").with(Tenants.oidc("prov-nobody", "nobody@example.com")))
                .andExpect(status().isForbidden());
    }

    @Test
    void customerReadsForAUserWithNoMembershipAreForbidden() throws Exception {
        mvc.perform(get("/customers").with(Tenants.oidc("prov-nobody2", "nobody2@example.com")))
                .andExpect(status().isForbidden());
    }

    // The refusal must carry a message the SPA can read: an empty 403 body left
    // the client falling back to a blank statusText, so the user saw nothing.
    @Test
    void theRefusalExplainsItself() throws Exception {
        mvc.perform(get("/customers").with(Tenants.oidc("prov-nobody3", "nobody3@example.com")))
                .andExpect(status().isForbidden())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_JSON))
                .andExpect(jsonPath("$.message").value(
                        "You are not a member of any team yet. "
                                + "Ask an existing member for an invite."));
    }
}
