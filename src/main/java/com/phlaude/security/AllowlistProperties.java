package com.phlaude.security;

import java.util.List;
import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Who may sign in. Empty means nobody — the fail-safe default: an unconfigured
 * deployment admits no one rather than everyone.
 *
 * <p>Set {@code ALLOWED_EMAILS} to a comma-separated list of addresses, or to the
 * single token {@code *} to admit any Google-verified account. The wildcard is
 * spelled out rather than inferred so "everyone" is a deliberate act, not the
 * accident of an empty or mistyped value.
 */
@ConfigurationProperties(prefix = "app.auth")
public record AllowlistProperties(List<String> allowedEmails) {

    /** Admits any verified account, whoever they are. */
    public static final String ANY = "*";

    public boolean allows(String email) {
        if (email == null || allowedEmails == null) {
            return false;
        }
        if (allowedEmails.contains(ANY)) {
            return true;
        }
        return allowedEmails.stream().anyMatch(a -> a.equalsIgnoreCase(email));
    }
}
