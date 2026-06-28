# ADR-0007: Audit logging consumes Blank.Audit, contributes snapshotted-actor + before/after jsonb split back to Blank

## Status

Accepted

## Context

PocketTix must record durable history of sensitive operator actions (payment confirmations, voids/refunds, catalog changes, scope-assignment changes, emergency-manager grants, logins) per chunk A's audit seam. The actor is a `User.id` (surrogate PK per ADR-0002); the `sub` itself is opaque, so display name/email must be snapshotted at write time to keep audit rows interpretable after later email/name churn or user deletion (ADR-0002 opacity mitigation). Writes must be transactional — the audit row commits iff the audited action commits (no audit gap on crash). Audit review is restricted to System Admin (ADR-0006 `review_audit`).

Strategic posture (decided outside this session; see chunk A brief "Blank consumption contract"): generic capabilities are built INTO Blank first, then consumed by PocketTix. Blank.Audit is verified (master branch, v0.1.0, no Hex release) to already ship:

- `log!/3(audit_context, action, params)` fire-and-forget; `multi/4` (two clauses — function form and map form) appends an `:audit` insert into an `Ecto.Multi` plus a `:broadcast` PubSub run — **transactional**, matching the synchronous-in-transaction requirement.
- `blank_audit_logs` columns: `id` bigserial, `action :string` (namespaced — built-in `accounts.login`/`accounts.logout`, CRUD wildcards `*.create`/`*.update`/`*.delete`/`*.create_multiple`/`*.update_multiple`/`*.delete_all`; `app.*` custom actions skip per-action `@allowed_params` validation), `params :map` jsonb NOT NULL (default `%{}`), `ip_address :string`, `user_agent :string`, `user_id` FK → configurable user table, `admin_id` FK → `blank_admins` (`on_delete: :nilify_all`), `inserted_at` utc_datetime (no `updated_at`).
- `Blank.Plugs.AuditContext` (conn plug + LiveView `on_mount`) extracts UA/IP/current_user/current_admin into a reusable `audit_context` struct consumed by `log!/3` and `multi/4`.
- Built-in `Blank.Pages.AuditLogLive` page + PubSub broadcasting on `"audit:logs"`.
- API exposes no `update`; only `delete_all/1` (which self-logs). No DB-level append-only trigger. No retention/pruning config.

## Considered Options

1. **Build a bespoke `PocketTix.Audit` + `audit_events` table** (the original Q7a recommendation) — full control of shape; rejected because Blank.Audit already provides the central mechanism (transactional `multi/4`, audit-context plug, LiveView page, PubSub) — duplicate work — and the strategic posture directs generic capabilities into Blank, not into PocketTix. The original Q7a proposal to add dedicated `entity_type`/`entity_id` columns is also **retracted**: Blank.Audit encodes entity id inside the action namespace + `params` map (`@allowed_params` keys), not via dedicated columns; adopting the convention is cheaper than contributing new columns.
2. **Consume `Blank.Audit` as-is, no contribution back** — zero library churn; rejected because the snapshotted-actor requirement (ADR-0002 opacity mitigation) is unsatisfied — Blank.Audit stores only FK refs (`admin_id`/`user_id`), resolving display fields live at read-time. A deleted/renamed user makes audit history uninterpretable.
3. **Consume `Blank.Audit`; nest snapshotted actor + before/after inside `params` on `app.*` actions** — zero library migration; rejected because `params` is meant for per-action context metadata and `@allowed_params` keys per built-in action (even though `app.*` skips validation), making actor identity (a per-actor, not per-action-context, datum) structurally awkward inside `params`, and forcing read-side LiveView to know to look there.
4. **Consume `Blank.Audit`; contribute snapshotted-actor columns + `before`/`after` jsonb split back to Blank as generic audit enhancements** (chosen). The contributed columns are first-class schema fields other Blank consumers can also opt into; reads compose naturally.
5. **Per-entity audit tables** — heavier, fights cross-cutting audit; rejected in Q7a, still rejected.
6. **Event-sourced/event-store audit** — overkill for a small offline app; rejected.
7. **Async/out-of-band audit write** — risks audit gaps on failure; rejected (loses commit-atomicity).
8. **`action` as Ecto.Enum** — compile-time safety but a migration per new action; rejected given ADR-0006's deferral protocol (chunks B/C/D will add audited actions later). Blank already uses action strings.

## Decision

