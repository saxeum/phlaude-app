package com.phlaude.tenancy;

import com.phlaude.api.TenantsApi;
import com.phlaude.api.model.Invite;
import com.phlaude.api.model.InviteInput;
import com.phlaude.api.model.Member;
import jakarta.servlet.http.HttpServletRequest;
import java.util.List;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.oauth2.core.oidc.user.OidcUser;
import org.springframework.web.bind.annotation.RestController;

/**
 * Team management under {@code /tenants/{id}} (#76), implementing the
 * spec-generated {@link TenantsApi}. Routing, validation and mapping come from the
 * generated interface; the caller's role is established here before the service
 * is called.
 *
 * <p>Authorisation is deliberate about status codes: a non-member gets {@code 404}
 * (whether the tenant exists is not theirs to learn — the same rule as customers),
 * while a member who is not an owner gets {@code 403} (the tenant is visible to
 * them; the refusal is about the role).
 *
 * <p>The {@code HttpServletRequest} is injected as a proxy for the same reason as
 * {@link com.phlaude.customer.CustomerController}: the generated methods carry no
 * request parameter to read the principal from.
 */
@RestController
public class TenantController implements TenantsApi {

    private final TenantAccess access;
    private final TenantManagementService service;
    private final HttpServletRequest request;

    public TenantController(TenantAccess access, TenantManagementService service,
            HttpServletRequest request) {
        this.access = access;
        this.service = service;
        this.request = request;
    }

    @Override
    public ResponseEntity<List<Member>> listMembers(Long id) {
        // Any member may read the roster; a non-member is a 404.
        access.requireMember(user(), id);
        return ResponseEntity.ok(service.members(id).stream().map(TenantController::toMember).toList());
    }

    @Override
    public ResponseEntity<List<Invite>> listInvites(Long id) {
        access.requireOwner(user(), id);
        return ResponseEntity.ok(service.invites(id).stream().map(TenantController::toInvite).toList());
    }

    @Override
    public ResponseEntity<Invite> createInvite(Long id, InviteInput inviteInput) {
        access.requireOwner(user(), id);
        long invitedBy = access.userId(user());
        InviteRow row = service.invite(id, inviteInput.getEmail(),
                inviteInput.getRole().getValue(), invitedBy);
        return ResponseEntity.status(HttpStatus.CREATED).body(toInvite(row));
    }

    @Override
    public ResponseEntity<Void> revokeInvite(Long id, Long inviteId) {
        access.requireOwner(user(), id);
        service.revokeInvite(id, inviteId);
        return ResponseEntity.noContent().build();
    }

    @Override
    public ResponseEntity<Void> removeMember(Long id, Long userId) {
        access.requireOwner(user(), id);
        service.removeMember(id, userId, access.userId(user()));
        return ResponseEntity.noContent().build();
    }

    private OidcUser user() {
        Authentication auth = (Authentication) request.getUserPrincipal();
        return (OidcUser) auth.getPrincipal();
    }

    private static Member toMember(MemberRow row) {
        return new Member(row.id(), row.email(), Member.RoleEnum.fromValue(row.role()))
                .displayName(row.displayName());
    }

    private static Invite toInvite(InviteRow row) {
        return new Invite(row.id(), row.email(), Invite.RoleEnum.fromValue(row.role()));
    }
}
