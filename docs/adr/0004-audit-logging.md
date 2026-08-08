# ADR-0004: Audit logging

## Status

Accepted

## Context

PocketTix must record durable history of sensitive operator actions (payment confirmations, voids/refunds, catalog changes, scope-assignment changes, logins). The actor is a `User.id` (surrogate PK per ADR-0001); the `sub` is opaque, so display name/email must be snapshotted at write time to keep audit rows interpretable after email/name churn or user deletion. Writes must be transactional — the audit row commits iff the audited action commits. Audit review is restricted to System Admin (ADR-0003 `review_audit`).

Blank (as built) ships `Blank.Audit` with `log!/3` (fire-and-forget), `multi/4` (transactional — appends audit insert into an `Ecto.Multi`), `blank_audit_logs` table, `Blank.Audit.Context` plug (extracts UA/IP/`current_user` into an audit context struct), built-in audit-log LiveView page, PubSub broadcasting, and `delete_all/1` (self-logs). The `blank_audit_logs` table has: `id`, `action`, `ip_address`, `user_agent`, `params` (NOT NULL, default `%{}`), `user_id` (FK → `blank_users`), `actor_display_name` (nullable), `actor_email` (nullable), `extra` (jsonb, nullable, default `%{}`), `inserted_at`. No `before`/`after` columns — before/after are computed at runtime by the changeset-aware `multi/4` clause and stored inside `extra`. Blank does NOT populate `actor_display_name`/`actor_email` — `Blank.Audit.Context` only sets `user:`.

## Decision

1. **Consume `Blank.Audit` directly.** No bespoke `audit_events` table, no `PocketTix.Audit.log` wrapper. PocketTix actions use the `"app.<action>"` namespaced-string convention (Blank's `app.*` actions skip `@allowed_params` validation, so PocketTix grows the action vocabulary without modifying Blank's allowed-params map). Chunks call `Blank.Audit.multi/4` or `Blank.Audit.log!/3` directly, passing an `audit_context` (from `Blank.Audit.Context`) + action string + params or changeset.

2. **`blank_audit_logs` columns (as built by Blank).** `id`, `action`, `ip_address`, `user_agent`, `params` (NOT NULL, default `%{}`), `user_id` (FK → `blank_users`), `actor_display_name` (nullable), `actor_email` (nullable), `extra` (jsonb, nullable, default `%{}`), `inserted_at`. No `before`/`after` columns.

3. **Before/after computed from changesets, stored in `extra`.** `Blank.Audit.multi/4`'s changeset clause computes `before` (full state of `changeset.data` minus `__meta__`/`id`/`inserted_at`/`updated_at`) and `after` (`changeset.changes` minus nil values). Both are stored in `extra` as `extra.before` and `extra.after`. The full-state `before` is more informative than a per-field diff — it shows the complete record state before the change. For non-changeset actions (e.g. `accounts.login`, `accounts.logout`, custom `app.*` actions), the caller passes explicit `params` via the function or map clause; `extra` is not populated by those clauses.

4. **Snapshot is PocketTix-populated.** Blank's `Blank.Audit.Context` only sets `user:` — it does NOT populate `actor_display_name`/`actor_email`. PocketTix must populate these (via its own audit-context plug or by extending the audit context before calling `Blank.Audit`) to realize ADR-0001's opacity mitigation: the audit row stays interpretable even if the actor's email/name changes or the user row is deleted. The two actor-string columns are NOT folded into `extra` — they are structurally present fields every audit viewer can render without knowing consumer-specific `extra` shape.

5. **Scope in `params`, not `extra`, for changeset-aware actions.** The changeset clause of `multi/4` builds `extra` fresh as `%{before, after}` and overwrites any existing `extra` — so PocketTix's scope info (`org_id`/`event_id`) cannot ride in `extra` via the changeset clause. PocketTix puts scope in `params` instead: the `app.*` actions skip `@allowed_params` validation, so any keys (including `scope`) are accepted in `params`. For the function clause (non-changeset actions), `extra` can be set freely. PocketTix's convention: `params` carries action context metadata (entity id, scope); `extra` carries before/after (changeset clause) or consumer-specific extras (function/map clauses).

6. **Transactionality.** `Blank.Audit.multi/4` appends the audit insert into an `Ecto.Multi` — the audit row commits iff the audited action commits (synchronous-in-transaction). No async/out-of-band audit writes (risk of audit gaps on failure).

7. **Append-only.** Blank's API exposes no `update`; only `delete_all/1` (which self-logs). No DB-level append-only trigger. Integrity is convention + API, not enforced. Acceptable for a small offline internal app.

8. **No retention/pruning.** Blank ships no retention/pruning config. PocketTix inherits "never prune" by default.

## Alternatives considered

- **Bespoke `PocketTix.Audit` + `audit_events` table** — full control of shape; rejected because `Blank.Audit` already provides the central mechanism (transactional `multi/4`, audit-context plug, LiveView page, PubSub) — duplicate work — and the strategic posture directs generic capabilities into Blank, not into PocketTix.
- **Consume `Blank.Audit` as-is, no snapshot contribution** — zero library churn; rejected because the snapshotted-actor requirement (ADR-0001 opacity mitigation) is unsatisfied — `Blank.Audit.Context` only sets `user:`, resolving display fields live at read-time. A deleted/renamed user makes audit history uninterpretable.
- **`before`/`after` as separate columns** — rejected; the as-built stores them in `extra` (computed by the changeset-aware `multi/4`), which is cleaner (no schema migration for a computed field; `extra` is the consumer escape hatch).
- **Nest snapshotted actor inside `params`** — rejected: `params` is for per-action context metadata; actor identity is a per-actor, not per-action-context, datum, structurally awkward inside `params`, forcing read-side LiveView to know to look there. The dedicated `actor_display_name`/`actor_email` columns are structurally present.
- **Per-entity audit tables** — heavier, fights cross-cutting audit. Rejected.
- **Event-sourced/event-store audit** — overkill for a small offline app. Rejected.
- **Async/out-of-band audit write** — risks audit gaps on failure; rejected (loses commit-atomicity).
- **`action` as Ecto.Enum** — compile-time safety but a migration per new action; rejected given ADR-0003's deferral protocol (chunks B/C/D will add audited actions later). Blank uses action strings; `app.*` skips validation.

## Consequences

- **+** Transactional audit integrity from `Blank.Audit.multi/4` (commit-or-rollback with the audited action).
- **+** Audit LiveView page + PubSub broadcasting come free from Blank.
- **+** Append-only discipline (no `update` in API; `delete_all` self-logs) supports integrity.
- **+** Before/after computed from changesets, stored in `extra` — full state before, changes after.
- **+** `app.*` action namespace lets PocketTix grow audit vocabulary without modifying Blank.
- **−** PocketTix must populate `actor_display_name`/`actor_email` — Blank's audit context only sets `user:`.
- **−** The changeset clause overwrites `extra` with `%{before, after}` — PocketTix's scope info must go in `params`, not `extra`, for changeset-aware actions.
- **−** No retention/pruning config; "never prune" by default.
- **−** No DB-level append-only trigger; integrity is convention + API, not enforced. Acceptable for a small offline internal app.
