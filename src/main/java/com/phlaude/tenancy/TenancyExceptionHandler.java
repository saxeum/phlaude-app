package com.phlaude.tenancy;

import java.util.Map;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/**
 * A signed-in identity with no tenant to belong to is refused rather than served
 * an empty list. This is the request-time counterpart of the sign-in refusal: a
 * session that outlives a revoked membership is not honoured.
 *
 * <p>The refusal carries a message. A bare {@code @ResponseStatus} on a
 * {@code void} handler produces an empty body, and the SPA then falls back to
 * {@code Response.statusText} — which HTTP/2 (CloudFront) leaves blank — so the
 * refusal surfaced as a silent failure. A body the client can read turns it back
 * into an explanation the user can act on.
 */
@RestControllerAdvice
public class TenancyExceptionHandler {

    @ExceptionHandler(NotProvisionedException.class)
    public ResponseEntity<Map<String, String>> notProvisioned() {
        return ResponseEntity.status(HttpStatus.FORBIDDEN).body(Map.of(
                "error", "Forbidden",
                "message", "You are not a member of any team yet. "
                        + "Ask an existing member for an invite."));
    }
}
