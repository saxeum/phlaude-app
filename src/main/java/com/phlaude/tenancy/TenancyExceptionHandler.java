package com.phlaude.tenancy;

import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.RestControllerAdvice;

/**
 * A signed-in identity with no tenant to belong to is refused rather than served
 * an empty list. This is the request-time counterpart of the sign-in refusal: a
 * session that outlives a revoked membership is not honoured.
 */
@RestControllerAdvice
public class TenancyExceptionHandler {

    @ExceptionHandler(NotProvisionedException.class)
    @ResponseStatus(HttpStatus.FORBIDDEN)
    public void notProvisioned() {
    }
}
