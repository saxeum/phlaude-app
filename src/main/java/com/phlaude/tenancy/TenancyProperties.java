package com.phlaude.tenancy;

import org.springframework.boot.context.properties.ConfigurationProperties;

/**
 * Tenancy configuration.
 *
 * <p>{@code legacyTenantOwnerEmail} names the verified address that takes
 * ownership of the pre-existing data in the {@code Legacy} tenant at first
 * sign-in. The migration cannot invent an owner, so this is how the legacy rows
 * get one. Unset (the default) means the legacy tenant stays unowned.
 */
@ConfigurationProperties(prefix = "app.tenancy")
public record TenancyProperties(String legacyTenantOwnerEmail) {
}
