package com.phlaude;

import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.user;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.oidcLogin;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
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
                        .with(user("datafabricz@gmail.com"))
                        .with(csrf())
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"WithToken\",\"email\":\"w@example.com\"}"))
                .andExpect(status().isCreated());
    }

    // The SPA probes /me on load; anonymous must be a 401 (read as "signed out"),
    // not a redirect into the Google handshake.
    @SuppressWarnings("unused")
    private static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.OidcLoginRequestPostProcessor oidcUser(String email) {
        return oidcLogin().idToken(t -> t.claim("email", email).claim("email_verified", true));
    }

    @Test
    void anonymousMeIsUnauthorized() throws Exception {
        mvc.perform(get("/me")).andExpect(status().isUnauthorized());
    }

    @Test
    void meReportsTheSignedInUser() throws Exception {
        mvc.perform(get("/me").with(oidcUser("datafabricz@gmail.com")))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.email").value("datafabricz@gmail.com"));
    }
}
