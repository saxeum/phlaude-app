package com.phlaude.tenancy;

/**
 * The caller is a member of the tenant but not an owner, and the action is
 * owner-only. Answered as 403: the tenant is visible to them, so hiding its
 * existence buys nothing — the refusal is about the role.
 */
public class NotOwnerException extends RuntimeException {
    public NotOwnerException(String message) {
        super(message);
    }
}
