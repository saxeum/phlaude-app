package com.phlaude.tenancy;

/**
 * The caller is not a member of the tenant they asked about. Answered as 404, not
 * 403: whether a tenant the caller cannot see exists is not theirs to learn
 * (existence does not leak), matching the customer isolation rule.
 */
public class NotAMemberException extends RuntimeException {
    public NotAMemberException(String message) {
        super(message);
    }
}