Consume `Blank.Audit` directly. PocketTix actions use the `"app.<action>"` namespaced-string convention (Blank's `app.*` actions skip `@allowed_params` validation), so PocketTix grows the action vocabulary without modifying Blank's allowed-params map. The audit entry point is reached via `Blank.Plugs.AuditContext`, wired into PocketTix's browser pipeline / LiveView `on_mount` to build `audit_context` from `current_scope`'s actor.

Contribute two enhancements back INTO `Blank.Audit` as generic features (Phase 2 Blank build, not PocketTix-local):

1. **Snapshotted-actor display columns** — `actor_display_name :string` (nullable) + `actor_email :string` (nullable) on `blank_audit_logs`, populated from the audit context's actor at write time. Honors ADR-0002 opacity mitigation: the audit row stays interpretable even if the actor's email/name later changes or the user row is deleted.
2. **`before`/`after` jsonb split** — `before :map` (nullable) + `after :map` (nullable) columns **parallel to** (not replacing) Blank's existing `params :map`. `before`/`after` carry entity state diff for state-changing actions; `params` retains action-context metadata (entity id etc.). Q7c settles the granularity of before/after (changed-fields vs full snapshot).

A thin PocketTix-side helper OR direct use of `Blank.Audit.multi/4` is the seam other chunks call, invoked inside the same Ecto transaction as the audited action, pulling the actor from `current_scope`. Whether a thin `PocketTix.Audit.log/6` wrapper exists or chunks call `Blank.Audit.multi/4` directly is a Q7e entry-point decision — ADR-0007 does not pin it.

Carry-forward flagged by Blank.Audit inspection, **not resolved here, surfaces at Q7e**: Blank.Audit has a **dual actor FK** convention — `admin_id` FK → `blank_admins` (human staff), `user_id` FK → configurable user table (the subject acted-on). PocketTix has **one** unified `User` entity (operators AND customers authenticate via OIDC → `User`); there is no separate admin entity. Mapping "operator acted on customer" onto Blank's dual-FK needs a decision at Q7e (e.g., use `user_id` for the customer/subject and rely on the new `actor_*` snapshot columns for operator display; OR contribute an `actor_user_id` FK alongside the snapshot columns; OR point Blank's `user_table` config at PocketTix's `users` table and leave `admin_id` always nil). ADR-0007 commits to the snapshot contribution; the precise actor/FK mapping is Q7e's scope.

## Consequences

- **+** Transactional audit integrity comes free from `Blank.Audit.multi/4` (commit-or-rollback with the audited action) — satisfies the synchronous-in-transaction requirement.
- **+** Audit LiveView page + PubSub broadcasting come free.
- **+** Append-only discipline (no `update` in API; only `delete_all/1` self-logs) supports integrity; PocketTix inherits this contract.
- **+** Snapshotted actor serves ADR-0002 opacity mitigation as a first-class schema field — read-time LiveView doesn't need to join live user data to render audit history.
- **−** Two Blank.Audit migrations (snapshot columns; before/after split) are library-design work deferred to Phase 2; they leave the Blank repo and need version coordination. Until they land, PocketTix cannot write audit rows that include snapshots or structured before/after without local workarounds.
- **−** `admin_id`/`user_id` dual-FK convention does not fit PocketTix's unified `User` cleanly; resolved at Q7e (flagged in Decision).
- **−** No retention/pruning config in Blank; PocketTix inherits "never prune" by default (Q7d grills this).
- **−** No DB-level append-only trigger; integrity is convention + API, not enforced. Acceptable for a small offline internal app.

## Reframe note (Blank posture)

Under assumed Blank identity unification (ADR-0008), `blank_audit_logs`'s dual actor-FK (`admin_id`+`user_id`) dissolves to a single `actor_id`/`user_id` typed at the now-unified user table. The Phase-2 contribution (snapshotted `actor_display_name`+`actor_email` columns + `before`/`after` jsonb split) remains as designed — generic schema additions any consumer populates. The dual-FK concern flagged in this ADR's Consequences section is thus resolved by upstream Blank work rather than PocketTix-side conventions.

## Reframe note (Q4.3 audit-architecture refinement)

Three refinements land on top of ADR-0007's consume+contribute decision, all clarifying that the generic mechanism rises into Blank (same direction as ADR-0008 / Q7e), and PocketTix keeps only domain conventions:

1. **Phase-2 column contribution reshaped — third column is generic `extra :map`, not `scope :map`.** A dedicated `scope` column would commit Blank's `blank_audit_logs` schema to an authorization concept (`scope`) that is a per-consumer concern. A generic `extra :map` jsonb (null OK) is the cleaner seam: Blank stays domain-agnostic; any consumer stuffs whatever it needs in. PocketTix's convention populates `extra.scope: %{org_id: <id>}` or `%{event_id: <id>}` or `%{}` (system-scope) plus any other consumer-specific fields. The two snapshotted-actor columns (`actor_display_name`, `actor_email`) stay dedicated (NOT folded into `extra`) — they are the structurally-present fields a generic audit viewer (e.g. `Blank.Pages.AuditLogLive`) can render without knowing consumer-specific shapes; folding them into `extra` would defeat the snapshot's purpose.

2. **Phase-2 behavior change — `Blank.Audit.multi/4` becomes changeset-aware; the Q7c `before`/`after` content convention migrates from PocketTix-specific discipline to a Blank-computed default.** `multi/4` accepts an Ecto.Changeset: Create → `before: nil`, `after: changeset.changes`; Update → `before: %{field: old_value, ...}` for only the changed fields (from `changeset.data` + `changeset.changes` keys), `after: changeset.changes`; Delete → `before: %{id: <id>, label: <label>}` (generic identifying shape), `after: nil`. For the rarer actions not shaped as changesets (e.g. `accounts.bootstrap_grant`), the caller supplies explicit `before`/`after` maps.

3. **Q7e Part 3 wrapper dissolves.** With `before`/`after` computed generically in Blank, PocketTix chunks pass a changeset (plus an `extra` map, plus an `audit_context`) to `Blank.Audit.multi/4` directly — no `PocketTix.Audit.log/6` behavioral wrapper. `PocketTix.Audit.Actions` (if retained) is a constants-only module for the `app.*` action strings; no behavioral gate. ADR-0007's original "consume `Blank.Audit.multi/4` directly" framing stands; the Q7e Part 3 wrapper proposed earlier is rejected.

So Phase-2 contributions to Blank.Audit are now: three new columns (`actor_display_name :string`, `actor_email :string`, `extra :map` jsonb) and one behavior change (changeset-aware `multi/4` computing `before`/`after` by default).
