package com.phlaude.security;

import org.springframework.security.oauth2.client.oidc.userinfo.OidcUserRequest;
import org.springframework.security.oauth2.client.oidc.userinfo.OidcUserService;
import org.springframework.security.oauth2.client.userinfo.OAuth2UserService;
import org.springframework.security.oauth2.core.OAuth2AuthenticationException;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;

/**
 * Admits only the configured addresses (#51). Delegates to the standard OIDC
 * service — which verifies the id_token — and then checks the verified email
 * against the allowlist.
 *
 * <p>The check is on the email Google returned in the verified id_token, not on
 * anything the client sent, so it cannot be spoofed by the caller. With the
 * wildcard ({@code ALLOWED_EMAILS=*}) any account that passes Google's verification
 * is admitted, but the {@code email_verified} requirement still stands: an account
 * whose address Google has not vouched for is refused even then.
 */
public class AllowlistOidcUserService implements OAuth2UserService<OidcUserRequest, OidcUser> {

    private final OidcUserService delegate = new OidcUserService();
    private final AllowlistProperties allowlist;

    public AllowlistOidcUserService(AllowlistProperties allowlist) {
        this.allowlist = allowlist;
    }

    @Override
    public OidcUser loadUser(OidcUserRequest userRequest) throws OAuth2AuthenticationException {
        OidcUser user = delegate.loadUser(userRequest);

        // email_verified is set by Google; refuse to trust an unverified address.
        Boolean verified = user.getEmailVerified();
        String email = user.getEmail();
        if (Boolean.FALSE.equals(verified) || !allowlist.allows(email)) {
            throw new OAuth2AuthenticationException(
                    new OAuth2Error("access_denied", "This account is not allowed to sign in.", null));
        }
        return user;
    }
}
