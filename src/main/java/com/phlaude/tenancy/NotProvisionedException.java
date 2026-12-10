package com.phlaude.tenancy;

/**
 * A verified identity that cannot be given a tenant: no membership, no pending
 * invite, and not the configured legacy owner. Sign-in is refused.
 */
public class NotProvisionedException extends RuntimeException {
    public NotProvisionedException(String message) {
        super(message);
    }
}
