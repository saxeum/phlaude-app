package com.phlaude.tenancy;

/**
 * The request is well-formed and authorised but cannot be applied: an email that
 * is already a member or already invited (409), or an attempt to remove the last
 * owner (409 — lockout is refused).
 */
public class ConflictException extends RuntimeException {
    public ConflictException(String message) {
        super(message);
    }
}
