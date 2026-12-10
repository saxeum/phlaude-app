package com.phlaude;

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
 * The isolation boundary (#71, #73). Two users, two tenants: each sees only its
 * own rows, the other tenant's id is a 404 (not a 403 — existence does not leak),
 * and a revoked membership is refused on the next request even though the session
 * still names the tenant.
 */
@SpringBootTest
@AutoConfigureMockMvc
@Testcontainers
class TenantIsolationTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    MockMvc mvc;

    @Autowired
    JdbcTemplate jdbc;

    private static final String ALICE = "iso-alice";
    private static final String ALICE_EMAIL = "alice@example.com";
    private static final String BOB = "iso-bob";
    private static final String BOB_EMAIL = "bob@example.com";

    private long aliceTenant;
    private long bobTenant;

    @BeforeEach
    void seedTwoTenants() {
        aliceTenant = Tenants.seed(jdbc, ALICE, ALICE_EMAIL, "Alice Co");
        bobTenant = Tenants.seed(jdbc, BOB, BOB_EMAIL, "Bob Co");
    }

    private long create(String subject, String email, String name) throws Exception {
        String body = mvc.perform(post("/customers")
                        .with(Tenants.oidc(subject, email)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"" + name + "\",\"email\":\"" + name.toLowerCase() + "@example.com\"}"))
                .andExpect(status().isCreated())
                .andReturn().getResponse().getContentAsString();
        return ((Number) com.jayway.jsonpath.JsonPath.read(body, "$.id")).longValue();
    }

    @Test
    void eachTenantSeesOnlyItsOwnCustomers() throws Exception {
        long aliceCustomer = create(ALICE, ALICE_EMAIL, "AliceCustomer");
        long bobCustomer = create(BOB, BOB_EMAIL, "BobCustomer");

        mvc.perform(get("/customers").with(Tenants.oidc(ALICE, ALICE_EMAIL)))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("\"id\":" + aliceCustomer)))
                .andExpect(content().string(not(containsString("\"id\":" + bobCustomer))));

        mvc.perform(get("/customers").with(Tenants.oidc(BOB, BOB_EMAIL)))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("\"id\":" + bobCustomer)))
                .andExpect(content().string(not(containsString("\"id\":" + aliceCustomer))));
    }

    @Test
    void anotherTenantsCustomerIs404() throws Exception {
        long bobCustomer = create(BOB, BOB_EMAIL, "BobSecret");

        mvc.perform(get("/customers/" + bobCustomer).with(Tenants.oidc(ALICE, ALICE_EMAIL)))
                .andExpect(status().isNotFound());
    }

    @Test
    void anotherTenantsCustomerCannotBeUpdatedOrDeleted() throws Exception {
        long bobCustomer = create(BOB, BOB_EMAIL, "BobOwned");

        mvc.perform(put("/customers/" + bobCustomer)
                        .with(Tenants.oidc(ALICE, ALICE_EMAIL)).with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Taken\",\"email\":\"taken@example.com\"}"))
                .andExpect(status().isNotFound());

        mvc.perform(delete("/customers/" + bobCustomer)
                        .with(Tenants.oidc(ALICE, ALICE_EMAIL)).with(csrf()))
                .andExpect(status().isNotFound());

        // Bob's row is untouched.
        mvc.perform(get("/customers/" + bobCustomer).with(Tenants.oidc(BOB, BOB_EMAIL)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("BobOwned"));
    }

    @Test
    void aRevokedMemberIsRefusedEvenThoughTheSessionNamesTheTenant() throws Exception {
        // Alice is a member; she makes a request, which stamps the session.
        mvc.perform(get("/customers").with(Tenants.oidc(ALICE, ALICE_EMAIL)))
                .andExpect(status().isOk());

        // The membership is revoked. The session still names the tenant, but the
        // next request re-checks membership and refuses.
        jdbc.update("DELETE FROM tenant_member WHERE tenant_id = ? AND user_id = ?",
                aliceTenant, Tenants.userId(jdbc, ALICE));

        mvc.perform(get("/customers").with(Tenants.oidc(ALICE, ALICE_EMAIL)))
                .andExpect(status().isForbidden());
    }
}
