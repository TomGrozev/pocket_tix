# Grilling Brief — A. Authentication & Authorization

## What this grilling session is
This grilling session covers PocketTix's authentication and authorization scope: the OIDC Relying Party login flow, the operator session model, roles and permissions, and lightweight audit logging. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- OIDC login flow as implemented by the Relying Party: a Phoenix OIDC client library wired into PocketTixWeb, login/callback routes, the resulting operator session, logout.
- Roles & permission matrix (the core): which roles exist (e.g. seller, payment-confirmer, catalog-admin, manager) and exactly what each may do — create/edit event & merch catalog, sell/void, confirm a payment, run reports, manage other operators.
- Lightweight session/audit essentials: who is logged in; an audit log of sensitive actions (confirm payment, void/refund, catalog edit) keyed to the operator identity OIDC gave us.

## In scope for this grilling
- Selecting an OIDC client lib for Phoenix (consider `oidcc`/`ex_oidc` and `assent` — note `assent` is more generic OAuth/identity, `oidcc` is OIDC-specific)
- The RP-side login/callback routes in PocketTixWeb
- The operator session model (Ecto schema, session token/plug, how identity maps to the DB)
- The role list and the permission matrix (role × action)
- The audit log shape and which actions are audited
- How operator identity is sourced from OIDC claims (sub? email? — pick one and justify)

## Out of scope for this grilling (do NOT get drawn in)
- IdP selection/placement
- Token refresh/caching strategy beyond what the chosen RP lib needs
- Ticket/merch order internals → chunk D
- What "confirm a payment" does to order state → chunk D
- What catalog editing does to ticket/merch data → chunks B/C
- UI for login/management screens → chunk F

## Seam contract — what this chunk assumes from the other chunks
- This chunk does NOT assume any internal model from B, C, or D.
- It only needs that "an operator exists with a stable identity and at least one role attribute" — which this chunk defines.

## What this chunk exposes to the other chunks
- An `Operator` (or equivalent) struct/Ecto schema with a stable identity and role(s)
- A permission check function (e.g. `can?(operator, :confirm_payment)`) that other chunks call to gate actions
- An audit-log write entry point (function) that other chunks call when performing audited actions
- The `current_scope` assign convention (or equivalent) for authenticated LiveView routes (per Phoenix 1.8 live_session patterns)

## Open questions to force during grilling
- Which OIDC RP library: `oidcc` (Elixir-native, OIDC-specific) vs `assent` (broader OAuth/identity, more generic)? Evaluate trade-offs: ecosystem maturity, maintenance, feature completeness for an RP-only use case, dependency footprint.
- Exact role list: how many roles, what are they called, and are they static (code-level enum) or dynamic (DB-managed)?
- Full permission matrix: enumerate every role × every action. No vague "admin can do everything" — spell out each permission.
- Which actions are audited? What does an audit entry record (timestamp, operator, action, entity, before/after values, IP)?
- Operator session lifetime: how long does a session persist? Is there a timeout? How does logout work (clear session, revoke anything at IdP side, or just RP-side)?
- How is operator identity sourced from OIDC claims: `sub` claim (opaque but stable) vs `email` claim (human-readable but may change)? Justify the choice.
- Is the operator identity ever allowed to be created/managed outside OIDC (e.g. seed a fallback admin)? Decide yes/no and justify.

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide another chunk's internals.
- Cite constraints from PocketTix context above when a decision trades off against them.
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

**Strategic posture:** PocketTix depends on Blank as a library dependency. Generic capabilities are built INTO Blank first, then consumed by PocketTix. PocketTix keeps only ticketing-domain logic. This section records, for this chunk, what Blank provides vs what PocketTix owns. (Decision recorded outside this grilling; treat as a fixed constraint here.)

