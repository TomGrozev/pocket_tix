# ADR-0002: User identity is keyed on (provider, sub) via auth.uid

## Status

Accepted

## Context

PocketTix authenticates all of its users (operators and customers alike) via a single external OIDC Identity Provider through ueberauth (ADR-0001). Every login returns a ueberauth result whose `auth.uid` is, for the OIDC strategy, the OIDC `sub` claim. We need a stable identity key to (a) match a returning login to an existing User row, (b) key the audit log and all internal foreign keys, and (c) remain correct if a second auth provider is ever added — which is the explicit rationale ADR-0001 chose ueberauth for. OIDC guarantees `sub` is stable and unique within an issuer but makes no such guarantee for `email` (which may change, be recycled, or be absent depending on granted scopes).

## Considered Options

1. **`email` as the identity key** — human-readable, convenient for audit display. Rejected: OIDC gives no stability guarantee; an email change breaks audit continuity (same person, two keys) and recycling lets a different person inherit an audit history; email may not be returned at all depending on scopes/userinfo. Violates the brief's "audit keyed to the identity OIDC gave us" with integrity that matters.
2. **bare `sub` (`auth.uid`) as the identity key** — stable within an issuer. Rejected on its own: `sub` is issuer-scoped, so `sub=42` at IdP-A and `sub=42` at IdP-B are different people. Keying on bare `sub` would silently collide the moment a second provider is added — directly undermining ADR-0001's provider-flexibility rationale.
3. **composite `(provider, sub)` as the external key + local surrogate `User.id` for internal FKs + `email`/`name` as mutable display fields** — chosen.

## Decision

Key the external identity on the composite `(provider, auth.uid)`, where `provider` is the ueberauth provider atom and `auth.uid` is the OIDC `sub`. Maintain a local surrogate primary key `User.id` (DB-generated) used for all internal foreign keys (audit log, order ownership, etc.), decoupling internal references from the external identity. Cache `email` and `name` from claims on each login as mutable display fields; never use them as identity keys. Operator vs customer is a role distinction on the User entity, not a separate identity.

## Consequences

- **+** Audit integrity holds across email changes and provider additions: the same person always maps to the same `(provider, sub)` and hence the same `User.id`.
- **+** Adding a second auth provider later (ADR-0001's rationale) requires no identity-model change — a new provider just produces a new `(provider, sub)` namespace.
- **+** Internal FKs (`user_id`) are stable even if the external identity is ever re-keyed or an IdP is migrated, because they reference the surrogate, not the external key.
- **−** `sub` is opaque, so a DBA reading an audit row sees `user_id=17`, not `alice@example.com` — mitigated by snapshotting the display name/email at audit-write time (a later ADR detail).
- **−** Composite lookup `(provider, sub)` is slightly more involved than a single-column key; mitigated by a unique index on `(provider, external_uid)` and the surrogate id for all hot-path FKs.
