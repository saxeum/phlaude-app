package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;

import com.phlaude.tenancy.TenantRepository;
import com.phlaude.tenancy.TenantService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.jdbc.core.JdbcTemplate;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

/**
 * The operator seed (#69): one call creates a tenant and its first owner, so a
 * tenant is never ownerless. This is the seam the parked admin app (#84) wraps.
 */
@SpringBootTest
@Testcontainers
class TenantServiceTest {

    @Container
    @ServiceConnection
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Autowired
    TenantService service;

    @Autowired
    TenantRepository repository;

    @Autowired
    JdbcTemplate jdbc;

    @Test
    void createMakesATenantWithOneOwner() {
        long tenantId = service.create("Seeded Co", "seed-subject", "seed@example.com");

        assertThat(tenantId).isPositive();
        long userId = TenantServiceTestSupport.userId(jdbc, "seed-subject");
        assertThat(repository.memberships(userId))
                .singleElement()
                .satisfies(m -> {
                    assertThat(m.id()).isEqualTo(tenantId);
                    assertThat(m.name()).isEqualTo("Seeded Co");
                    assertThat(m.role()).isEqualTo("owner");
                });
    }

    @Test
    void createUpsertsTheOwnerSoItWorksBeforeFirstSignIn() {
        long tenantId = service.create("Two", "two-subject", "two@example.com");
        assertThat(repository.tenantExists(tenantId)).isTrue();
        Integer users = jdbc.queryForObject(
                "SELECT COUNT(*) FROM app_user WHERE oidc_subject = ?", Integer.class, "two-subject");
        assertThat(users).isEqualTo(1);
    }
}
