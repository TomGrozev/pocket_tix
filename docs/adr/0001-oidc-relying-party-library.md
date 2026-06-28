# ADR-0001: OIDC Relying-Party library is ueberauth + ueberauth_oidcc

## Status

Accepted

## Context

PocketTix is an offline, internal-network ticketing app whose operators log in via a single configured external OIDC Identity Provider. PocketTix is the OIDC Relying Party only — it does not host or operate the IdP. The chosen auth approach must support authorization-code + PKCE login, OIDC discovery, id_token/JWKS signature validation, userinfo, and an offline deployment where no outbound internet is required at runtime (IdP config/JWKS supplied statically). Identity integrity matters because operators are recorded in an audit log.

## Considered Options

1. **oidcc + oidcc_plug** — Erlang/Elixir OIDC client (OpenID Certified, EEF Security WG maintained, security audited) plus its companion Phoenix plug package. Direct claim access via `Oidcc.Token.t()`; inline `from_manual/5` static config; `mix oidcc_plug.gen.controller` code generator.
2. **assent** — broader OAuth/OIDC identity library (solo-maintained, not OpenID Certified, last release ~12 months stale, no JWKS cache, no token refresh / RP-initiated logout as first-class ops, no plug package).
3. **ueberauth + ueberauth_oidcc** — ueberauth strategy framework plus the actively-maintained `ueberauth_oidcc` strategy (v0.4.2), which wraps `oidcc` directly. Same OpenID-certified `oidcc` engine underneath; adds a standardized `%Ueberauth.Auth{}`/`%Ueberauth.Failure{}` result struct, convention `/auth/:provider` routing, and encrypted-cookie state/CSRF handling. Requires starting an `Oidcc.ProviderConfiguration.Worker` in the supervision tree and referencing it by atom name (config indirection vs `oidcc_plug`'s inline `from_manual/5`); no code generator.

Rejected: `ueberauth_oidc` (single-c) — dormant since Jun 2023, wraps the less-capable `openid_connect` lib, depends on ancient `ueberauth ~> 0.7`.

## Decision

Use **ueberauth + ueberauth_oidcc**. The underlying OIDC engine is `oidcc` (OpenID Certified, audited, foundation-backed) via `ueberauth_oidcc`; ueberauth provides a provider-agnostic abstraction layer and the standardized `%Ueberauth.Auth{}` result struct, keeping the door open to non-OIDC auth providers in future without reworking the session/identity mapping.

## Consequences

- **+** Single, stable result struct (`%Ueberauth.Auth{}`) to map into the Operator record; swapping or adding an auth provider later touches the strategy config and callback, not the Operator/session core.
- **+** PKCE, discovery, JWKS caching, id_token validation, userinfo, and RP-initiated logout all come from `oidcc` via the strategy.
- **−** Config indirection for offline/static deployment: the IdP issuer must be an atom naming an `Oidcc.ProviderConfiguration.Worker` started in the application supervision tree; `from_manual/5` static config is wired at the worker level, not inline in the ueberauth config. This is an extra setup step vs `oidcc_plug`'s inline option, accepted in exchange for the abstraction.
- **−** One extra mapping layer (`%Ueberauth.Auth{}` → Operator) vs reading claims directly from `Oidcc.Token.t()`.
- **−** No mix code generator (`ueberauth_oidcc` has none; `oidcc_plug` does). Routes and callback wiring are written by hand.
- **−** Two extra deps (ueberauth + ueberauth_oidcc) on top of `oidcc`. ueberauth itself is small (only depends on `plug`).


## Reframe note (Blank posture)

The OIDC engine (`ueberauth` + `ueberauth_oidcc`) lives in **Blank** — its auth layer wraps and owns the OIDC Relying-Party wiring. PocketTix does NOT wire ueberauth directly in `PocketTixWeb`; it configures the OIDC provider via Blank config. This ADR's chosen stack is therefore consumed from Blank rather than wired in PocketTix.
