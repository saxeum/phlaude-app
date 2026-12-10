package com.phlaude.security;

import java.util.List;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Who may sign in. Empty means nobody — the fail-safe default: an unconfigured
 * deployment admits no one rather than everyone. Set {@code ALLOWED_EMAILS} (a
 * comma-separated list) to the addresses that should get in.
 */
@ConfigurationProperties(prefix = "app.auth")
public record AllowlistProperties(List<String> allowedEmails) {

    public boolean allows(String email) {
        return email != null
                && allowedEmails != null
                && allowedEmails.stream().anyMatch(a -> a.equalsIgnoreCase(email));
    }
}
