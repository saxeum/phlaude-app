package com.phlaude.security;

import java.util.Map;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RestController;

/**
 * The SPA's session probe (#54): who am I, if anyone. Anonymous callers get 401
 * (the security config's API entry point), which the app reads as "signed out".
 */
@RestController
public class MeController {

    @GetMapping("/me")
    public Map<String, Object> me(@AuthenticationPrincipal OidcUser user) {
        return Map.of(
                "email", user.getEmail(),
                "name", user.getFullName() == null ? user.getEmail() : user.getFullName());
    }
}
