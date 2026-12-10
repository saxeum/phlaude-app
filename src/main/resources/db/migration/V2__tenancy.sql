-- Tenancy: one shared schema, a tenant_id on every tenant-owned row (#68).
-- MySQL has no row-level security, so isolation is the application predicate
-- plus tests; this migration only makes the shape possible and moves the
-- existing single-tenant data into a legacy tenant.

-- The partition. The name is a label; there is no slug until a tenant URL exists.
CREATE TABLE tenant (
    id         BIGINT       NOT NULL AUTO_INCREMENT,
    name       VARCHAR(255) NOT NULL,
    created_at TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- An identity, keyed by Google's stable `sub` claim. Email can change, so it is
-- not the key; oidc_subject is.
CREATE TABLE app_user (
    id            BIGINT       NOT NULL AUTO_INCREMENT,
    oidc_subject  VARCHAR(255) NOT NULL,
    email         VARCHAR(320) NOT NULL,
    display_name  VARCHAR(255),
    created_at    TIMESTAMP    NOT NULL DEFAULT CURRENT_TIMESTAMP,
    last_seen_at  TIMESTAMP    NULL,
    PRIMARY KEY (id),
    UNIQUE KEY app_user_oidc_subject (oidc_subject)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- Membership of a user in a tenant. The primary key is (tenant_id, user_id) —
-- a user belongs to a tenant once — and (user_id, tenant_id) serves the "list my
-- tenants" read.
CREATE TABLE tenant_member (
    tenant_id  BIGINT      NOT NULL,
    user_id    BIGINT      NOT NULL,
    role       ENUM('owner','member') NOT NULL,
    created_at TIMESTAMP   NOT NULL DEFAULT CURRENT_TIMESTAMP,
    PRIMARY KEY (tenant_id, user_id),
    KEY tenant_member_user (user_id, tenant_id),
    CONSTRAINT tenant_member_tenant_fk FOREIGN KEY (tenant_id) REFERENCES tenant (id),
    CONSTRAINT tenant_member_user_fk FOREIGN KEY (user_id) REFERENCES app_user (id)
) ENGINE = InnoDB DEFAULT CHARSET = utf8mb4;

-- The existing rows are single-tenant. They move to a legacy tenant (id=1) whose
-- owner is set at first sign-in via LEGACY_TENANT_OWNER_EMAIL; the migration
-- cannot invent one. If the rows are disposable, drop tenant 1 instead.
INSERT INTO tenant (id, name) VALUES (1, 'Legacy');

-- Add the column nullable, backfill, then tighten — the order that works on a
-- populated table.
ALTER TABLE customer ADD COLUMN tenant_id BIGINT NULL;
UPDATE customer SET tenant_id = 1 WHERE tenant_id IS NULL;
ALTER TABLE customer MODIFY COLUMN tenant_id BIGINT NOT NULL;
ALTER TABLE customer
    ADD CONSTRAINT customer_tenant_fk FOREIGN KEY (tenant_id) REFERENCES tenant (id),
    ADD KEY customer_tenant (tenant_id, id);
