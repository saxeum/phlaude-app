package com.phlaude.security;

import org.springframework.boot.context.properties.EnableConfigurationProperties;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpStatus;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.oauth2.client.oidc.userinfo.OidcUserRequest;
import org.springframework.security.oauth2.client.userinfo.OAuth2UserService;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.authentication.HttpStatusEntryPoint;
import org.springframework.security.web.csrf.CookieCsrfTokenRepository;
import org.springframework.security.web.csrf.CsrfTokenRequestAttributeHandler;
import org.springframework.security.web.servlet.util.matcher.PathPatternRequestMatcher;

/**
 * Google sign-in, run server-side (BFF). See {@code docs/bff-google-auth.md}.
 *
 * <p>The browser never holds a token: it is redirected to Google, the app
 * exchanges the code for an id_token server-to-server, and from then on the client
 * carries only an HttpOnly session cookie. Because the SPA and the API are one
 * origin, that cookie is the credential for both — which is why enabling this
 * gates {@code /customers} as well as the page. Sign-in on the UI alone would
 * protect nothing.
 *
 * <p>Anonymous callers are answered by kind: the API returns {@code 401} so a
 * fetch can react, while a browser navigation falls through to the OAuth2 entry
 * point, which 302s into the Google handshake.
 *
 * <p>The allowlist (#51) admits only configured addresses, and CSRF (#53) protects
 * the state-changing calls: together they make the cookie safe to rely on.
 */
@Configuration
@EnableConfigurationProperties(AllowlistProperties.class)
public class SecurityConfig {

    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http, AllowlistProperties allowlist)
            throws Exception {
        http
                .authorizeHttpRequests(auth -> auth
                        // Health probes are how ECS and the ALB keep the task in
                        // rotation; they must never require a login.
                        .requestMatchers("/actuator/health", "/actuator/health/**").permitAll()
                        // The front end, and the OAuth handshake endpoints.
                        .requestMatchers("/", "/index.html", "/assets/**", "/favicon.ico").permitAll()
                        .requestMatchers("/login/**", "/oauth2/**", "/error").permitAll()
                        // Everything else — the customer API included — authenticated.
                        .anyRequest().authenticated())
                .oauth2Login(oauth2 -> oauth2
                        .defaultSuccessUrl("/", true)
                        // After Google verifies the id_token, admit only the
                        // configured addresses (#51). A rejected user is sent to
                        // /login?error, which the SPA can turn into a message.
                        .userInfoEndpoint(ui -> ui.oidcUserService(allowlistUserService(allowlist))))
                .exceptionHandling(ex -> ex
                        // /customers and /me are called by fetch(), so answer
                        // anonymous with a status the client can branch on rather
                        // than a 302 into the Google handshake.
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/customers/**"))
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/me")))
                .logout(logout -> logout
                        .logoutSuccessUrl("/")
                        .invalidateHttpSession(true)
                        .deleteCookies("JSESSIONID"))
                .csrf(csrf -> csrf
                        // The session cookie is sent automatically, so state-changing
                        // requests need a CSRF token. The cookie is JS-readable
                        // (HttpOnly=false) on purpose: the SPA reads XSRF-TOKEN and
                        // echoes it in the X-XSRF-TOKEN header, which a cross-site
                        // attacker cannot read or set. See docs/bff-google-auth.md.
                        .csrfTokenRepository(CookieCsrfTokenRepository.withHttpOnlyFalse())
                        // By default Spring defers the token and only materialises it
                        // when something reads it, so a page load sets no XSRF-TOKEN
                        // cookie and the SPA's first write 403s. A null attribute name
                        // forces the token to be resolved every request — i.e. the
                        // cookie is written on first contact.
                        .csrfTokenRequestHandler(new CsrfTokenRequestAttributeHandler() {{
                            setCsrfRequestAttributeName(null);
                        }}));

        return http.build();
    }

    @Bean
    OAuth2UserService<OidcUserRequest, OidcUser> allowlistUserService(AllowlistProperties allowlist) {
        return new AllowlistOidcUserService(allowlist);
    }
}
