package com.phlaude.tenancy;

import java.util.Map;
import org.springframework.dao.DuplicateKeyException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/**
 * Turns the tenancy refusals into status codes with a message the SPA can read.
 *
 * <p>Every body carries {@code message}: a bare {@code @ResponseStatus} on a
 * {@code void} handler produces an empty body, and the SPA then falls back to
 * {@code Response.statusText} — which HTTP/2 leaves blank — so the refusal would
 * surface as a silent failure instead of an explanation.
 *
 * <p>The status codes are the isolation rule: a non-member is hidden behind
 * {@code 404} (whether the tenant exists is not theirs to learn), a member without
 * the role is {@code 403}, and a well-formed request that cannot be applied is
 * {@code 409}.
 */
@RestControllerAdvice
public class TenancyExceptionHandler {

    @ExceptionHandler(NotProvisionedException.class)
    public ResponseEntity<Map<String, String>> notProvisioned() {
        return body(HttpStatus.FORBIDDEN, "You are not a member of any team yet. "
                + "Ask an existing member for an invite.");
    }

    @ExceptionHandler(NotAMemberException.class)
    public ResponseEntity<Map<String, String>> notAMember() {
        // 404, not 403: existence does not leak.
        return body(HttpStatus.NOT_FOUND, "No such tenant.");
    }

    @ExceptionHandler(NotOwnerException.class)
    public ResponseEntity<Map<String, String>> notOwner() {
        return body(HttpStatus.FORBIDDEN, "Only an owner may manage the team.");
    }

    @ExceptionHandler(ForbiddenException.class)
    public ResponseEntity<Map<String, String>> forbidden(ForbiddenException e) {
        return body(HttpStatus.FORBIDDEN, e.getMessage());
    }

    @ExceptionHandler(ConflictException.class)
    public ResponseEntity<Map<String, String>> conflict(ConflictException e) {
        return body(HttpStatus.CONFLICT, e.getMessage());
    }

    /** The unique-key guard fired between the check and the insert: still a 409. */
    @ExceptionHandler(DuplicateKeyException.class)
    public ResponseEntity<Map<String, String>> duplicate() {
        return body(HttpStatus.CONFLICT, "That email is already a member or already invited.");
    }

    private static ResponseEntity<Map<String, String>> body(HttpStatus status, String message) {
        return ResponseEntity.status(status).body(Map.of("error", status.getReasonPhrase(), "message", message));
    }
}
