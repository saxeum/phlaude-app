# Plan: multi-tenancy

Status: **built.** Milestones 1-3 shipped (V1-V3 migrations, tenant-scoped
customers, invites, the tenant switcher); Milestone 4 (#80) is open. This started
as a plan and is kept as the record of the shape and the decisions; the code is
the source of truth for behaviour.

The problem it set out to solve: originally there was one global customer list.
`CustomerService` selected every row in `customer`, and
`CustomerController` never asked who was calling. The Google sign-in
(#48–#55) gives an authenticated email, but that email only gates access — it
does not partition anything.

A **tenant** is the partition. One tenant owns a set of customers and a set of
members. A signed-in user sees only the tenants they belong to, and every
customer query is scoped to the tenant active in their session.

## Non-goals

- Per-tenant databases or schemas. One MySQL database, one schema, one
  `tenant_id` column.
- Custom domains per tenant, tenant-specific SSO, per-tenant encryption keys,
  per-tenant restore, billing or metering. Those are later products; nothing
  here forecloses them.
- A second auth system. Google OIDC remains the only identity source.
- Client-supplied tenant IDs on customer requests. The active tenant comes from
  the server-side session.

## Model

Shared database, shared schema, `tenant_id` on every tenant-owned row.

```
tenant          1 --- n tenant_member n --- 1 app_user
  |                                           
  +--- n customer                             
  +--- n tenant_invite (email, role)           
```

- `tenant(id, name, created_at)`. The name is a label; there is no slug until a
  tenant URL exists.
- `app_user(id, oidc_subject, email, display_name, created_at, last_seen_at)`.
  `oidc_subject` is Google's stable `sub` claim; email can change.
- `tenant_member(tenant_id, user_id, role, created_at)` with
  `PRIMARY KEY (tenant_id, user_id)`, `role IN ('owner','member')`, and an index
  on `(user_id, tenant_id)` for the tenant list.
- `tenant_invite(id, tenant_id, email, role, invited_by, created_at)`. An invite
  is a pre-authorisation by verified email; accepting it creates the membership
  and deletes the row. No token and no mail service (Milestone 3).
- `customer.tenant_id`, `NOT NULL`, foreign key to `tenant`, index
  `(tenant_id, id)`. The customer `id` stays globally unique; a row from another
  tenant answers `404`, not `403`, so existence does not leak.

Why shared schema: migrations are one path, connections are one pool, and the
data fits one RDS instance. Schema-per-tenant or database-per-tenant would add
migration fan-out and connection routing for a scale this app does not have.
MySQL has no row-level security, so application-level predicates plus tests are
the isolation mechanism.

## Request flow

1. Google OIDC verifies the id_token (`AllowlistOidcUserService` today).
2. `TenantProvisioning.onLogin(user)`:
   - upsert `app_user` by `oidc_subject`;
   - accept pending invites matching the verified email (Milestone 3);
   - require a membership. Tenants are not self-created: a membership comes from
     an invite or from the operator seeding the tenant (see *Onboarding* below).
     A verified email with neither is denied. Membership is the only gate.
3. `AuthenticationSuccessHandler` sets `ACTIVE_TENANT` in `HttpSession` to the
   first membership's id (or the legacy tenant for the configured legacy owner).
   Store the id, not the tenant record: a rename or role change must not be
   stale in the session.
4. Every customer request calls `TenantAccess.requireActive(user)`. It validates
   the session tenant against `tenant_member` on every request; a revoked
   membership is refused, not trusted from the session.
5. The ID is passed explicitly to `CustomerService`; no customer method exists
   without it.
6. Switching tenant is `PUT /session/tenant` with `{tenantId}`: validate
   membership, replace the session attribute, return `204`. The next `/customers`
   read is the new tenant's list.

Why session rather than a tenant path or header: the app is already a BFF with
server-side sessions and CSRF; adding `tenant_id` to the URL would change every
customer route, the OpenAPI spec, the edge behaviours and the SPA. The cost is a
known multi-tab limitation: switching tenant in one tab switches it for the
next request in every tab. That is safe (the session is the authority) and
acceptable until shareable tenant URLs exist; the data model already supports
moving the tenant into the path later.

## Schema and migration

`schema.sql` is not a migration: it only uses `CREATE TABLE IF NOT EXISTS`, so it
cannot add `tenant_id` or backfill rows. This is the point to introduce Flyway,
the migration tool the schema comment already anticipated.

- Add `flyway-core` and `flyway-mysql`; remove `spring.sql.init.mode=always` and
  turn `src/main/resources/schema.sql` into `db/migration/V1__baseline.sql`
  (the current `customer` and `SPRING_SESSION*` DDL).
- Set `spring.flyway.baseline-on-migrate=true`, `baseline-version=1`. An existing
  database with tables but no history is baselined at V1; a fresh database runs
  V1 and V2.
- `V2__tenancy.sql` (Milestone 2):
  1. create `tenant`, `app_user`, `tenant_member`;
  2. insert the legacy tenant (`id=1`, name `Legacy`);
  3. add `customer.tenant_id` nullable, set every existing row to 1;
  4. make it `NOT NULL`, add the FK and the `(tenant_id, id)` index.
- `V3__tenant_invites.sql` (Milestone 3): add `tenant_invite` with
  `UNIQUE (tenant_id, email)`; accepting an invite inserts the membership and
  deletes the invite row. No invite table exists before an invite can be sent.

**Rollout:** this is the one change that earns a short maintenance window. Set
the service's desired count to zero, wait for no running tasks, deploy the
migration and the tenant-aware build, then let the deploy job's normal
`desired_count` restore the two tasks. A rolling deploy would leave old tasks
running without a tenant predicate while new tasks filter by tenant; that is a
cross-tenant read window, not an acceptable one. A zero-downtime
expand/contract is possible (V2 nullable, deploy, a later migration sets
`NOT NULL`) but it only removes the downtime, not the mixed-read window.

**Legacy owner:** the migration cannot invent one. If the existing customers
matter, set `LEGACY_TENANT_OWNER_EMAIL` for the first sign-in and have
provisioning attach that verified address to tenant 1 as `owner`; remove the
setting once the membership exists. If the rows are disposable, drop tenant 1
instead. This is an open decision below, not a silently chosen default.

## Onboarding

Tenants are not self-created. A membership is the only gate, and it arrives one
of two ways:

- **An invite** from a tenant admin (Milestone 3); or
- **The operator seeding the tenant** — `insert tenant` plus the first
  membership or invite — by hand at the MySQL prompt, behind one
  `TenantService.create(name, adminEmails)` method, so the tenant and its first
  owner are created together and no tenant is ever ownerless. The operator path
  is the current role: whoever holds prod DB write, the same person who applies
  the migration.

The seed is the shared substrate: a guarded admin API is the same insert with a
check in front. Decision recorded in `docs/who-creates-a-tenant.pdf`. A
non-public admin app to wrap it is parked as a backlog task (#84); it is not part
of Milestones 1-4.

## Server changes

New package `com.phlaude.tenancy`:

| Piece | Responsibility |
| --- | --- |
| `TenantProvisioning` | upsert user, accept invites, require a membership, attach legacy owner |
| `TenantService` | create a tenant with its first admin(s) — the operator seed and the future admin API |
| `TenantAccess` | active tenant from session, membership check, switch, summary |
| `TenantController` | members and invites under `/tenants/{id}` (Milestone 3) |
| `SessionController` | `PUT /session/tenant` |
| `TenantRef` / `MeResponse` | small records used by the controllers and `/me` |

Existing files that change:

- `CustomerService`: every SQL statement takes `long tenantId`; `create` inserts
  it, `list/get/update/delete` filter on it. No method without a tenant.
- `CustomerController`: resolves `TenantAccess.requireActive(user)` once per
  request and passes the id down. The public API shape does not change.
- `MeController`: returns `{email, name, activeTenant:{id,name,role},
  tenants:[{id,name,role}]}` instead of the current email/name map.
- `AllowlistOidcUserService`: the allowlist stops being the only gate. An
  invited or seeded member is admitted without being in `ALLOWED_EMAILS`; a
  verified email with no membership is denied. Move the check to provisioning so
  membership wins over the global list. With onboarding explicit, `ALLOWED_EMAILS`
  narrows to the addresses permitted to hold *any* membership at all (a coarse
  outer gate); it no longer mints personal tenants.
- `SecurityConfig`: register the success handler that provisions and selects the
  first tenant; keep `/tenants/**` and `/session/**` authenticated and CSRF
  protected. `/me`, `/customers` and the auth paths keep their current rules.
- `SessionConfig`: update the comment that points at `schema.sql`; sessions stay
  in MySQL and the active tenant is just another session attribute.

`GET /customers` remains unchanged in shape and path. A tenant is implicit in
the session, not a query parameter or a body field.

## API additions

Milestone 2 (seeded tenant):

| Method | Path | Result |
| --- | --- | --- |
| `GET` | `/me` | user, active tenant, tenants |

Milestone 3 (team management; owner only, except `GET /tenants/{id}/members`,
which any member may read):

| Method | Path | Result |
| --- | --- | --- |
| `PUT` | `/session/tenant` | `{tenantId}`; `204`, or `403` if not a member |
| `GET` | `/tenants/{id}/members` | members and roles |
| `POST` | `/tenants/{id}/invites` | `{email, role}`; `409` if already a member or invited |
| `GET` | `/tenants/{id}/invites` | pending invites |
| `DELETE` | `/tenants/{id}/invites/{inviteId}` | revoke |
| `DELETE` | `/tenants/{id}/members/{userId}` | remove, refusing the last owner |

Add the tenant schemas and paths to `src/main/resources/openapi/customers.yaml`
under a `tenants` tag, so the generated `TenantsApi` follows the same
spec-first pattern as `CustomersApi`. The session endpoints stay handwritten:
they are about the BFF session, not a tenant resource.

Status codes: `401` not signed in; `403` switching to a tenant you do not belong
to or an owner action as a member; `404` a customer or invite in another tenant;
`409` duplicate invitation or last-owner removal.

## Front end

- `api.me()` returns the new shape; `App` stores the active tenant and the
  tenant list with the user.
- Header: show the active tenant name; show a `<select>` only when the user has
  more than one tenant. Changing it calls `api.switchTenant(id)`, then
  `refresh()`.
- The signed-out and first-login paths stay as they are. A user is admitted only
  with an invite or a seeded membership; a tenant exists before the first admin
  signs in, so the UI has a tenant immediately. A user with no membership is
  denied at login, not handed a tenant.
- Milestone 3 adds a small team panel (members, pending invites, invite email)
  visible to owners. No router and no new page: it is a panel, like the customer
  form.
- Tests: `me()` shape, switcher hidden with one tenant, switch calls the endpoint
  and reloads, invite form only for owners.

## Edge and Terraform

No new AWS resources. The shared RDS instance stays as it is; all tenants share
its backups, storage and encryption, which means a restore is whole-database,
not per-tenant. That limitation is stated in the plan and revisited if customers
need per-tenant restore.

The only Terraform change is `terraform/edge.tf`: add `/tenants/*` and
`/session/*` to `local.alb_paths` so those paths reach Spring instead of S3.
Extend the `test/web.bats` control-plane assertion that the auth paths target
the ALB to cover them. `/me`, `/logout`, `/oauth2/*` and `/login/*` are already
routed.

## Tests that can fail

- **Migration:** a fresh database runs V1 then V2; an existing single-tenant
  database baselines at V1, runs V2, and every old customer lands in tenant 1.
- **Isolation:** two users, two tenants; each list contains only its own rows;
  `GET`/`PUT`/`DELETE` of the other tenant's id is `404`; switching tenant
  changes the visible list.
- **Authorization:** switching to a tenant the user is not a member of is `403`;
  an owner-only endpoint as a member is `403`; a revoked member is refused on
  the next request even if the session still names the tenant.
- **Provisioning:** a seeded tenant + first owner is reachable at first sign-in;
  a login with no invite and no membership is denied (no tenant is minted); an
  invited email gets membership; a second login creates no duplicate; the last
  owner cannot be removed.
- **Session/CSRF:** switch and invite writes without the XSRF token are `403`;
  the active tenant survives the two ECS tasks because it is in MySQL.
- **Front end:** switcher and invite visibility; `me()` shape.
- **Edge:** `/tenants/*` and `/session/*` target the ALB.

Existing `CustomerApiTest` calls `user("email")` and has no tenant. It will need
an OIDC principal with a `sub` and a membership fixture before the suites mean
anything; that is part of Milestone 2, not an afterthought.

## Security notes

| Risk | Control |
| --- | --- |
| Cross-tenant IDOR | every customer query has `tenant_id`; other tenant's id is `404` |
| Tenant enumeration | `/me` and `/tenants` list only the caller's memberships |
| Client-chosen tenant | no tenant id in customer requests; active comes from the session |
| CSRF on switch/invite | existing `CookieCsrfTokenRepository` and `X-XSRF-TOKEN` |
| Invite abuse | owner-only, verified Google email, no bearer token in a URL |
| Onboarding privilege | tenant creation is a DB-write (operator) action, not an app one; the future admin API (backlog #84) must not be publicly reachable |
| Last-owner lockout | refuse removing or demoting the last owner |
| Open signup | no self-service signup: a membership comes only from an invite or an operator seed; `ALLOWED_EMAILS` is a coarse outer gate over who may hold one |
| Noisy tenant | shared pool and database; per-tenant quotas are not in this cut |
| Restore/delete | whole-database restore; per-tenant export/delete is later |

## Milestones

1. **Migration scaffold.** Add Flyway, V1 baseline, `baseline-on-migrate`;
   remove `schema.sql` and `spring.sql.init`. No behaviour change.
2. **Isolation.** V2 schema, provisioning, active tenant in session, tenant
   predicates in `CustomerService`, `/me` shape, tests. Deploy in a maintenance
   window. This is the security boundary; no team UI yet.
3. **Team tenants.** Invites by verified email, owner/member roles, member and
   invite management, tenant switcher, edge paths for `/tenants/*` and
   `/session/*`. This is what makes it multi-tenant for a team rather than one
   silo per user. Onboarding is the operator seed (`TenantService.create`) plus
   these invites; a non-public admin app to wrap the seed is parked as a backlog
   task (#84), not part of this milestone.
4. **Operations.** Per-tenant export/delete, quotas, audit and restore. Not
   required to call the feature multi-tenant; revisit when a tenant asks.

Milestones 1–2 are the minimum that isolates data. Milestone 3 is the minimum
for shared tenants; if the first release must support a team, it is part of the
feature, not a follow-up.

## Size

Rough new code: ~150 lines of migration SQL; ~400–500 lines of Java for
provisioning, tenant access, controllers and the customer-scoping changes;
~300–400 lines of tests; ~120 lines in the web app; two extra paths in
`terraform/edge.tf`.

The subtraction available is to stop after Milestone 2: isolation with a single
seeded tenant, no invites, no team panel, no tenant switcher. That removes most
of Milestone 3's code, but it also removes shared tenancy, leaving one silo per
tenant.

## Open questions

1. ~~Shared team tenants in the first release, or one personal tenant per user?~~
   **Resolved:** no self-service signup. A tenant is seeded by the operator and
   its first admin nominated at creation; members join by invite. Shared tenants
   are the model from the start.
2. ~~Signup open, allowlisted, or invite-only?~~ **Resolved:** invite-only.
   `ALLOWED_EMAILS` narrows to a coarse outer gate over who may hold a
   membership; it no longer mints tenants. Tenant creation is an operator action
   (`docs/who-creates-a-tenant.pdf`).
3. ~~Who owns the existing customers, and is that data disposable or must it
   move to the `Legacy` tenant with a named owner?~~ **Resolved:** the rows moved
   to the `Legacy` tenant (id=1) and it now has owners. `LEGACY_TENANT_OWNER_EMAIL`
   claimed it at first sign-in and is cleared in the deployed environment (#74);
   it remains the bootstrap path for a *fresh* environment's first sign-in.
4. Are `owner` and `member` the only roles, or is a read-only role needed now?
   No role is added without an action that needs it.
5. Is whole-database restore acceptable, or does a tenant need an independent
   export/restore? If the latter, the shared-schema choice needs revisiting.