### Blank provides (generic — build/extend in Blank, consume from PocketTix)
- **OIDC Relying Party auth.** Blank gains OIDC as a primary auth method (alongside its existing email/password). Blank wraps `ueberauth` + `ueberauth_oidcc` as its OIDC engine. PocketTix configures the OIDC provider via Blank config; it does NOT wire ueberauth directly in PocketTixWeb. → **ADR-0001 reframes**: the OIDC RP library decision now applies to Blank's auth layer, not PocketTix's own wiring.
- **Authorization framework (the mechanism).** Blank gains a generic `can?(user, action, scope)` authorization layer with: named roles, named actions, optional tenant/scope scoping, role-free scope-binding join tables, and a capability-gate guardrail. → **ADR-0004 / ADR-0005**: the *mechanism* (can? function, binding pattern, capability gate) is provided by `Blank.Authorization`; PocketTix *instantiates* it with its specific scope dims (system/org/event/self), roles, and actions.
- **Audit logging.** Blank already ships `Blank.Audit` (`log!/3`, `multi/4` writing inside an `Ecto.Multi` = transactional, matching ADR-0007's synchronous-in-transaction decision), `blank_audit_logs` table, audit-context plug, built-in audit-log LiveView page, PubSub. PocketTix consumes `Blank.Audit` directly. → **ADR-0007 reframes**: do NOT build a bespoke `audit_events` table / `PocketTix.Audit.log` wrapper. Instead consume `Blank.Audit` and contribute the ADR-0007 deltas (snapshotted actor display-name/email columns; `before`/`after` jsonb split vs Blank's single `params` map) back INTO Blank as generic audit enhancements.
- **Session infrastructure.** Blank's session-token + plug + LiveView `on_mount` (`Blank.Plugs.Auth`) is reused; OIDC becomes the identity *source* in Blank rather than email/password. Q4 grills the session model against Blank's infrastructure, not from scratch.
- **Current-admin assign + LiveView auth hooks.** Blank's `on_mount` (`fetch_current_admin`, `require_authenticated_admin`) provides the authenticated-admin assign convention. PocketTix extends this to `current_scope` (with org/event scoping) on top of Blank's current-admin.

### PocketTix owns (domain — stays in PocketTix)
- The 5 roles, 4 scope dims (system/org/event/self), 16-action permission matrix (ADR-0004 / ADR-0006) — PocketTix's instantiation of Blank's authorization framework.
- Emergency bootstrap via env var (ADR-0003) — PocketTix policy (decide: lives in PocketTix config or as a Blank auth feature).
- IdP-claim → role mapping (ADR-0003's "roles from claims, overwrite on login") — decide whether this is a generic Blank OIDC feature or PocketTix-specific logic.
- The `current_scope` assign *extension* (org/event scope dims) on top of Blank's current-admin.

### New grilling questions introduced by the Blank posture (add to the open-questions list)
- **Q-Blank-1:** Does PocketTix keep Blank's email/password auth as a fallback admin path, or disable it (OIDC-only)? Affects ADR-0003's emergency access and Q4's session model.
- **Q-Blank-2:** Where does the emergency bootstrap (ADR-0003 env-var grant) live — in Blank's auth layer (generic) or PocketTix config (domain)?
- **Q-Blank-3:** Is the IdP-claim → role mapping (ADR-0003) a generic Blank OIDC feature (configure claim name → role) or PocketTix-specific logic?
- **Q-Blank-4:** Is `current_scope` (org/event scoping) a PocketTix-only extension of Blank's current-admin assign, or does Blank gain a generic "scoped current user" concept?

### ADR reframe status (for the resumed session)
- **ADR-0007 (audit) — ACCEPTED but must be REFRAMED before writing.** Do NOT write it as a bespoke `audit_events` table. Reframe as "consume `Blank.Audit`; contribute snapshotted-actor + before/after enhancements to Blank." Q7b–e (which actions, granularity, retention, entry-point shape) still grilled, but against `Blank.Audit`'s shape (`log!/3`, `multi/4`, `blank_audit_logs` columns).
- ADR-0001 — reframe: OIDC engine lives in Blank, PocketTix configures.
- ADR-0004 / ADR-0005 / ADR-0006 — valid as PocketTix's instantiation; add a note that the mechanism is `Blank.Authorization`.
