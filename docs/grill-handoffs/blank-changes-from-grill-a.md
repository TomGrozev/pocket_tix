# Chunk A — Blank changes required (handoff, final)

PocketTix consumes Blank (`github.com/TomGrozev/blank`) as a library dependency. Chunk A (Authentication & Authorization) grilling surfaced the following required Blank changes and PocketTix working assumptions for PocketTix's auth/audit/authz features to land.

This doc is the single source of accumulated chunk-A→Blank work. Per the Phase-2 build-process sub-decision (closed in chunk A grilling session), contribution items split into two categories — **own grilling** (a fresh grilling session before build, NOT spec-following) and **spec-following** (chunk A writes a precise spec below, build follows it without further grilling).

## Assumptions recorded as PocketTix ADRs

- **ADR-0001** (reframe): OIDC engine lives in Blank via ueberauth + ueberauth_oidcc; PocketTix configures provider settings via Blank config.
- **ADR-0002**: User identity keyed on composite (provider, sub); surrogate `User.id` for all internal FKs; email/name are mutable display fields snapshotted at audit-write time.
- **ADR-0003** (reframe): Roles IdP-claim-driven; emergency bootstrap machinery migrates to Blank as generic mechanism. Works out-of-box with `:system_admin` built-in atom; no role-atom parameter from PocketTix. Audit event `app.emergency_manager_grant` migrates to Blank built-in `accounts.bootstrap_grant`.
- **ADR-0004** (reframe): `Blank.Authorization` provides the `can?` + role-free-binding + capability-gate mechanism; PocketTix instantiates (4 scope dims, 5 roles; matrix lives in `PocketTix.Policy`).
- **ADR-0005** (reframe): Role-free-binding join pattern is generic Blank mechanism; PocketTix instantiates as `user_organizations` + `user_events` join tables.
- **ADR-0006**: 16-action coarse permission matrix locked; finer action vocabulary deferred to chunks B/C/D via protocol; money-flow-boundary guardrail; additive composition (operators inherit Customer self-scope).
- **ADR-0007**: Audit consumes `Blank.Audit`; Phase-2 contributions are three new `blank_audit_logs` cols (`actor_display_name :string`, `actor_email :string`, `extra :map` jsonb) and one behavior change (changeset-aware `multi/4`). Q4.3 refinement: third column is generic `extra :map` (NOT `scope :map`); wrapper dissolves — chunks call `Blank.Audit.multi/4` directly.
- **ADR-0008**: Unified identity model assumed; seam between Blank mechanism and PocketTix vocab/values/policy locked. Blank ships `:system_admin` + `:member` built-in role atoms and a role-registration mechanism; PocketTix registers 3 atoms (`:org_manager`, `:payment_manager`, `:event_manager`); `customer` is PocketTix's domain-label for built-in `:member`. Session lifetime + logout (L1) reframe appended to ADR-0008. Q-Blank-4 outcome: `bound_org_ids`/`bound_event_ids` loaded by PocketTix-owned `PocketTixWeb.Plugs.LoadScope`, NOT Blank.

## Blank grilling sessions to spawn (own grilling)

Per Phase-2 sub-decision: these are big generic mechanism works requiring their own design grilling before build. Chunk A only recorded the seam contract — Blank grilling sessions design the actual internals.

### Session BG-1: OIDC engine integration into Blank

Scope: collapse `Blank.Accounts.Admin` + configurable `user_table` into one unified OIDC-configurable user; make `Blank.Plugs.Auth` identity-source-pluggable (OIDC + local login both populate the unified user); rewire every consumer of `current_admin` to a unified assign (`current_user`); audit-context plug + LiveView hook renamed. Drives: `Blank.Plugs.Auth`'s `log_in/3`/`log_out/1`/`fetch_current_*/2`/`on_mount` callback signature changes; session-token table schema (FK target shifts to unified user).
Out of A's design scope: per-strategy config indirection surface, offline-fit (`from_manual/5` exposure at worker vs plug level), local-auth role source (the OPEN question below), renaming discipline for `current_admin` → neutralized name (configurable vs unconfigurable), the DaisyUI-vs-core_components UI collision (out of chunk A scope).
Inputs from chunk A: ADR-0001 (oidcc engine selection rationale), ADR-0002 (composite (provider, sub) identity basis + display snapshots), ADR-0003 (IdP-claim-driven, no local role assignment except env-var bootstrap), ADR-0008 (seam contracts + `:system_admin`/`:member` built-ins).

### Session BG-2: `Blank.Authorization` framework

