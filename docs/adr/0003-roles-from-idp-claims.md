# ADR-0003: Roles are IdP-claim-driven, with an env-var emergency bootstrap

## Status

Accepted

## Context

PocketTix authenticates every user (operators and customers) via a single external OIDC IdP through ueberauth (ADR-0001); user identity is keyed on `(provider, sub)` with a surrogate `User.id` (ADR-0002). We must decide where roles come from. The brief lists a chicken-and-egg: roles distinguish operators from customers, but assigning the first operator's role requires an existing operator. Because authentication is already IdP-dependent (no local-password backdoor — OIDC is the only login method), sourcing roles from the same IdP adds no new runtime failure mode; the only residual risk is one-time IdP misconfiguration of role claims.

## Considered Options

1. **Seed a `(provider, sub) -> role` mapping, no backdoor** — pre-assign the first manager's role to a known identity; applied on first login. Solves bootstrap without a second auth mechanism, but requires reading the admin's `sub` from the IdP ahead of time, and makes the app (not the IdP) the role source of truth thereafter.
2. **Local-password backdoor admin** — a User who authenticates outside OIDC. Rejected: violates "Auth = OIDC as a login method," adds a second auth mechanism (attack surface + maintenance), standing security smell.
3. **Roles from IdP claims (pure)** — the IdP issues a role claim; PocketTix maps claim values -> roles, no local assignment, no in-app bootstrap. Elegant and single-source-of-truth, but if the IdP isn't configured to issue role claims, no one has any role and the system can't self-rescue.
4. **Roles from IdP claims + env-var emergency bootstrap** — chosen. Claims are authoritative in steady state; an opt-in environment variable (set by the system admin) defines an emergency `(provider, sub)` identity that can be granted manager only while zero managers exist, self-healing once the IdP is fixed.
5. **First-login-wins auto-elevation** — rejected: "first" could be anyone; only safe behind an allow-list, which collapses back into a seed/config mechanism.

## Decision

Roles are **IdP-claim-driven**. On each login, the user's roles are overwritten by the claim-derived role set (mapped via a static claim-value -> internal-role table, defined in a later ADR) — the IdP is the authoritative single source of truth. A login that yields no operator-tier role gets the default `customer` role (subject to confirmation in the role-list ADR). PocketTix holds **no local role-management action**: granting or changing a role is done at the IdP, not in the app.

**Emergency bootstrap (opt-in):** an environment variable (set by the system admin; unset by default) names an emergency `(provider, sub)` identity. On each login, after claim-sync, **if zero users system-wide hold the manager role and the logging-in identity matches the env-var identity**, that user is granted manager for the session (and the grant is persisted so the manager count updates). This is a **per-login conditional**, not a one-time persisted grant, so it is **self-healing**: the moment the IdP is configured to issue manager claims to anyone, the zero-managers condition becomes false and the emergency never fires again — reverting to pure claim-driven operation with no residue. When the env var is unset, no emergency fallback exists.

Any emergency grant is audited as a distinct action (`:emergency_manager_grant`) keyed to `User.id`.

## Consequences

- **+** Single source of truth for roles lives in the org's existing IdP governance; no in-app role-management UI or "manage operators" action is needed (the manager role's local permission set correspondingly shrinks — finalized in the permission-matrix ADR).
- **+** No local-password backdoor; auth stays OIDC-only (brief-respecting). No new runtime failure mode beyond the login dependency that already exists.
- **+** The bootstrap chicken-and-egg is resolved without compromising IdP authority: the env-var escape hatch only fires in the true dead-state and self-heals.
- **+** Role changes take effect at next login (claims re-read) — standard for claim-driven auth, no surprise.
- **-** Hard dependency on the IdP being configured to issue role claims; misconfiguration is fixed at the IdP (re-issue claims, affected user re-logs in), not in the app. Mitigated by the env-var escape hatch and by logging/alerting when zero managers exist.
- **-** Roles are not live-editable from inside the app; an operator who needs a role change waits for an IdP admin and a re-login. Acceptable for a small internal-org operator set.
- **-** The per-login "zero managers" check adds a small query to the login path (trivial for a small operator set).

## Reframe note (Blank posture)

The emergency bootstrap machinery (per-login conditional grant when zero users hold the `:system_admin` role and the logging-in identity matches an env-var-specified emergency identity; self-healing once IdP claims grant `:system_admin` to anyone) migrates to Blank as generic mechanism. Because `:system_admin` is a Blank built-in role (ADR-0008), the bootstrap needs NO role-atom parameter from PocketTix — only the env-var config for the emergency `(provider, sub)` identity. The audit event `app.emergency_manager_grant` migrates to a Blank built-in (lean: `accounts.bootstrap_grant`). ADR-0003's design rationale (IdP stays authoritative; emergency is opt-in, self-healing, per-login conditional) is unchanged — only its implementation location moves to Blank, and its role-atom parameter vaporizes because the role is built-in.
