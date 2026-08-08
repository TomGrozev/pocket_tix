# ADR-0002: Roles, IdP claims, and bootstrap

## Status

Accepted

## Context

ADR-0001 established OIDC auth and unified identity. This ADR decides where roles come from, how they're populated, and how the first operator is bootstrapped.

The brief's chicken-and-egg: roles distinguish operators from customers, but assigning the first operator's role requires an existing operator. Because authentication is already IdP-dependent (OIDC is the only login method), sourcing roles from the same IdP adds no new runtime failure mode.

Blank (as built) provides: role atoms in memory, strings on disk (via `Blank.Types.Role` custom Ecto type); config-driven role registration (`config :blank, :authorization, roles: [...]`) computed at boot into `persistent_term`; two built-in role atoms `:system_admin` (break-glass, short-circuited to `true` in `can?`) and `:member` (default no-special-permissions); a `Blank.Authorization.RoleMapper` behaviour with built-in OIDCC and GitHub mappers; per-login role overwrite via the ueberauth callback; role-floor semantics (empty result → `[:member]`); `validate_roles/1` on every role-write path (mix task, claim-reader, Ecto cast). Bootstrap is `mix blank.user.new --roles system_admin` — a mix task creating a local User, shell access only. Blank's owner deliberately dropped the per-login env-var emergency bootstrap grant (reasoning: "env-var identity-match is a perpetually-armed credential; the mix task is a one-shot; shell access IS the trust boundary; no `log_in/3` hook, no auto-armed drift surface"). See Blank ADR-0005 and ADR-0006 (`deps/blank/docs/adr/`).

## Decision

1. **Roles are IdP-claim-driven.** On every ueberauth callback (first and subsequent login), `User.roles` is overwritten by mapping IdP claims → role atoms via a configured role mapper. The IdP is the authoritative single source of truth. No local role-management action: granting or changing a role is done at the IdP, not in the app. A login that yields no operator-tier role gets `[:member]` (the role-floor default).

2. **Role vocabulary: 2 Blank built-ins + 3 PocketTix atoms.** Blank ships `:system_admin` (break-glass, non-configurable) and `:member` (default, non-configurable). PocketTix registers 3 app-specific atoms via config: `:org_manager`, `:payment_manager`, `:event_manager`. `customer` is PocketTix's domain label for `:member`, NOT a separately-registered atom. Config: `config :blank, :authorization, roles: [:org_manager, :payment_manager, :event_manager]`. The allowed-set is `MapSet.new([:system_admin, :member | configured_roles])`, built at boot.

3. **Role mapper: OIDCC, config-driven map.** PocketTix uses `Blank.Authorization.RoleMappers.OIDCC`, which reads IdP `groups` from `auth.extra.raw_info["groups"]` and maps them via a `groups_to_roles:` map in opts. Config: `config :blank, :authorization, role_mapper: {Blank.Authorization.RoleMappers.OIDCC, groups_to_roles: %{"floor-team" => :org_manager, "finance" => :payment_manager, ...}}`. The mapping is an Elixir map in config. No `=customer` mapping line: logins whose groups yield no operator mapping roll up to `:member`, appearing as Customer in PocketTix parlance. (PocketTix can surface env-var ergonomics via `config/runtime.exs` translating `POCKETTIX_GROUP_ROLE_MAP` → the config map, but Blank itself reads config, not env vars.)

4. **Bootstrap: mix task, shell access is the trust boundary.** `mix blank.user.new --roles system_admin` creates the first `:system_admin` (a local User — `provider: nil`, `hashed_password` set). No per-login env-var grant, no runtime break-glass credential, no `Bootstrap.maybe_grant/1` hook. Each mix task run emits an `accounts.user_created` audit entry recording `email` and `roles`. After the first `:system_admin` exists, role propagation flows through IdP claims on subsequent logins.

5. **`local_login: :dev_only` in production.** PocketTix sets `config :blank, auth: [local_login: :dev_only]` — local login available in `:dev`/`:test`, disabled in `:prod`. This honors the OIDC-only production posture while allowing the bootstrap flip-ceremony: SSH to the box, temporarily set `local_login: :enabled`, restart, run `mix blank.user.new --roles system_admin`, log in, grant the real IdP identity `:system_admin` via the admin UI (or wait for IdP claims to propagate), revert `local_login` config, restart. The deliberate "break glass" act is opening that gate. (Flagged for review: this is the reasoned default; confirm the flip-ceremony is acceptable vs. leaving `:enabled` in prod.)

## Alternatives considered

- **Seed a `(provider, sub) → role` mapping** — pre-assign the first manager's role to a known identity; applied on first login. Solves bootstrap but requires reading the admin's `sub` from the IdP ahead of time, and makes the app the role source of truth thereafter. Rejected in favor of IdP authority.
- **Local-password backdoor admin** — a User who authenticates outside OIDC. Rejected: violates "Auth = OIDC as a login method," adds a second auth mechanism (attack surface + maintenance).
- **Per-login env-var emergency bootstrap** — the handoff spec (SF-1) described this: per-login conditional grant when zero users hold `:system_admin` and the logging-in identity matches an env-var emergency identity; self-healing once claims land. Dropped by Blank's owner (ADR-0005/0006): "perpetually armed, drift between env-var matcher and IdP state over time; requires a `log_in/3` hook and a persistence choice that adds further decisions." Shell-access bootstrap replaces it.
- **First-login-wins auto-elevation** — "first" could be anyone; only safe behind an allow-list, which collapses back into a seed/config mechanism. Rejected.
- **Role registration via runtime `register_roles/1` API** — rejected by Blank: splits role vocabulary across config + module body for no benefit; config is the single source of truth.
- **`customer` as a 4th registered atom** — rejected: `customer` is a domain label on `:member`, not a separate role kind; the no-claim default is Blank-handled.

## Consequences

- **+** Single source of truth for roles lives in the org's IdP governance; no in-app role-management UI.
- **+** No perpetually-armed runtime bootstrap credential; shell access is the trust boundary.
- **+** Capability-gate: `Blank.Types.Role` rejects unknown atoms at cast time; `validate_roles/1` on every write path. A stray IdP group cannot invent a role.
- **+** Role changes take effect at next login (claims re-read) — standard for claim-driven auth.
- **+** `:member` is the implicit baseline; customers need no IdP config burden.
- **−** Hard dependency on the IdP being configured to issue role claims; misconfiguration is fixed at the IdP (re-issue claims, affected user re-logs in), not in the app. Mitigated by the mix-task bootstrap.
- **−** Roles are not live-editable from inside the app; an operator needing a role change waits for an IdP admin and a re-login. Acceptable for a small internal operator set.
- **−** `local_login: :dev_only` means production bootstrap requires the flip-ceremony (SSH + config change + restart). Accepted for a small internal system where shell access is already the trust boundary.
- **−** The per-login env-var emergency bootstrap (SF-1) was dropped; consumers in headless/container deployments without shell access must bootstrap via deployment-time mix task before serving traffic.
