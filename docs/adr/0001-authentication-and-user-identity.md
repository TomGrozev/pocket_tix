# ADR-0001: Authentication and user identity

## Status

Accepted

## Context

PocketTix is an offline, internal-network ticketing app whose operators and customers authenticate via a single external OIDC Identity Provider. PocketTix is the OIDC Relying Party only — it does not host or operate the IdP. The chosen auth approach must support authorization-code + PKCE login, OIDC discovery, id_token/JWKS validation, userinfo, and an offline deployment where no outbound internet is required at runtime (IdP config/JWKS supplied statically). Identity integrity matters because operators are recorded in an audit log.

PocketTix consumes Blank (`github.com/TomGrozev/blank`) as a library dependency. Blank provides the auth framework — but as built, Blank is **strategy-agnostic**: `ueberauth` is Blank's hard dep, while the specific OIDC strategy (`ueberauth_oidcc`) is a **host-added optional dep**, not bundled. Blank supports both local login (config-gated) and ueberauth strategies; both populate one unified `blank_users` table. This ADR records PocketTix's authentication and identity decisions on top of Blank's as-built surface.

## Decision

1. **OIDC via ueberauth + ueberauth_oidcc.** Blank depends on `ueberauth` (v0.10.8) as its auth framework — the router macro, callback controller, and `%Ueberauth.Auth{}` result struct are wired against it unconditionally. PocketTix adds `ueberauth_oidcc` as its own dep (the OIDC strategy wrapping the OpenID-Certified `oidcc` engine) and configures it via standard ueberauth config (`config :ueberauth, Ueberauth, providers: [...]` and `config :ueberauth_oidcc, :issuers, [...]`). Blank never references a specific strategy module from its own lib code. This keeps Blank reusable across OIDC, Google, GitHub, etc., and gives PocketTix the OpenID-Certified `oidcc` engine via `ueberauth_oidcc`. PKCE, discovery, JWKS caching, id_token validation, and userinfo all come from `oidcc` via the strategy.

2. **Identity keyed on `(provider, external_uid)` with surrogate `User.id`.** External identity = composite `(provider, auth.uid)` where `provider` is the ueberauth provider atom (stringified on disk) and `auth.uid` is the OIDC `sub` claim. Internal foreign keys reference the surrogate `User.id` (DB-generated), decoupling internal references from the external identity. `email` and `name` are mutable display fields, refreshed from claims on each login, never used as identity keys. No identity-linking across providers in this phase — each `(provider, external_uid)` produces its own row. A unique index on `(provider, external_uid)` enforces the external key; a unique index on `email` filtered to `provider IS NULL` enforces local-login uniqueness.

3. **Unified `blank_users` table.** Operators and customers are the same entity (`User`), distinguished by role, not by separate tables. Local-login users (`provider: nil`, `hashed_password` set) and ueberauth users (`provider` set, `hashed_password: nil`) coexist in one table; nullability is the discriminator. `blank_audit_logs` references a single `user_id` FK → `blank_users` — no dual actor-FK, no separate admin entity.

4. **`current_user` assign.** Blank's auth plug populates `:current_user` (not `:current_admin`). The audit context, layout header, profile page, and all consumers read `:current_user`. PocketTix extends this with a `current_scope` assign (ADR-0003) layered on top.

5. **Session lifetime: 30-day absolute + 4-hour idle, enforced on the server-side token row.** Blank's `fetch_current_user` validates both `inserted_at > now - absolute_lifetime` and `last_activity_at > now - idle_timeout` on each request; if either fails, the session is invalidated (token deleted, session dropped, `:current_user` set to nil). `inserted_at` serves as the issuance timestamp (no separate `issued_at` column). PocketTix configures `config :blank, auth: [absolute_lifetime: {30, :days}, idle_timeout: {4, :hours}]`. The idle timeout is the unattended-station safeguard on the internal network; the absolute cap bounds zombie sessions across long-dormant staff.

