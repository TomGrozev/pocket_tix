# PocketTix — Context

> Glossary for the PocketTix domain. Single-context repo: this file plus `docs/adr/`.

## Glossary

**User** — an authenticated internal-org member; the umbrella entity PocketTix keys on `(provider, auth.uid)` with a local surrogate id, distinguished from other Users by role.
_Avoid_: confusing with attendees, who are ticket-holder data (not authenticated system users).

**Operator** — a User whose role grants platform-administration permissions at some scope; collectively the System Admin, Org Manager, Payment Manager, and Event Manager roles.
_Avoid_: using "Operator" as the entity name — the entity is User; "manager" alone (ambiguous with the X-Manager role names).

**Customer** — a User whose role permits customer-portal buying actions.
_Avoid_: confusing with attendees.

**Relying Party** — PocketTix's role in OIDC: the client that delegates operator/customer authentication to an external IdP. PocketTix is RP only.
_Avoid_: assuming PocketTix hosts or operates an IdP — it does not.

**IdP** — the external OIDC Identity Provider that PocketTix delegates login to.
_Avoid_: reasoning about token strategy or IdP internals beyond a normal RP's concerns.

**sub** — the OIDC subject identifier: opaque, stable, unique within an issuer. Mapped to ueberauth's `auth.uid` and used (composited with the provider) as the external identity key for a User.
_Avoid_: using `email` as the identity key — it has no OIDC stability guarantee.

**role claim** — an OIDC claim (issued by the IdP) whose values PocketTix maps to internal roles; the authoritative source of a User's roles, read on each login.
_Avoid_: assuming PocketTix grants roles locally — it does not; roles come from the IdP.

**Organisation** — the multi-tenancy unit in PocketTix: a group that runs one or more Events and owns its catalog, orders, and Payment Managers.
_Avoid_: "tenant" (implementation jargon); "org" in prose (spell it out).

**Event** — a ticketed occasion an Organisation runs; a scope dimension for operator permissions. Its catalog/data internals are owned by chunks B/C.
_Avoid_: confusing with a logging/system "event."

**scope** — the dimension a permission ranges over in PocketTix's authz model: one of system, org, event, or self. A permission check is `can?(user, :action, scope)`.
_Avoid_: "scope" for other meanings — qualify as "permission scope" if ambiguous.

**System Admin** — an operator-tier User with system scope; may perform any action across all Organisations. The role bootstrapped via `mix blank.user.new --roles system_admin` (ADR-0002).
_Avoid_: "admin" alone (ambiguous with Org Manager).

**Org Manager** — an operator-tier User with org scope over one or more Organisations; manages their org(s)' catalog and events, sells/voids orders within them, assigns Event Managers.
_Avoid_: confusing with System Admin (cross-org) or Event Manager (event-scoped).

**Payment Manager** — an operator-tier User with org scope over one or more Organisations, restricted to payment actions (confirm payments, refund confirmed orders, payment reports).
_Avoid_: "payment confirmer" (renamed; the role now also refunds).

**Event Manager** — an operator-tier User with event scope over one or more Events within an Organisation; manages their assigned events' catalog, sells/voids orders for their events.
_Avoid_: confusing with Org Manager (org-wide) or System Admin (system-wide).

**Order** — the entity a sale creates; the subject of chunk A's order-actions (`sell`, `void_order`, `confirm_payment`, `refund_order`, `cancel_own_order`, `place_order`, `view_own_orders`). A's `can?` gates who may act on one; the Order's internals (entity shape, state machine, line items, pricing) are owned by chunk D.
_Avoid_: conflating "Order" with "ticket" or "reservation" — those are chunk B/D internals.


**Audit Event**: a durable, append-only record of a sensitive or mutating action, written by `Blank.Audit` into the `blank_audit_logs` table within the same Ecto transaction as the audited action. Each event records the actor (a `User.id` plus snapshotted display name and email per ADR-0001 opacity mitigation), the action as a namespaced string, an entity reference, `before`/`after` in the `extra` jsonb map, the request IP, and a timestamp. Audit Event review is restricted to System Admin (ADR-0003).
_Avoid_: conflating an Audit Event with the audited action's own domain state (it is the record of the action, not the action itself); or with application logs / telemetry (those are operational, not authoritative history).
