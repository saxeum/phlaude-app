package com.phlaude.security;

import org.springframework.security.oauth2.client.oidc.userinfo.OidcUserRequest;
import org.springframework.security.oauth2.client.oidc.userinfo.OidcUserService;
import org.springframework.security.oauth2.client.userinfo.OAuth2UserService;
import org.springframework.security.oauth2.core.OAuth2AuthenticationException;
import org.springframework.security.oauth2.core.OAuth2Error;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;

/**
 * Verifies the id_token and refuses an email Google has not vouched for (#51).
 *
 * <p>Admission — whether this identity has a tenant to belong to — is no longer
 * decided here (#72): it moved to {@code TenantProvisioning}, so a membership
 * wins over the global {@code ALLOWED_EMAILS} list and an invited or seeded member
 * is admitted without being on it. This service only guarantees the caller is a
 * real Google account with a verified address; the tenant gate runs afterwards.
 */
public class AllowlistOidcUserService implements OAuth2UserService<OidcUserRequest, OidcUser> {

    private final OidcUserService delegate = new OidcUserService();

    @Override
    public OidcUser loadUser(OidcUserRequest userRequest) throws OAuth2AuthenticationException {
        OidcUser user = delegate.loadUser(userRequest);

        // email_verified is set by Google; refuse to trust an unverified address.
        if (Boolean.FALSE.equals(user.getEmailVerified())) {
            throw new OAuth2AuthenticationException(
                    new OAuth2Error("access_denied", "This account is not allowed to sign in.", null));
        }
        return user;
    }
}
