package com.phlaude;

import static org.assertj.core.api.Assertions.assertThat;

import org.flywaydb.core.Flyway;
import org.junit.jupiter.api.Test;
import org.testcontainers.containers.MySQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;

import java.sql.Connection;
import java.sql.DriverManager;
import java.sql.ResultSet;
import java.sql.Statement;

/**
 * Flyway is the schema owner (#67): db/migration is applied in order, and an
 * existing database that predates Flyway adopts it without re-running the DDL.
 *
 * <p>Each test drives Flyway against its own database on a real MySQL container,
 * so the empty-schema path and the pre-Flyway path are independent.
 */
@Testcontainers
class MigrationTest {

    @Container
    static MySQLContainer<?> mysql = new MySQLContainer<>("mysql:8.4")
            .withDatabaseName("phlaude");

    @Test
    void emptyDatabaseRunsTheBaseline() throws Exception {
        String db = freshDatabase("mig_empty");
        Flyway flyway = flyway(db);

        flyway.migrate();

        assertThat(flyway.info().current().getVersion().getVersion()).isEqualTo("3");
        assertThat(tableExists(db, "customer")).isTrue();
        assertThat(tableExists(db, "SPRING_SESSION")).isTrue();
        assertThat(tableExists(db, "SPRING_SESSION_ATTRIBUTES")).isTrue();
        assertThat(tableExists(db, "flyway_schema_history")).isTrue();
        // V2 adds the tenancy tables.
        assertThat(tableExists(db, "tenant")).isTrue();
        assertThat(tableExists(db, "app_user")).isTrue();
        assertThat(tableExists(db, "tenant_member")).isTrue();
        // V3 adds invites.
        assertThat(tableExists(db, "tenant_invite")).isTrue();
    }

    @Test
    void existingDatabaseIsBaselinedWithoutLosingRows() throws Exception {
        // Simulate a live single-tenant database: the tables exist, populated,
        // but there is no Flyway history. This is the state the V1 migration must
        // adopt, not recreate.
        String db = freshDatabase("mig_existing");
        try (Connection c = connect(db); Statement s = c.createStatement()) {
            s.execute("CREATE TABLE customer (id BIGINT NOT NULL AUTO_INCREMENT, "
                    + "name VARCHAR(255) NOT NULL, email VARCHAR(320) NOT NULL, PRIMARY KEY (id)) "
                    + "ENGINE=InnoDB DEFAULT CHARSET=utf8mb4");
            s.execute("INSERT INTO customer (name, email) VALUES ('Ada', 'ada@example.com')");
        }

        Flyway flyway = flyway(db);
        flyway.migrate();

        // Baselined at V1, then V2 runs on top: pre-existing DDL is trusted, not
        // re-run, and the tenancy tables are added.
        assertThat(flyway.info().current().getVersion().getVersion()).isEqualTo("3");
        // The row survived — the baseline did not drop and recreate the table —
        // and the migration put it in the legacy tenant.
        try (Connection c = connect(db); Statement s = c.createStatement();
             ResultSet rs = s.executeQuery("SELECT tenant_id FROM customer")) {
            rs.next();
            assertThat(rs.getLong(1)).isEqualTo(1L);
        }
        assertThat(columnIsNotNullable(db, "customer", "tenant_id")).isTrue();
    }

    private Flyway flyway(String db) {
        return Flyway.configure()
                .dataSource(url(db), "root", mysql.getPassword())
                .locations("classpath:db/migration")
                .baselineOnMigrate(true)
                .baselineVersion("1")
                .load();
    }

    /** Create and return a database of its own, so tests do not share state. */
    private String freshDatabase(String name) throws Exception {
        try (Connection c = connect(null); Statement s = c.createStatement()) {
            s.execute("CREATE DATABASE " + name);
        }
        return name;
    }

    private String url(String db) {
        String base = mysql.getJdbcUrl();
        int q = base.indexOf('?');
        String query = q >= 0 ? base.substring(q) : "";
        String host = base.substring(0, base.lastIndexOf('/', q < 0 ? base.length() : q));
        return host + "/" + (db == null ? "" : db) + query;
    }

    private Connection connect(String db) throws Exception {
        return DriverManager.getConnection(url(db), "root", mysql.getPassword());
    }

    private boolean columnIsNotNullable(String db, String table, String column)
            throws Exception {
        try (Connection c = connect(db);
             var ps = c.prepareStatement(
                     "SELECT is_nullable FROM information_schema.columns "
                             + "WHERE table_schema = ? AND table_name = ? AND column_name = ?")) {
            ps.setString(1, db);
            ps.setString(2, table);
            ps.setString(3, column);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return "NO".equals(rs.getString(1));
            }
        }
    }

    private boolean tableExists(String db, String name) throws Exception {
        try (Connection c = connect(db);
             var ps = c.prepareStatement(
                     "SELECT COUNT(*) FROM information_schema.tables "
                             + "WHERE table_schema = ? AND table_name = ?")) {
            ps.setString(1, db);
            ps.setString(2, name);
            try (ResultSet rs = ps.executeQuery()) {
                rs.next();
                return rs.getInt(1) == 1;
            }
        }
    }
}
