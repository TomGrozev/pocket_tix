# ADR-0003: Authorization, scope binding, and permission matrix

## Status

Accepted

## Context

ADR-0001 established auth and identity. ADR-0002 established roles. This ADR decides how permissions are checked, scoped, and bound — the brief's centerpiece ("the core").

PocketTix is multi-tenant (multiple Organisations). Flat, role-only permissions (`can?(user, :action)`) cannot express "Org Manager of org 42 but not org 17" — a role alone doesn't say which orgs/events it applies to. Permissions must range over **action × scope**.

Blank (as built) provides: `Blank.Authorization.can?/3` (wrapper — `:system_admin` short-circuits to `true`, else delegates to configured `policy_module`); `Blank.Authorization.Policy` behaviour (`policy/3` callback); `Blank.Authorization.DefaultPolicy` (closed-by-default — `false` for all non-`:system_admin`); `Blank.Scope` struct (`resource_type`, `resource_id`, `extra`); `use Blank.Authorization, :resource_type` macro (imports `can?/3`); `Blank.Plugs.Authorize` plug for controllers; `on_mount(:authorize, ...)` LiveView hook. Blank does NOT ship a generic scope-binding join mechanism (the `Blank.Scope` struct is a data carrier; consumers construct it) nor the binding-write role-guard (only atom-validation is in Blank, because scope-binding tables are consumer-owned).

## Decision

1. **`can?(user, action, scope)` — 3-arg, dispatched via `Blank.Authorization` to `PocketTix.Policy`.** Blank's wrapper short-circuits `:system_admin` to `true`. All other roles dispatch to `PocketTix.Policy.policy/3` (the configured `:policy_module`). `action` is a bare atom. `scope` is a `Blank.Scope` struct. The wrapper-vs-policy split (`can?` ≠ `policy`) closes the footgun of bypassing the `:system_admin` short-circuit.

2. **4 scope dimensions.** `system` (all orgs/events), `org` (one+ orgs), `event` (one+ events within an org), `self` (user's own resources). Encoded in `Blank.Scope{resource_type: ..., resource_id: ..., extra: %{bound_org_ids: [...], bound_event_ids: [...]}}`.

3. **5 roles.** System Admin (system), Org Manager (org), Payment Manager (org, payment actions only), Event Manager (event), Customer (self). Customer = PocketTix's domain label for `:member`.

4. **16-action coarse permission matrix (locked).** Finer actions deferred to owning chunks via a protocol (chunks B/C/D declare their action vocabulary; A maps them onto the role×scope framework).

| Action | Customer | Event Mgr | Payment Mgr | Org Mgr | System Admin |
|---|---|---|---|---|---|
| `browse_catalog` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `place_order` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `view_own_orders` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `cancel_own_order` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `manage_events` | — | ✓ event | — | ✓ org | ✓ system |
| `manage_merch` | — | ✓ event | — | ✓ org | ✓ system |
| `sell` | — | ✓ event | — | ✓ org | ✓ system |
| `void_order` | — | ✓ event | — | ✓ org | ✓ system |
| `confirm_payment` | — | — | ✓ org | — | ✓ system |
| `refund_order` | — | — | ✓ org | — | ✓ system |
| `view_reports` | — | ✓ event | ✓ org | ✓ org | ✓ system |
| `manage_orgs` | — | — | — | — | ✓ system |
| `assign_event_manager` | — | — | — | ✓ org | ✓ system |
| `assign_org_manager` | — | — | — | — | ✓ system |
| `assign_payment_manager` | — | — | — | — | ✓ system |
| `review_audit` | — | — | — | — | ✓ system |

A ✓ means the role grants that action at the noted scope. "self" cells on operator rows are additive Customer inheritance. A — means the role cannot do that action at all.

5. **Additive role composition.** Every operator role adds to Customer. Operators inherit Customer's self-scope actions (browse catalog, place own orders, view own orders, cancel own pending order).

6. **Separation-of-duties (money-flow boundary).** Roles that can create/cancel orders (`sell`, `void_order`) cannot move money (`confirm_payment`, `refund_order`), and vice versa. Org Manager and Event Manager: sell + void, not confirm/refund. Payment Manager: confirm + refund, not sell or catalog. No role touches both catalog (`manage_events`, `manage_merch`) and money (`confirm_payment`, `refund_order`). System Admin = break-glass "everything" (recreates the SoD conflict in one person; accepted for a small internal system with few operators).

7. **App-entered, role-free scope binding.** Two PocketTix-owned join tables: `user_organizations(user_id, org_id)` and `user_events(user_id, event_id)`, both with NO role column. The IdP sends only role groups ("Alice is an Org Manager"); a System Admin or Org Manager assigns Alice to specific orgs/events in the app. The IdP stays clean of PocketTix entity ids. Customer and System Admin carry no binding rows. All IdP-granted roles apply across the user's entire scope set (role-free per-user-scope semantic — a user holding both Org Manager and Payment Manager is both roles in every org they're scoped to; "Org Manager of A, Payment Manager of B" is inexpressible, accepted for a small internal system).

