# ADR-0008: PocketTix assumes Blank unifies identity and supplies generic authz/audit/bootstrap mechanisms; Blank exposes built-in :system_admin and :member roles plus a role-registration mechanism for app-specific roles

## Status

Accepted

## Context

Q7e (chunk A audit wiring) exposed that `blank_audit_logs`'s dual actor-FK (`admin_id`→blank_admins + `user_id`→configurable user table) traces directly to Blank's identity bifurcation (email/password `Admin` vs other-identity `User`). PocketTix already unified identity on its own side at ADR-0002 (one `User` keyed by `(provider, sub)`, OIDC-only authn) — carrying the bifurcation forward into Blank perpetuates exactly the mismatch chunk A dissolved. The user (who owns Blank) confirmed unification is the right move and that Blank should support both local (email/password) and external (OIDC) login sources.

The same seam question surfaced for roles: Blank unifies identity and supports both login modes, but PocketTix's role vocabulary (5 roles from Q5c) and action×scope matrix (Q6, ADR-0006) are app-specific. Blank must not bake in "Payment Manager"; but `:system_admin` (break-glass everything role) and a default-no-special-permissions role are generic to any consuming app. So Blank supplies two built-in role atoms plus a registration mechanism, and PocketTix registers 3 app-specific role atoms. The `customer` role, which Q5c identified as the no-operator-claim OIDC login default (C2, ADR-0003), is realized as PocketTix's domain-label for Blank's built-in default role — not a separately-registered atom.

## Decision

PocketTix carries forward the working assumption that Blank unifies identity, and establishes a clean seam: Blank supplies generic mechanisms plus built-in roles; PocketTix supplies domain vocabulary, values, and policy via the registration mechanism.

Blank (generic):
- Unified identity model: collapse `Admin` + configurable `user_table` into one OIDC-configurable user; `Blank.Plugs.Auth` made identity-source-pluggable (OIDC and local logins both populate the unified user).
- Two built-in role atoms: `:system_admin` (break-glass, "everything" role — also drives the emergency bootstrap per ADR-0003) and `:member` (the default no-special-permissions role populated on any login whose claims/map don't yield a higher role).
- Role-registration mechanism: a hook for consuming apps to declare their custom role atoms (e.g. `Blank.Authorization.register_roles/1` at boot, or a config list `roles: [...]` parsed at startup). Defined atoms become valid `User.roles` values alongside the built-ins.
- Claim-reader plumbing: read a configurable group-like claim from any identity source, populate `User.roles` per login. Per login, claims OVERWRITE the user's role set (IdP authoritative, ADR-0003); blank/missing group list → user gets `:member` only (Q5a C2 default).
- Mapping-table resolver mechanism: parse env-var-formatted `"key=value"` mappings as IdP-vocab→app-vocab translation.
- `Authorization.can?(user, action, scope)` dispatch stub that delegates to a configured `:policy_module`.
- Role-free scope-binding join pattern as a reusable mechanism.
- Emergency bootstrap machinery: per-login conditional grant when zero users hold `:system_admin` AND logging-in identity matches env-var-specified emergency identity; self-healing once claims land at anyone. Emits a Blank built-in audit event (lean: `accounts.bootstrap_grant`). No role-atom parameter required from consuming apps (uses built-in `:system_admin`).
- Capability-gate guardrail: any role string on `User.roles` must be ⊆ `{:system_admin, :member} ∪ {app-registered atoms}`. A stray IdP group cannot invent a role.

PocketTix (domain):
- Registers 3 role atoms via Blank's mechanism: `:org_manager`, `:payment_manager`, `:event_manager`. (`:customer` is NOT registered — it's PocketTix's domain-label for Blank's built-in `:member` role.)
- The mapping-table values (`POCKETTIX_GROUP_ROLE_MAP="floor-team=org_manager,..."` content). No `=customer` mapping line: logins whose groups yield no operator mapping roll up to Blank's default `:member`, appearing as Customer in PocketTix parlance. This realizes Q5a's C2 friendliness — no IdP config burden to make customers; they're the implicit baseline.
- The action×scope matrix impl via `PocketTix.Policy.can?/3` callback Blank dispatches to. PocketTix.Policy defines clauses for `:system_admin`, `:member` (labelled "Customer" in UI/domain), and the 3 registered atoms. The Q6 matrix's Customer row (self-scope: browse_catalog, place_order, view_own_orders, cancel_own_order) is the `:member` clause; additive composition (ADR-0006) means operator roles add to `:member` rather than replacing it.
- The concrete scope-binding tables (`user_organizations`, `user_events`) — PocketTix owns Org/Event entities (chunks B/C seams). Customer and System Admin carry no binding rows (per ADR-0005); `:member` users instantiate per-order (self-scope).
- The admin-set env-var content for emergency bootstrap (the emergency `(provider, sub)` identity). No role atom, no audit-string override.

This seam is identical to those already established for audit `app.*` action strings (ADR-0007) and scope-binding joins (ADR-0005): Blank supplies the mechanism, PocketTix supplies the substantive vocabulary and values.

## Considered alternatives

