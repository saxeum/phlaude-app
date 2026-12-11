package com.phlaude.tenancy;

import java.util.List;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

/**
 * Member and invite management for a tenant (#76). Every method takes the tenant
 * id explicitly; the controller has already established the caller's role, so the
 * predicates here are about the rows being changed, not about who is asking.
 */
@Service
public class TenantManagementService {

    private final TenantRepository repository;

    public TenantManagementService(TenantRepository repository) {
        this.repository = repository;
    }

    public List<MemberRow> members(long tenantId) {
        return repository.members(tenantId);
    }

    public List<InviteRow> invites(long tenantId) {
        return repository.invites(tenantId);
    }

    /**
     * Invite an email to the tenant. A duplicate — already a member, or already
     * invited — is a 409 rather than a second row: {@code UNIQUE (tenant_id,
     * email)} would reject the insert anyway, so the check makes the answer
     * deliberate and the message useful.
     */
    @Transactional
    public InviteRow invite(long tenantId, String email, String role, long invitedBy) {
        String normal = email.toLowerCase().trim();
        boolean alreadyMember = repository.members(tenantId).stream()
                .anyMatch(m -> m.email() != null && m.email().equalsIgnoreCase(normal));
        if (alreadyMember || repository.inviteExists(tenantId, normal)) {
            throw new ConflictException(normal + " is already a member or already invited");
        }
        long id = repository.createInvite(tenantId, normal, role, invitedBy);
        return new InviteRow(id, normal, role);
    }

    /** Revoke a pending invite in the tenant. Absent (or another tenant's) is 404. */
    @Transactional
    public void revokeInvite(long tenantId, long inviteId) {
        if (!repository.deleteInvite(tenantId, inviteId)) {
            throw new NotAMemberException("No invite " + inviteId + " in tenant " + tenantId);
        }
    }

    /**
     * Remove a member. Two refusals, both 409:
     *
     * <ul>
     *   <li>An owner may not remove themselves. Leaving is a different act with
     *       different rules (transferring ownership first); until one exists this
     *       is blocked so a lone owner cannot strand their own tenant.</li>
     *   <li>The last owner may not be removed at all: a tenant with no owner could
     *       never be administered again, and no path restores one.</li>
     * </ul>
     *
     * @param actingUserId the caller, so self-removal is refused by identity rather
     *                     than by trusting the client to exclude its own row
     */
    @Transactional
    public void removeMember(long tenantId, long userId, long actingUserId) {
        if (userId == actingUserId) {
            throw new ConflictException(
                    "You cannot remove yourself from tenant " + tenantId
                            + "; another owner must do it");
        }
        boolean owner = repository.members(tenantId).stream()
                .anyMatch(m -> m.id() == userId && "owner".equals(m.role()));
        if (owner && repository.ownerCount(tenantId) <= 1) {
            throw new ConflictException("Cannot remove the last owner of tenant " + tenantId);
        }
        if (!repository.removeMember(tenantId, userId)) {
            throw new NotAMemberException("User " + userId + " is not a member of tenant " + tenantId);
        }
    }
}
