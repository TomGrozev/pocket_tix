# ADR-0005: App-entered, role-free scope binding

## Status

Accepted

## Context

ADR-0004 locked the permission vocabulary (5 roles × 4 scope dimensions) but explicitly deferred the scoping mechanism — *how* a user gets bound to the particular orgs/events their role applies to. This ADR resolves that deferral.

The tension: ADR-0003 makes the IdP the sole authority on **roles** (capabilities — *what* you can do). ADR-0004 makes permissions `action × scope`. But the IdP can say "Alice is an Org Manager" and cannot say "Org Manager of org 42," because org 42 is a PocketTix-internal entity id the IdP has no knowledge of. Scope binding — *where* a role applies — necessarily references PocketTix-internal ids, so it must live app-side. This **complements** rather than violates ADR-0003: the IdP answers *what you can do*; the app answers *where you can do it*, given the orgs/events that exist here. The two are separable, and only the app can hold the binding because only the app knows its own entity ids.

Concrete precedent: alf.io (the multi-tenant ticketing system PocketTix's multi-tenancy is modeled on) splits role-source from scope-source. It stores the global role on the user (`authority`, no org column) and scope as a **role-free** join (`j_user_organization(user_id, org_id)` — no role column), intersecting them only at check time in `AccessService`. alf.io explicitly rejected a per-role `(user, role, org)` shape. The transferable lesson: **the join table carries no role.** A user proposed the same semantics via an array-of-strings field on the user (`["org:123", "event:321"]`) — role-free, prefix-discriminated by scope type. This ADR adopts that semantic model and refines the storage shape.

## Considered Options

1. **Per-role `(user_id, role, scope_id)` tuples** — one mixed-type `scope_id` column holding either org-ids or event-ids. Rejected: the mixed-type column is the messiness that motivated reopening the question; the anonymous tuple doesn't read as a domain concept; alf.io explicitly rejected this shape.
2. **Array of scope strings on the User** (`["org:123", "event:321"]`) — semantically right (role-free, prefix-discriminated), but loses foreign-key integrity (deleted orgs leave orphan strings), fights Ecto idiom (string parsing at every `can?` check vs. typed `belongs_to`), and closes the per-binding audit door (a single array field can't carry `granted_by` / `granted_at` per binding).
3. **First-class `Membership{user, org, role}` domain object** (named entity with `Ecto.Enum` role + audit fields) — gains per-(user, org) role variance and per-binding audit, but the per-row role column reintroduces the binding-as-role-management tension and the role-free semantic makes it unnecessary.
4. **Team / Group-as-scope indirection** — users join a Team; the role applies to the team's resources. Overkill: "Team" is not a PocketTix domain noun, and Organisations are already the natural scope.
5. **ReBAC / Zanzibar tuples** (`(user, relation, object)`, SpiceDB / OpenFGA or an embedded Ecto tuple table + resolver) — overkill for a fixed 5-role × 4-scope model that changes rarely; external services are incompatible with the offline-single-app constraint; an embedded variant loses Ecto's compile-time safety.
6. **Role-per-tenant** (`org_manager_42` as a distinct role) — combinatorial explosion; the IdP cannot enumerate internal entity ids (orgs/events are created in-app, after group-mapping config is fixed); cannot express "Manager of any org I'm a member of." Rejected.
7. **IdP-synced scope** (alf.io's `alfioOrganizationAuthorizations` via org external ids, resolved to internal ids on each login) — extends ADR-0003 cleanly to "IdP authoritative on role + scope," but re-imports the IdP-to-internal-id coupling that motivated rejecting IdP-encodes-org options at the start of Q5d; every new org or reassignment becomes an IdP config change.

## Decision

**App-entered, role-free scope binding.**

- **App-entered scope.** The IdP sends only role groups ("Alice is an Org Manager"). A System Admin or Org Manager assigns Alice to specific orgs/events *in the app*. The IdP stays clean of PocketTix entity ids. The binding workflow sits next to existing in-app actions (create event, edit catalog).
- **Role-free per-user-scope semantic model.** All IdP-granted roles apply across the user's entire scope set. A user holding both Org Manager and Payment Manager (per the IdP) is both roles in every org they're scoped to. The trade-off — "Org Manager of A, Payment Manager of B" is inexpressible — is accepted for a small internal system where the edge case is rare.
- **Two role-free join tables.** `user_organizations(user_id, org_id)` and `user_events(user_id, event_id)`, both with **no role column**. Typed `belongs_to` relations; FK integrity; Ecto-idiomatic; per-binding audit fields can be added later if Q7 wants them.
- **Customer carries no binding row.** Customer is self-scoped and the baseline role; a customer instantiates per-order and needs no org/event membership.
- **System Admin carries no binding row.** System Admin is system-scoped and a pure IdP claim; no app-side membership is meaningful (mirrors alf.io stripping admins' org rows).
- **Capability gate guardrail.** The app rejects a binding for a role the user does not hold from the IdP ("Alice isn't an Event Manager per the IdP — grant the group there first"). The binding table never holds inert rows; the IdP remains the capability gate; ADR-0003 holds.

## Consequences

- **+** Cleanly separable authorities: IdP = role authority (ADR-0003), app = scope-binding authority; the two intersect only at `can?` check time (alf.io's `AccessService` pattern).
- **+** No mixed-type scope column; typed relations; FK integrity; Ecto-idiomatic `can?/4` resolver (~10 typed functions rather than a generic tuple resolver or string parser).
- **+** Per-binding audit door stays open — join rows can carry `granted_by` / `granted_at` if Q7 requires assignment audit (likely, per ADR-0003's emergency-grant-audit precedent).
- **+** Minimal schema: only 3 of 5 roles (Org Manager, Payment Manager, Event Manager) carry binding rows; Customer and System Admin need none.
- **−** Loses per-(user, org) role variance. A user holding both Org Manager + Payment Manager (per the IdP) is both roles in every org they're scoped to; "Org Manager of A, Payment Manager of B" is inexpressible. Accepted trade for a small internal system. If separation-of-duties within a single org becomes a concern, it is enforced by an assignment-time policy guardrail (a check, not a schema constraint) — and a per-role tuple table would not prevent the same conflict either.
- **−** Introduces a "manage scope assignments" action: System Admin assigns any; Org Manager assigns Event Managers within their org(s) only. This is a new Q6 permission-matrix item, and scope-assignment changes are likely audited (Q7). It is *assignment* management, not *role* management, so ADR-0003's "no local role management" holds.
- **−** Chunk A owns the scope-binding schema, but Org/Event entity CRUD belongs to chunks B/C/D — a coordination seam (already noted in ADR-0004); the join tables reference entity ids that A's migrations must not own the creation of.


## Reframe note (Blank posture)

The role-free scope-binding *pattern* (role-free join tables + capability-gate guardrail) is a generic mechanism provided by **`Blank.Authorization`**. This ADR records PocketTix's *instantiation* of that pattern: the two concrete tables `user_organizations(user_id, org_id)` and `user_events(user_id, event_id)`, and the rule that Customer and System Admin rows carry no binding rows.
