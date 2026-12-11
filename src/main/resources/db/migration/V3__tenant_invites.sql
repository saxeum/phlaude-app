-- Invites: the mechanism that makes a shared tenant for a team (#75). An invite
-- is a pre-authorisation by verified email — no token and no mail service. The
-- invited address is matched against the verified Google email at next sign-in,
-- which converts the invite into a membership and deletes the row. Including an
-- email address the sender owns on the allowlist is the only gate.
CREATE TABLE tenant_invite (
    id         BIGINT       NOT NULL AUTO_INCREMENT,
    tenant_id  BIGINT       NOT NULL,
    email      VARCHAR(320) NOT NULL,
    role       ENUM('owner','member') NOT NULL,
    invited_by BIGINT       NULL,
    created_at TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id),
    -- One open invite per address per tenant. Accepting deletes the row, so a
    -- later re-invite is allowed; a duplicate while one is pending is a 409.
    UNIQUE KEY tenant_invite_email (tenant_id, email),
    CONSTRAINT tenant_invite_tenant_fk FOREIGN KEY (tenant_id) REFERENCES tenant (id),
    CONSTRAINT tenant_invite_inviter_fk FOREIGN KEY (invited_by) REFERENCES app_user (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;
