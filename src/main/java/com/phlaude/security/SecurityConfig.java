package com.phlaude.security;

import com.phlaude.tenancy.TenancyProperties;
import com.phlaude.tenancy.TenantSuccessHandler;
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
 * <p>Admission is now the tenant gate (#72): the OIDC service verifies the
 * identity, and {@link TenantSuccessHandler} provisions it and refuses an identity
 * with no tenant to belong to. CSRF (#53) still protects the state-changing calls.
 */
@Configuration
@EnableConfigurationProperties({AllowlistProperties.class, TenancyProperties.class})
public class SecurityConfig {

    @Bean
    SecurityFilterChain securityFilterChain(HttpSecurity http, TenantSuccessHandler successHandler)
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
                        // Provision and pick the active tenant on success; a
                        // verified identity with no tenant to belong to is sent to
                        // the sign-in error path instead of into the app (#72).
                        .successHandler(successHandler)
                        // After Google verifies the id_token, the OIDC service
                        // refuses an unverified address; the tenant gate runs in
                        // the success handler.
                        .userInfoEndpoint(ui -> ui.oidcUserService(oidcUserService())))
                .exceptionHandling(ex -> ex
                        // /customers and /me are called by fetch(), so answer
                        // anonymous with a status the client can branch on rather
                        // than a 302 into the Google handshake.
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/customers/**"))
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/me"))
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/tenants/**"))
                        .defaultAuthenticationEntryPointFor(
                                new HttpStatusEntryPoint(HttpStatus.UNAUTHORIZED),
                                PathPatternRequestMatcher.pathPattern("/session/**")))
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
                        // A null attribute name forces the token to be resolved every
                        // request — i.e. the cookie is written on first contact.
                        .csrfTokenRequestHandler(new CsrfTokenRequestAttributeHandler() {{
                            setCsrfRequestAttributeName(null);
                        }}));

        return http.build();
    }

    @Bean
    OAuth2UserService<OidcUserRequest, OidcUser> oidcUserService() {
        return new AllowlistOidcUserService();
    }
}
