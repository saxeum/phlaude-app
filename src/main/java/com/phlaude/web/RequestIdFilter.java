package com.phlaude.web;

import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import java.io.IOException;
import java.util.UUID;
import org.slf4j.MDC;
import org.springframework.core.Ordered;
import org.springframework.core.annotation.Order;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

/**
 * Puts a correlation id on every request and every response (DORA issue #26).
 *
 * <p>An inbound {@code X-Request-Id} is honoured — the edge (CloudFront/WAF) or a
 * caller may already have minted one — otherwise a UUID is generated here. The id
 * goes into the SLF4J MDC so it appears on every log line for the request, and back
 * out on the response header so a client can quote it. That is what lets a failure
 * be attributed to the request that caused it, which CFR and time-to-restore
 * analysis need.
 *
 * <p>Deliberately not an edge header: this is an origin concern (the edge cannot
 * know which request the app saw), so it is added here, not in the CloudFront
 * response-headers policy.
 */
@Component
@Order(Ordered.HIGHEST_PRECEDENCE)
public class RequestIdFilter extends OncePerRequestFilter {

    public static final String HEADER = "X-Request-Id";
    public static final String MDC_KEY = "requestId";

    @Override
    protected void doFilterInternal(
            HttpServletRequest request, HttpServletResponse response, FilterChain chain)
            throws ServletException, IOException {
        String requestId = request.getHeader(HEADER);
        if (requestId == null || requestId.isBlank()) {
            requestId = UUID.randomUUID().toString();
        }

        MDC.put(MDC_KEY, requestId);
        response.setHeader(HEADER, requestId);
        try {
            chain.doFilter(request, response);
        } finally {
            // The thread is pooled: an MDC entry left behind would leak the id
            // from this request onto the next one on the same thread.
            MDC.remove(MDC_KEY);
        }
    }
}