8. **Capability-gate split.** Atom-validation (role strings must be ⊆ built-ins + registered atoms) is enforced by Blank's `Blank.Types.Role` at cast time and `validate_roles/1` on every write path. The binding-write role-guard ("reject a binding for a role the user doesn't hold from the IdP") is a PocketTix-side check in the assignment actions — it cannot be in Blank because the scope-binding tables are PocketTix-owned.

9. **`PocketTixWeb.Plugs.LoadScope` (PocketTix-owned).** A plug wired after `Blank.Plugs.Auth.fetch_current_user` reads `user_organizations` and `user_events` per request and assembles `conn.assigns[:current_scope] = %Blank.Scope{resource_type: ..., extra: %{bound_org_ids: [...], bound_event_ids: [...]}}`. Other chunks receive `current_scope` and pass `user, action, scope` to `Blank.Authorization.can?/3`.

### Deferral protocol (for finer actions)

Finer-grained actions (`create_event` vs `edit_event` vs `delete_event`, `set_pricing`, `manage_ticket_types`, etc.) are added by the chunk that owns the entity, mapped onto the role×scope framework, when that chunk surfaces the need:

1. The owning chunk (B for events, C for merch, D for orders) declares its fine-grained action vocabulary.
2. Chunk A maps each new action onto the existing role×scope framework (which roles, at which scope).
3. The matrix grows; the framework (roles, scopes, SoD lines, composition) does not restructure.
4. **Guardrail**: any finer action that crosses the money-flow boundary maps to Payment Manager; the framework absorbs it without restructuring.

## Alternatives considered

- **Flat roles, no scoping** — rejected; cannot express multi-org boundaries; "manager" with no org qualifier grants across all orgs, violating tenancy isolation.
- **Per-role `(user_id, role, scope_id)` tuples** — one mixed-type `scope_id` column holding either org-ids or event-ids. Rejected: the mixed-type column is the messiness that motivated reopening the question; alf.io explicitly rejected this shape.
- **Array of scope strings on the User** (`["org:123", "event:321"]`) — role-free, prefix-discriminated, but loses FK integrity, fights Ecto idiom, closes the per-binding audit door.
- **First-class `Membership{user, org, role}` domain object** — gains per-(user, org) role variance but reintroduces binding-as-role-management tension; the role-free semantic makes it unnecessary.
- **IdP-synced scope** (alf.io's external-id approach) — extends ADR-0002 to "IdP authoritative on role + scope," but re-imports IdP-to-internal-id coupling; every new org or reassignment becomes an IdP config change.
- **Lock full fine-grained matrix now** — pre-declares chunks B/C/D's action surfaces, violating seams; high rework risk. Rejected.
- **Lock nothing now** — loses the SoD lines chunk A owns; the brief's "enumerate every action" mandate unmet. Rejected. Hybrid (lock coarse skeleton + defer finer via protocol) chosen.

## Consequences

- **+** Multi-tenancy boundary is first-class in the authz model; org/event isolation enforceable at the permission check.
- **+** Void/refund split aligns the money-flow boundary with the role boundary; SoD holds for non-overlapping operator roles.
- **+** Cleanly separable authorities: IdP = role authority (ADR-0002), app = scope-binding authority; the two intersect only at `can?` check time.
- **+** The matrix is a living document with a locked spine; new actions extend without restructuring.
- **+** Additive composition means operators are also customers; no odd "operator who can't buy a ticket" constraint.
- **−** 3-arg `can?` at every call site in every chunk; simpler flat checks are gone.
- **−** No per-(user, org) role variance: a user holding both Org Manager + Payment Manager is both in every org. Accepted for a small internal system.
- **−** The binding-write role-guard is PocketTix-side, not Blank-side — it's a check in the assignment actions, not a framework guarantee.
- **−** The matrix is incomplete at this stage; finer actions are TBD by owning chunks (coordination overhead).
- **−** Introduces a "manage scope assignments" action (System Admin assigns any; Org Manager assigns Event Managers within their org(s)). This is assignment management, not role management, so ADR-0002's "no local role management" holds.