Scope: design `Blank.Authorization` (net-new module — verified does not exist in Blank v0.1.0). Ship: built-in role atoms `:system_admin` (break-glass) + `:member` (no-special-permissions default — used by PocketTix's `:customer`); role-registration mechanism for consuming apps; `User.roles` field populated per ADR-0003 overwrite discipline; `Authorization.can?(user, action, scope)` dispatch stub delegating to configured `:policy_module` (PocketTix sets this to `PocketTix.Policy`); role-free scope-binding join pattern; capability-gate guardrails ((a) reject binding writes for roles user doesn't hold from IdP, (b) any role atom on `User.roles ⊆ {:system_admin, :member} ∪ {app-registered atoms}`).
Out of A's design scope: registration-mechanism exact shape, `can?` dispatch protocol (mfa vs `{Mod, Fun, Args}`?), how `:member` default interacts with consumer customization, group-claim claim-name configurability.
Inputs from chunk A: ADR-0003 (IdP authoritative, emergency bootstrap), ADR-0004 (4 scope dims, 5 roles), ADR-0005 (role-free-binding pattern), ADR-0006 (16-action matrix — exemplar of what the framework must support).

## Spec-following contributions (chunk A writes precise specs, build follows without further grilling)

### SF-1: Emergency bootstrap machinery (in `Blank.Authorization`)

