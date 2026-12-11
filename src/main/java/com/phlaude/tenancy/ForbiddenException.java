package com.phlaude.tenancy;

/**
 * The caller explicitly named a tenant they are not a member of. Answered as 403
 * rather than 404: unlike a probe of {@code /tenants/{id}}, the client has stated
 * the tenant it wants, so the honest answer is "not yours", not a pretended
 * non-existence. Used by the tenant switch (#77).
 */
public class ForbiddenException extends RuntimeException {
    public ForbiddenException(String message) {
        super(message);
    }
}
