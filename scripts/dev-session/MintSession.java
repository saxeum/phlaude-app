/*
 * MintSession -- serialize a Spring SecurityContext for a given OIDC identity,
 * so a local session can be created without a Google round-trip.
 *
 * Spring Session stores the SecurityContext as JDK-serialized bytes (the blob
 * begins 0xACED0005) in SPRING_SESSION_ATTRIBUTES, so a hand-written JSON or SQL
 * row cannot stand in for one: the serialVersionUIDs and field layout must match
 * the running app's classes exactly. This program is compiled against the app's
 * own jars (scripts/dev-session.sh extracts them from the running container) and
 * prints the hex of those bytes on stdout. The shell script splices the hex into
 * the SPRING_SESSION_ATTRIBUTES row.
 *
 * Usage: java MintSession <oidc-sub> <email>
 */
import java.io.ByteArrayOutputStream;
import java.io.ObjectOutputStream;
import java.time.Instant;
import java.util.HashMap;
import java.util.HexFormat;
import java.util.List;
import java.util.Map;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContext;
import org.springframework.security.core.context.SecurityContextImpl;
import org.springframework.security.oauth2.client.authentication.OAuth2AuthenticationToken;
import org.springframework.security.oauth2.core.oidc.OidcIdToken;
import org.springframework.security.oauth2.core.oidc.user.DefaultOidcUser;

public final class MintSession {

    private MintSession() {
    }

    public static void main(String[] args) throws Exception {
        if (args.length < 2) {
            System.err.println("usage: MintSession <oidc-sub> <email>");
            System.exit(2);
        }
        String subject = args[0];
        String email = args[1];

        // The claims an OIDC login carries. `sub` is the key the app stores users
        // by (app_user.oidc_subject), so it must match the seeded user.
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", subject);
        claims.put("email", email);
        claims.put("email_verified", true);

        Instant now = Instant.now();
        OidcIdToken idToken =
                new OidcIdToken("dev-session-token", now, now.plusSeconds(3600), claims);
        DefaultOidcUser user = new DefaultOidcUser(
                List.of(new SimpleGrantedAuthority("OIDC_USER")), idToken, "sub");
        OAuth2AuthenticationToken auth =
                new OAuth2AuthenticationToken(user, user.getAuthorities(), "google");

        // The attribute Spring Session persists under
        // HttpSessionSecurityContextRepository.SPRING_SECURITY_CONTEXT_KEY
        // ("SPRING_SECURITY_CONTEXT").
        SecurityContext context = new SecurityContextImpl(auth);

        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        try (ObjectOutputStream out = new ObjectOutputStream(bytes)) {
            out.writeObject(context);
        }
        System.out.println(HexFormat.of().formatHex(bytes.toByteArray()));
    }
}