- Per-login conditional grant: after `User.roles` is overwritten from claims per ADR-0003, IF zero users system-wide hold `:system_admin` AND the logging-in identity matches a configured env-var emergency identity THEN grant the user `:system_admin` for the session. Persist the grant so the count query on subsequent logins sees it.
- Self-healing: once any user holds `:system_admin` per IdP claims, the zero-managers condition becomes false, the emergency never fires again — reverts to pure claim-driven operation with no residue.
- Audit emit: when conditional grant fires, emit a `Blank.Audit` row with action `accounts.bootstrap_grant`. Actor = the bootstrap-identity user (just-logged-in actor); `before` = empty; `after` = `%{granted_role: :system_admin}`.
- Config shape: `config :blank, authorization: [emergency_bootstrap: {provider_atom, sub_string}]` — unset by default = no fallback exists.
- Validates: bootstrap identity must resolve to a real logged-in User (cannot pre-grant a User that doesn't yet exist).
- ADR-0003's rationale (IdP authoritative; opt-in; self-healing; per-login conditional) UNCHANGED — only implementation location migrated from PocketTix to Blank.
- PocketTix supplies: env-var string `POCKETTIX_EMERGENCY_BOOTSTRAP="provider_name, sub"` content only. No role atom, no policy override.

### SF-2: IdP claim-reader plumbing (in Blank, depends on BG-1 + BG-2 wiring)

- Per-authentication-source configurable: read a group-like claim from the auth result (default field name per OIDC strategy = `groups`, overridable in strategy config; passes through ueberauth's `%Ueberauth.Auth{}.extra.raw_info`).
- Per login, OVERWRITE the user's role set (`User.roles`) with the mapped role atoms. IdP stays authoritative per ADR-0003.
- Mapping-table resolver: parse env-var-formatted `"key=value"` mappings (`POCKETTIX_GROUP_ROLE_MAP="floor-team=org_manager,finance=payment_manager,..."`) as IdP-vocab → app-vocab translation. Logins whose groups yield no operator mapping get just `[:member]` — this is Q5a C2 default-friendliness per ADR-0008.
- Capability-gate guardrail integration: any role string on `User.roles` must be ⊆ `{:system_admin, :member} ∪ {app-registered atoms}` per ADR-0008. A stray IdP group cannot invent a role.
- PocketTix supplies: `POCKETTIX_GROUP_ROLE_MAP` env var content only (only operator-atom mappings; no `=customer` line; customers are the `:member` default).

### SF-3: Audit schema additions to `blank_audit_logs`

Three new columns (per Q4.3 refinement — third column is generic `extra :map`, NOT `scope :map`):
- `actor_display_name :string` (null OK) — ADR-0002 opacity mitigation; generic audit viewer can render structurally.
- `actor_email :string` (null OK) — same; structurally present for audit viewers.
- `extra :map` jsonb (null OK) — generic consumer escape hatch; PocketTix populates with `scope: %{org_id: <id>}` / `%{event_id: <id>}` / `%{}` (system) plus any consumer-specific extra fields.

The two actor-string columns are NOT folded into `extra` — they're structurally present fields every audit viewer can rely on without knowing consumer-specific `extra` shape.

### SF-4: Audit `multi/4` changeset-aware behavior (Blank.Audit API extension)

`Blank.Audit.multi/4` gains the ability to accept an `Ecto.Changeset` and compute `before`/`after` generically (per Q4.3 refinement):
- Create (changeset has no prior `data`) → `before: nil`, `after: changeset.changes`.
- Update → `before: %{field: old_value, ...}` for only the changed fields (derive from `changeset.data` for keys in `changeset.changes`); `after: changeset.changes`.
- Delete → `before: %{id: <struct.id>, label: <generic identifying string>}` (default identifying shape, possibly overridable per call); `after: nil`.

For rarer non-changeset-shaped actions (e.g. `accounts.bootstrap_grant`, `accounts.login`, `accounts.logout`), the caller supplies explicit `before`/`after` maps (Blank doesn't force changeset). Q7c convention migrates from "PocketTix content convention" to "Blank-computed default for any consumer." Q7e Part 3 wrapper (`PocketTix.Audit.log/6`) DISSOLVES — chunks call `Blank.Audit.multi/4` directly passing a changeset + `extra` map + `audit_context`. `PocketTix.Audit.Actions` (if retained) is constants-only.

### SF-5: Session lifetime + L1 logout (Blank.Plugs.Auth extension)

- Lifetime config knob: `config :blank, auth: [absolute_session_lifetime: {30, :days}, idle_timeout: {4, :hours}]` (PocketTix values: 30 days absolute + 4 hours idle).
- New work in `Blank.Plugs.Auth.fetch_current_*/2`: track `last_activity` on the server-side token row; on each request validate BOTH `last_activity > idle_threshold` AND `issued_at > now-absolute_lifetime`; if either fails, invalidate the session (call `log_out/1` semantics) and require re-auth.
- L1 logout: use existing `Blank.Plugs.Auth.log_out/1` as-is (already shipped, no new work) — zeros session + deletes token row; NO redirect to IdP `end_session_endpoint`. SSO session at IdP stays alive for next-login rebound.
- No remember-me checkbox surface — PocketTix does not configure one.
- The idle-timeout is the unattended-station safeguard on the internal network; the absolute cap bounds zombie sessions across long-dormant staff.

### SF-6 (PocketTix-native, NOT a Blank contribution): `PocketTixWeb.Plugs.LoadScope`

PocketTix code, listed for closure. Per Q-Blank-4 outcome (option (a)):
- A Plug wired after `Blank.Plugs.Auth.fetch_current_*` in PocketTix's browser pipeline.
- Reads the persisted join tables (`user_organizations`, `user_events` per ADR-0005) per request to fetch `bound_org_ids` and `bound_event_ids` for the current_user's `id`.
- Assembles `conn.assigns[:current_scope] = %PocketTix.Scope{user: current_user, bound_org_ids: [...], bound_event_ids: [...]}` per Q4.3a layering.
- Other chunks receive `current_scope` and pass `user, action, scope` to `PocketTix.Policy.can?/3` (the registered policy module dispatched to by `Blank.Authorization`).
- No commitment that Blank ever builds a generic scope-binding loader; flagged as non-urgent question for BG-2.

## Open questions for Blank grilling sessions

- **BG-1 OPEN:** Does Blank's auth plug pipeline keep a "local login" (email/password) mode at all, or is local-only for development/tests?
- **BG-1 OPEN:** Local-auth role source — users authenticating via Blank's local (email/password) login have no `groups` claim. Does Blank support a local role-assignment mechanism? PocketTix is OIDC-only authn (ADR-0003) so not burdened, but other consumers will need this.
- **BG-2 OPEN:** Registering role atoms — exact mechanism shape (compile-time + runtime? verification at registration? dispatch protocol for consumer's `:policy_module`?).
- **DEFERRED (chunk A flag):** Could a "configurable scope-binding loader" rise to Blank as a generic mechanism? Chunk A spec-followed a PocketTix-native `LoadScope` plug (SF-6); generic mechanism question is for BG-2 grilling to consider whether the pattern is common enough across multi-tenant consumers to warrant a config-driven Blank-builtin.
- **Cross-chunk carry-forward:** DaisyUI-vs-Phoenix-core_components tension. Blank ships DaisyUI classes; PocketTix `AGENTS.md` mandates Phoenix `core_components`. Decide before operator-workbench (chunk F/UI-UX) grilling. NOT chunk A scope.

## Q-Blank-1..4 carry-forward (resolved)

- Q-Blank-1: keep Blank email/password as fallback? — DEFERRED to BG-1.
- Q-Blank-2: emergency bootstrap location? — RESOLVED: migrates to Blank (ADR-0003 reframe). Works out-of-box with `:system_admin` built-in; no role param from PocketTix.
- Q-Blank-3: claim→role mapping genericity? — RESOLVED via ADR-0008: Blank supplies resolver mechanism, PocketTix supplies `POCKETTIX_GROUP_ROLE_MAP` values.
- Q-Blank-4: `current_scope` field genericity? — RESOLVED via four-part split: (1) roles on current_user = Blank-builtin (rise to BG-2); (2) bound scope bindings = PocketTix-native LoadScope plug (SF-6); (3) current_scope wrapper itself = PocketTix-owned seam contract; (4) audit `extra :map` shape = PocketTix-specific convention.

## Reference

- PocketTix ADRs `/workspace/docs/adr/0001`–`0008` (8 authoritative; ADR-0007 has 2 reframe notes: `Blank posture` + `Q4.3 audit-architecture refinement`; ADR-0008 has 2 reframe notes: `Q4.1 + Q4.2 session lifetime & logout` + `Q-Blank-4 scope binding loader ownership`).
- PocketTix glossary `/workspace/CONTEXT.md` (16 terms).
- This handoff is the single source of accumulated chunk-A→Blank work; BG-1 and BG-2 grilling sessions consume it.
