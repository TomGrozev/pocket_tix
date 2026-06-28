# ADR-0004: Multi-tenant, scope-aware permission model

## Status

Accepted

## Context

PocketTix supports multiple organisations (as alf.io does). Flat, role-only permissions (`can?(user, :action)`) cannot express "Org Manager of org 42 but not org 17" — a role alone doesn't say which orgs/events it applies to. Permissions must range over **action × scope**. This reshapes chunk A's seam contract: the permission check exposed to other chunks becomes 3-arg `can?(user, :action, scope)`, and chunk A owns the **scope model** (the dimensions permissions range over) but does not own Organisation or Event entity CRUD — those entities need only to exist as addressable ids, whose internals are other chunks' seams.

## Considered Options

1. **Flat roles, no scoping** — rejected. Cannot express multi-org boundaries; "manager" with no org qualifier grants across all orgs, violating tenancy isolation.
2. **Scope-aware permissions (chosen)** — `can?(user, :action, scope)`; four scope dimensions (system, org, event, self); five roles mapped onto them. Multi-tenancy is first-class in the authz model.
3. **Per-org role assignment in the app (a `user_org_role` DB table)** — would let the app assign "Org Manager of org 42" locally. Conflicts with ADR-0003 (IdP is sole role authority) and re-introduces in-app role management. This is the live alternative for the *scoping* sub-question (how a user gets bound to particular orgs/events), not decided in this ADR.

## Decision

The permission model is **action × scope**, checked via `can?(user, :action, scope)`.

**Scope dimensions** (four):
- `system` — all organisations and events.
- `org` — one or more specific organisations (all events within).
- `event` — one or more specific events (within an organisation).
- `self` — the user's own resources (own orders).

**Roles** (five), each mapped to a scope and an action set (the full matrix is enumerated in a later ADR):

| Role | Scope | Action sketch |
|---|---|---|
| System Admin | system | Any action across all orgs: manage orgs, assign Org Managers, all reports, audit review. The role ADR-0003's emergency bootstrap grants. |
| Org Manager | org (one+) | Manage their org(s)' event + merch catalog, sell/void orders within, org reports, assign Event Managers within their org(s). |
| Payment Manager | org (one+), payment actions only | Confirm payments, refund confirmed orders, payment reports — across their org(s). |
| Event Manager | event (one+) | Manage their assigned events' catalog, sell/void orders for their events, their events' reports. |
| Customer | self | Browse catalog, place/view own orders. |

**Refinements to prior ADRs:**
- ADR-0003's "manager" role is refined to **System Admin** (the highest role; the emergency bootstrap's "zero users hold manager" condition now means "zero users hold System Admin").
- Selling is **folded into Event/Org Manager** — there is no separate Seller role. If a future need arises for sell-but-not-edit-catalog, Seller is carved back out.
- **Void** (cancel a pending order, no money moved) → Event/Org Manager. **Refund** (reverse a confirmed payment, money out) → Payment Manager. The money-flow boundary aligns with the role boundary, preserving segregation-of-duties for non-overlapping roles.

## Consequences

- **+** Multi-tenancy boundary is first-class in the authz model, not bolted on; org/event isolation is enforceable at the permission check.
- **+** Void/refund split aligns the money-flow boundary with the role boundary; SoD holds for non-overlapping operator roles (Event Manager can't confirm; Payment Manager can't sell).
- **−** The permission check is 3-arg; every call site in every chunk must supply the relevant scope. Simpler flat checks are gone.
- **−** How a user gets **scoped** to particular orgs/events is not decided here — this is the open pressure on ADR-0003's "IdP is sole role authority" (the IdP can easily say "Org Manager" but not "Org Manager of org 42"). Resolved in a follow-up ADR.
- **−** Chunk A owns the scope *model* but not Org/Event entity CRUD; coordination seam with chunks B/C/D, which own those entities' internals.


## Reframe note (Blank posture)

The authorization mechanism — the generic `can?(user, :action, scope)` 3-arg check, the role-free scope-binding join-table pattern, and the capability-gate guardrail — is provided by **`Blank.Authorization`** as a generic Blank library feature. This ADR records PocketTix's *instantiation* of that mechanism: the 4 scope dimensions (system / org / event / self) and the 5 roles (System Admin, Org Manager, Payment Manager, Event Manager, Customer).