6. **L1 logout: RP-side clear only.** `Blank.Plugs.Auth.log_out/1` emits `accounts.logout`, zeros the session, deletes the server-side token row, and redirects to the login page. It does NOT redirect to the IdP's `end_session_endpoint`. Rationale: single-IdP internal-network context; the idle/absolute caps are the actual safeguards against rebound-in-without-password on abandoned machines; `ueberauth_oidcc`'s RP-initiated logout URL stays available on the call path if a future deploy wants it (L2/L3), but no decision here forecloses or requires it.

7. **No remember-me.** Blank ships a remember-me cookie mechanism (60-day signed cookie + login checkbox), but PocketTix does not render the checkbox or set the cookie. The remember-me cookie is a separate mechanism from the server-side token lifetime — it does not bypass the idle/absolute checks, which run on every request regardless of how the token was restored. PocketTix opts out because operators are a handful of trusted internal staff and OIDC re-login (not cookie persistence) is the sole authn gate; the idle timeout is the unattended-station control. (Flagged for review: the as-built shows remember-me is compatible with the idle/absolute controls since they run on the token row, not the cookie — so the original "no remember-me because it defeats idle" rationale is weakened. The default posture remains no-remember-me for UX reasons, but this is a soft decision.)

## Alternatives considered

- **OIDC RP library**: `oidcc` + `oidcc_plug` (direct, code generator, inline config) vs `assent` (broader OAuth, solo-maintained, not OpenID Certified, no JWKS cache) vs `ueberauth` + `ueberauth_oidcc` (standardized result struct, provider-agnostic abstraction, no code generator). Chose ueberauth + ueberauth_oidcc for the abstraction layer and standardized `%Ueberauth.Auth{}` result struct; the OpenID-Certified `oidcc` engine comes via `ueberauth_oidcc`. Blank's posture (strategy-agnostic, `ueberauth` hard / `ueberauth_oidcc` host-added) is recorded in Blank's own ADR-0005 (`deps/blank/docs/adr/0005-unified-identity-and-ueberauth-auth.md`).
- **Identity key**: `email` (no OIDC stability guarantee; recycling breaks audit continuity) vs bare `sub` (issuer-scoped; collides with a second provider) vs composite `(provider, sub)` + surrogate `User.id` (chosen).
- **Session lifetime**: no cap (zombie sessions) vs absolute-only (inconvenient for active staff) vs absolute + idle (chosen). Idle protects unattended stations; absolute bounds dormant staff.
- **Logout**: L1 (RP-side only) vs L2/L3 (RP-initiated IdP logout). L1 chosen for single-IdP internal-network context; idle/absolute caps are the real safeguard.
- **Remember-me**: shipped by Blank, compatible with idle/absolute (they run on token row, not cookie). PocketTix opts out for UX posture; soft decision, flagged for review.

## Consequences

- **+** Single OIDC engine (`oidcc` via `ueberauth_oidcc`) with provider-agnostic abstraction; adding a second provider later touches strategy config, not identity/session core.
- **+** Audit integrity holds across email changes and provider additions: same person → same `(provider, sub)` → same `User.id`.
- **+** Internal FKs (`user_id`) are stable even if external identity is re-keyed or an IdP is migrated.
- **+** Idle/absolute session caps enforced server-side on every request — the actual unattended-station safeguard.
- **+** One unified `User` table; no dual actor-FK in audit logs; operators and customers share an identity model.
- **−** PocketTix must add `ueberauth_oidcc` as its own dep and configure ueberauth providers (Blank doesn't bundle the strategy).
- **−** `sub` is opaque; a DBA reading an audit row sees `user_id=17`, not `alice@example.com` — mitigated by snapshotted actor display name/email at audit-write time (ADR-0004).
- **−** No identity-linking across providers — a second provider for the same human creates a second `User` row. Accepted for this phase.
- **−** No remember-me means operators re-authenticate via OIDC after idle/absolute expiry. Accepted for a small internal operator set.
- **−** Offline/static IdP config requires an `Oidcc.ProviderConfiguration.Worker` started in the supervision tree, referenced by atom name (config indirection vs `oidcc_plug`'s inline option). Accepted in exchange for the ueberauth abstraction.