- F1 (deferred-FK) — configure Blank's `:user_table`→PocketTix.users, accept dual-FK, admin_id always nil. Rejected because it preserves the bifurcation the unification decision discards. Cleaner once unified.
- F2 — contribute a separate `actor_user_id` audit FK. Subsumed by unification (one `user_id` FK suffices).
- F3 — use `admin_id` for operators and `user_id` for subjects. Category error in PocketTix's unified model (operators ARE users); rejected.
- Option (i) for Customer — register `:customer` as a 4th PocketTix-specific atom with no-claim fallback a separate mechanism. Rejected: leaves the no-claim default role entirely Blank-handled (recognized at Q5a as the friendlier C2 path); the `customer` semantic is a domain label on a generic concept (logged-in-member), not a separate role kind.
- Baking PocketTix atoms into Blank directly. Rejected: violates the seam (Blank generic, PocketTix vocab). Blank shipping `:payment_manager` makes it non-reusable.

## Consequences

- + PocketTix's surface shrinks to pure domain policy + config; no authn/authz/bootstrap plumbing reinvented locally.
- + Consistent with prior seams (audit `app.*`, scope-binding joins).
- + Blank becomes reusable across other consuming apps.
- + Emergency bootstrap works out-of-the-box with zero PocketTix role glue (just env-var identity).
- + C2 friendliness realized cleanly (no `=customer` mapping line needed; :member is Q5a's default role, PocketTix.Policy maps it to C2 self-scope with no app-specific registration ceremony).
- + Capability-gate guardrail extended to atom-validation (no stray IdP groups inventing roles).
- − Requires Blank architecture work (identity unification, Authorization framework, audit schema contributions, emergency bootstrap migration, role-registration mechanism, built-in role atoms) before these PocketTix features land. Phased: audit snapshot columns (Phase 2 per ADR-0007); Authorization framework + unified identity + bootstrap machinery + role-registration (Phase 3, grilled in the Blank grilling session).
- − Chunk A's audit (Q7e) dual-FK fork dissolves under the assumption: one `actor_id`/`user_id` FK typed at the unified user table. If Blank unification deviates from these assumptions (e.g. retains dual-identity), ADR-0007 and Q7e revisit.
- − A local-auth role source (for users authenticating via Blank's local email/password) is a Blank-design question, not yet decided. PocketTix is OIDC-only authn (per ADR-0003) so not burdened; flagged to the Blank grilling session and the chunk-A-closing handoff doc.
- − The `app.emergency_manager_grant` audit action string migrates to a Blank built-in (`accounts.bootstrap_grant`); tracked in the chunk-A-closing handoff doc.

## Carry-forward

Blank unification session grills the migrated items; chunk-A-closing handoff document (`/workspace/docs/grill-handoffs/blank-changes-from-grill-a.md`) lists every Blank change required to support PocketTix chunk A's decisions.

## Reframe note (Q4.1 + Q4.2 session lifetime & logout)

Confirmed during chunk A grilling. Session lifetime and logout policy enforcement are generic web-app mechanisms that belong on the Blank side of the seam (alongside `Blank.Plugs.Auth`, the unified-token table, identity-source-pluggable entry, and emergency bootstrap already listed in this ADR's Decision). PocketTix supplies values and UX policy; Blank supplies the mechanism.

Lifetime: long-lived absolute cap (30d placeholder) + idle-only inactivity timeout (4h placeholder), enforced server-side via the existing token table in `Blank.Plugs.Auth.fetch_current_*/2` on each request. The absolute cap bounds zombie sessions across long-dormant staff; the idle timeout protects against abandoned-but-not-logged-out machines on the internal network (no kiosk lock-screen, no SSO SLO reachability). No remember-me checkbox — operators are a handful of trusted internal staff, and the idle timeout is the unattended-station control.

Logout: RP-side session clear only (L1) — zero out the session and delete the server-side token row; do NOT redirect to the IdP's `end_session_endpoint`. Rationale: single-IdP internal-network context; matches `ueberauth`'s natural shape; the idle-timeout + absolute cap from Q4.1 are the actual safeguards against rebound-in-without-password on abandoned machines, so we keep the safeguard at the session axis rather than the SSO axis. `UeberauthOidcc.initiate_logout_url` stays available on the call path if a future deploy wants RP-initiated IdP logout (L2/L3) — no decision here forecloses that.

Implementation note: configurable lifetime + last-activity tracking + expiry plug checks are new Phase-2/3 Blank work (Blank v0.1.0's authn surface reads minimal; lifetime knobs are unlikely to already exist). `log_out/1` already ships RP-side clear; L1 adds no IdP coupling. Configuration shape: `config :blank, auth: [absolute_session_lifetime: {30, :days}, idle_timeout: {4, :hours}]` (or equivalent) — PocketTix sets the values, Blank reads them.

## Reframe note (Q-Blank-4 — scope binding loader ownership)

Per Q-Blank-4 outcome (option (a), locked in chunk A grilling): the `bound_org_ids` and `bound_event_ids` fields of `current_scope` are populated per request by a **PocketTix-owned plug** (`PocketTixWeb.Plugs.LoadScope`) that reads the `user_organizations` and `user_events` join tables (per ADR-0005). Blank does not load these. No commitment that Blank ever builds a generic scope-binding loader — that's a non-urgent question for BG-2 grilling (Blank.Authorization session) to consider whether the pattern is common enough to warrant a config-driven generic mechanism.
