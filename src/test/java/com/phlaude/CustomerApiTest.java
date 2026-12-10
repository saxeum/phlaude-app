package com.phlaude;

import static org.hamcrest.Matchers.containsString;
import static org.springframework.security.test.web.servlet.request.SecurityMockMvcRequestPostProcessors.csrf;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.*;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.ResultActions;
import org.springframework.test.web.servlet.request.MockHttpServletRequestBuilder;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * The API against a real MySQL. @ServiceConnection points the app's datasource
 * at the container, so this exercises the same JDBC code ECS runs.
 */
@SpringBootTest
@AutoConfigureMockMvc
@Testcontainers
class CustomerApiTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    MockMvc mvc;

    @Autowired
    JdbcTemplate jdbc;

    // The API requires a session and a tenant. These tests are about the API
    // logic, so ride as an authenticated member of a seeded tenant; anonymous
    // access is asserted in SecurityTest.
    private static final String SUBJECT = "cust-api-subject";
    private static final String EMAIL = "cust-api@example.com";

    @BeforeEach
    void seedTenant() {
        Tenants.seed(jdbc, SUBJECT, EMAIL, "CustomerApiTest tenant");
    }

    private ResultActions perform(MockHttpServletRequestBuilder request) throws Exception {
        return mvc.perform(request.with(Tenants.oidc(SUBJECT, EMAIL)).with(csrf()));
    }

    private long create(String name, String email) throws Exception {
        String body = perform(post("/customers")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"" + name + "\",\"email\":\"" + email + "\"}"))
                .andExpect(status().isCreated())
                .andExpect(jsonPath("$.id").exists())
                .andReturn().getResponse().getContentAsString();
        return ((Number) com.jayway.jsonpath.JsonPath.read(body, "$.id")).longValue();
    }

    @Test
    void createThenFetchById() throws Exception {
        long id = create("Ada", "ada@example.com");
        perform(get("/customers/" + id))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("Ada"));
    }

    @Test
    void listContainsCreatedCustomer() throws Exception {
        long id = create("Grace", "grace@example.com");
        perform(get("/customers"))
                .andExpect(status().isOk())
                .andExpect(content().string(containsString("\"id\":" + id)));
    }

    @Test
    void updateCustomer() throws Exception {
        long id = create("Alan", "alan@example.com");
        perform(put("/customers/" + id)
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Alan T.\",\"email\":\"alan.t@example.com\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.name").value("Alan T."));
        perform(get("/customers/" + id))
                .andExpect(jsonPath("$.email").value("alan.t@example.com"));
    }

    @Test
    void deleteCustomer() throws Exception {
        long id = create("Edsger", "edsger@example.com");
        perform(delete("/customers/" + id)).andExpect(status().isNoContent());
        perform(get("/customers/" + id)).andExpect(status().isNotFound());
        perform(delete("/customers/" + id)).andExpect(status().isNotFound());
    }

    @Test
    void rejectsInvalidInput() throws Exception {
        perform(post("/customers")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"\",\"email\":\"not-an-email\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void rejectsNamesOverTheSpecifiedMaxLength() throws Exception {
        // 100 is allowed; 101 must be a 400 from validation, not the database's
        // VARCHAR(255) truncation, which used to surface as a 500.
        create("A".repeat(100), "max@example.com");
        perform(post("/customers")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"" + "A".repeat(101) + "\",\"email\":\"over@example.com\"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    void unknownCustomerIs404() throws Exception {
        perform(get("/customers/99999999")).andExpect(status().isNotFound());
    }

    @Test
    void updateUnknownIs404() throws Exception {
        perform(put("/customers/99999999")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"name\":\"Nobody\",\"email\":\"nobody@example.com\"}"))
                .andExpect(status().isNotFound());
    }

    @Test
    void responseCarriesACorrelationIdAndEchoesAnInboundOne() throws Exception {
        // Issue #26: a generated id when the client sends none...
        perform(get("/customers"))
                .andExpect(status().isOk())
                .andExpect(header().exists("X-Request-Id"));

        // ...and the client's id when it does, so a caller can quote one id.
        perform(get("/customers").header("X-Request-Id", "abc-123"))
                .andExpect(status().isOk())
                .andExpect(header().string("X-Request-Id", "abc-123"));
    }
}
