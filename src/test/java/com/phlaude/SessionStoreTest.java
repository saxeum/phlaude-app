package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;

import org.junit.jupiter.api.Test;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.test.web.server.LocalServerPort;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.jdbc.core.JdbcTemplate;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * Sessions are stored in MySQL, not in the task's memory (#49) — what lets a
 * sign-in on one ECS task be honoured by the other.
 *
 * <p>Runs on a real servlet container (not MockMvc): Spring Session commits to the
 * store as the response is committed, and a mocked request never does. Starting the
 * sign-in flow writes the OAuth2 authorization request into the session, so one
 * request is enough to prove the store is used.
 */
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
@Testcontainers
class SessionStoreTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @LocalServerPort
    int port;

    @Autowired
    JdbcTemplate jdbc;

    @Test
    void startingSignInWritesASessionRowToMySQL() {
        int before = countSessions();

        // The JDK client does not follow redirects by default, so we observe the
        // 302 back rather than fetching Google.
        HttpResponse<Void> response = send("/oauth2/authorization/google");

        assertThat(response.statusCode())
                .as("redirect into the Google handshake")
                .isBetween(300, 399);
        assertThat(countSessions())
                .as("the OAuth2 authorization request is saved to the shared session store")
                .isGreaterThan(before);
    }

    @Test
    void theSessionTablesExist() {
        // the V1 Flyway baseline created them; the app owns its DDL.
        Integer n = jdbc.queryForObject(
                "SELECT COUNT(*) FROM information_schema.tables "
                        + "WHERE table_schema = DATABASE() "
                        + "AND table_name IN ('SPRING_SESSION', 'SPRING_SESSION_ATTRIBUTES')",
                Integer.class);
        assertThat(n).isEqualTo(2);
    }

    private HttpResponse<Void> send(String path) {
        try {
            HttpRequest request = HttpRequest.newBuilder()
                    .uri(URI.create("http://localhost:" + port + path))
                    .GET()
                    .build();
            return HttpClient.newBuilder()
                    .followRedirects(HttpClient.Redirect.NEVER)
                    .build()
                    .send(request, HttpResponse.BodyHandlers.discarding());
        } catch (Exception e) {
            throw new IllegalStateException(e);
        }
    }

    private int countSessions() {
        return jdbc.queryForObject("SELECT COUNT(*) FROM SPRING_SESSION", Integer.class);
    }
}
