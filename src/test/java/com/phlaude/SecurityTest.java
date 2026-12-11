package com.phlaude;

import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.user;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * The auth boundary (BFF): the API requires a session, the health probes never do.
 * Sign-in itself is the OAuth2 flow, covered by the redirect assertion, not by
 * reaching Google from a test.
 */
@SpringBootTest
@AutoConfigureMockMvc
@Testcontainers
class SecurityTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    MockMvc mvc;

    @Autowired
    JdbcTemplate jdbc;

    private static final String SUBJECT = "security-subject";
    private static final String EMAIL = "security@example.com";

    @BeforeEach
    void seedTenant() {
        Tenants.seed(jdbc, SUBJECT, EMAIL, "SecurityTest tenant");
    }

    @Test
    void anonymousApiReadIsUnauthorized() throws Exception {
        mvc.perform(get("/customers")).andExpect(status().isUnauthorized());
    }

    @Test
    void anonymousApiWriteIsUnauthorized() throws Exception {
        // A valid CSRF token, so the request reaches the auth check rather than
        // being refused at the CSRF filter. The claim under test is the 401.
        mvc.perform(post("/customers")
                        .with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Anon\",\"email\":\"anon@example.com\"}"))
                .andExpect(status().isUnauthorized());
    }

    // The ALB and ECS health checks must work without a login, or the task is
    // taken out of rotation and the service never becomes healthy.
    @Test
    void healthProbesArePublic() throws Exception {
        mvc.perform(get("/actuator/health")).andExpect(status().isOk());
        mvc.perform(get("/actuator/health/liveness")).andExpect(status().isOk());
        mvc.perform(get("/actuator/health/readiness")).andExpect(status().isOk());
    }

    // The sign-in entry point is a 302 to Google's authorization endpoint, built
    // by Spring. This proves the handshake is wired without reaching Google.
    @Test
    void signInEntryPointRedirectsToGoogle() throws Exception {
        mvc.perform(get("/oauth2/authorization/google"))
                .andExpect(status().is3xxRedirection())
                .andExpect(redirectedUrlPattern("https://accounts.google.com/**"));
    }

    // With the session cookie sent automatically, an authenticated write with no
    // CSRF token must be refused — that is what stops a cross-site page riding the
    // cookie. The token travels in a JS-readable cookie echoed as a header.
    @Test
    void authenticatedWriteWithoutCsrfTokenIsForbidden() throws Exception {
        mvc.perform(post("/customers")
                        .with(user("datafabricz@gmail.com"))
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"NoToken\",\"email\":\"n@example.com\"}"))
                .andExpect(status().isForbidden());
    }

    @Test
    void authenticatedWriteWithCsrfTokenIsAccepted() throws Exception {
        mvc.perform(post("/customers")
                        .with(Tenants.oidc(SUBJECT, EMAIL))
                        .with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"WithToken\",\"email\":\"w@example.com\"}"))
                .andExpect(status().isCreated());
    }

    // The SPA probes /me on load; anonymous must be a 401 (read as "signed out"),
    // not a redirect into the Google handshake.
    @Test
    void anonymousMeIsUnauthorized() throws Exception {
        mvc.perform(get("/me")).andExpect(status().isUnauthorized());
    }

    @Test
    void meReportsTheSignedInUserAndTheirTenants() throws Exception {
        mvc.perform(get("/me").with(Tenants.oidc(SUBJECT, EMAIL)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.id").isNumber())
                .andExpect(jsonPath("$.email").value(EMAIL))
                .andExpect(jsonPath("$.activeTenant.role").value("owner"))
                .andExpect(jsonPath("$.tenants[0].name").value("SecurityTest tenant"));
    }
}
