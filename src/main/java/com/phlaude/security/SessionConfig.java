package com.phlaude.security;

import org.springframework.context.annotation.Configuration;
import org.springframework.session.jdbc.config.annotation.web.http.EnableJdbcHttpSession;

/**
 * Sessions in the shared MySQL, not in the task's memory (#49). See
 * {@code docs/bff-google-auth.md}.
 *
 * <p>The ALB spreads requests across two ECS tasks; a session held per-process
 * would authenticate on whichever task answered the sign-in and 401 on the other.
 * Backing it with the same database the city table uses closes that — the same
 * per-process-state trap the customer table already closed once.
 *
 * <p>Enabled explicitly rather than through {@code spring.session.store-type}:
 * Spring Boot 4 carries no session auto-configuration in this dependency set, so
 * the property is inert. {@code @EnableJdbcHttpSession} does not create the tables
 * either — the app owns its DDL, and the V1 Flyway baseline creates them.
 */
@Configuration
@EnableJdbcHttpSession
public class SessionConfig {
}
