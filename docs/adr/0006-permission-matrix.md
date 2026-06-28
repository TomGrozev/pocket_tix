# ADR-0006: Permission matrix — coarse skeleton + deferral protocol

## Status

Accepted

## Context

ADR-0004 locked the role vocabulary (5 roles × 4 scope dimensions) and the `can?(user, :action, scope)` check shape. ADR-0005 locked the app-entered, role-free scope-binding mechanism. This ADR locks the permission matrix itself — the brief's centerpiece ("the core") — which demands every role × every action spelled out with no vague "admin can do everything."

Two layers must be distinguished:
- **The permission framework** — the 5 roles, 4 scopes, the separation-of-duties lines (money-flow boundary), the additive role-composition rule, the `can?` check shape. This is chunk A's own design and is stable.
- **The action vocabulary** — the full list of `:action` atoms that `can?` accepts. This is partly owned by other chunks: chunk B owns what you can do to an Event, chunk C owns what you can do to Merch, chunk D owns what you can do to an Order.

Locking the full fine-grained action vocabulary now would pre-declare chunks B/C/D's action surfaces — violating the seams ("what catalog editing does to ticket/merch data → chunks B/C" is explicitly out of scope). But locking nothing loses the separation-of-duties lines that ARE chunk A's to own (the money-flow boundary: sell/void separate from confirm/refund; no role touches both catalog and money), which the brief's "enumerate every action" mandate expects.

The brief itself names two distinct coarse catalog actions — "create/edit event & merch catalog" — that map to two different chunks (B = events, C = merch). A single coarse `manage_catalog` would wrongly collapse them; inventing finer actions (`create_event` vs `edit_event` vs `set_pricing` vs `manage_ticket_types`) now would pre-declare B/C/D's surfaces.

## Considered Options

1. **Lock the full fine-grained matrix now** — enumerate every conceivable action at fine grain. Rejected: pre-declares chunks B/C/D's action surfaces, violating seams; high rework risk when those chunks design their own action vocabulary.
2. **Lock nothing now — pure framework, defer all actions** — lock only roles/scopes/SoD, defer the entire action list. Rejected: loses the coarse separation-of-duties lines that ARE chunk A's to own (money-flow boundary); the brief's "enumerate every action" mandate unmet; SoD could erode silently as actions are added without a spine.
3. **Hybrid — lock framework + coarse skeleton now, defer finer actions via a protocol** — lock the stable spine (framework + coarse actions the brief names, including the `manage_events` / `manage_merch` split), defer finer-grained actions to their owning chunks via a defined mapping protocol. Chosen.

## Decision

**Lock the permission framework + coarse action skeleton now; defer finer actions to their owning chunks via a protocol.**

### The locked framework

- **5 roles × 4 scope dimensions** (per ADR-0004): System Admin (system), Org Manager (org), Payment Manager (org), Event Manager (event), Customer (self).
- **3-arg permission check**: `can?(user, :action, scope)` where scope ∈ `{:system}` | `{:org, org_id}` | `{:event, event_id}` | `{:self, ...}`. The check requires both the role grants the action AND the user is scope-bound to the target (per ADR-0005).
- **Additive role composition**: an operator role adds to Customer. Every operator inherits Customer's self-scope actions (browse catalog, place own orders, view own orders, cancel own pending order). (Confirmed in grilling.)
- **Separation-of-duties lines** (locked at coarse grain):
  - **Money-flow boundary**: roles that can create/cancel orders (`sell`, `void_order`) cannot move money (`confirm_payment`, `refund_order`), and vice versa. Org Manager and Event Manager can `sell` + `void` but not `confirm` or `refund`. Payment Manager can `confirm` + `refund` but not `sell` or manage catalog.
  - **Catalog ↔ payments**: no role touches both the catalog (`manage_events`, `manage_merch`) and the money (`confirm_payment`, `refund_order`) — except System Admin (see below).
  - **System Admin = break-glass "everything"**: System Admin can perform any action at system scope, including money-moving actions. This recreates the SoD conflict in one person, accepted as the pragmatic trade for a small internal system with few operators (System Admin must be able to run the system in a pinch). System Admin is the role ADR-0003's emergency bootstrap grants.

### The coarse action skeleton (locked)

| Action | Customer | Event Mgr | Payment Mgr | Org Mgr | System Admin |
|---|---|---|---|---|---|
| `browse_catalog` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `place_order` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `view_own_orders` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `cancel_own_order` | ✓ self | ✓ self | ✓ self | ✓ self | ✓ self |
| `manage_events` | — | ✓ event | — | ✓ org | ✓ system |
| `manage_merch` | — | ✓ event | — | ✓ org | ✓ system |
| `sell` | — | ✓ event | — | ✓ org | ✓ system |
| `void_order` | — | ✓ event | — | ✓ org | ✓ system |
| `confirm_payment` | — | — | ✓ org | — | ✓ system |
| `refund_order` | — | — | ✓ org | — | ✓ system |
| `view_reports` | — | ✓ event | ✓ org | ✓ org | ✓ system |
| `manage_orgs` | — | — | — | — | ✓ system |
| `assign_event_manager` | — | — | — | ✓ org | ✓ system |
| `assign_org_manager` | — | — | — | — | ✓ system |
| `assign_payment_manager` | — | — | — | — | ✓ system |
| `review_audit` | — | — | — | — | ✓ system |

A ✓ means the role grants that action at the noted scope. "self" cells on operator rows are the additive Customer inheritance. A — means the role cannot do that action at all. A "✓ org" for Org Manager means Org Manager can do it for orgs they're bound to (per ADR-0005), not all orgs.

### Action definitions (coarse grain)

- **`sell`** — create a new Order on behalf of a customer. The thin permission gate; everything downstream (order contents, inventory hold, pricing, payment recording, finalization) is chunk D's. A gates who may start an order; D implements the order.
- **`void_order`** — cancel a pending order (no money moved). Event/Org Manager.
- **`confirm_payment`** — operator action that moves an order to confirmed (money received). Payment Manager. How payment is recorded (cash vs. bank transfer) is chunk D's; A gates who may confirm.
- **`refund_order`** — reverse a confirmed payment (money out). Payment Manager.
- **`cancel_own_order`** — a customer cancels their own pending order (before payment confirmed, no money moved). Mechanics are chunk D's; the permission is A's.
- **`manage_events`** — create/edit events and their ticket catalog. Internals owned by chunk B; A gates who may do it.
- **`manage_merch`** — create/edit merch catalog. Internals owned by chunk C; A gates who may do it.
- **`manage_orgs`** — create/edit/archive Organisations. System Admin only.
- **`assign_event_manager`** — bind a user as Event Manager to specific events. Org Manager (within their org(s)) or System Admin. Per ADR-0005, the app rejects bindings for roles the user doesn't hold from the IdP.
- **`assign_org_manager`** / **`assign_payment_manager`** — bind a user as Org/Payment Manager to specific orgs. System Admin only. Same IdP-role guardrail.
- **`view_reports`** — view sales/payment reports at the role's scope.
- **`review_audit`** — view the audit log. System Admin only (audit integrity — avoids an operator reviewing their own audited actions).

### The deferral protocol (for finer actions)

Finer-grained actions (`create_event` vs `edit_event` vs `delete_event`, `set_pricing`, `manage_ticket_types`, `manage_stock`, etc.) are added **by the chunk that owns the entity**, mapped onto the role×scope framework, when that chunk surfaces the need:

1. The owning chunk (B for events, C for merch, D for orders) declares its fine-grained action vocabulary.
2. Chunk A maps each new action onto the existing role×scope framework (which roles, at which scope).
3. The matrix grows; the framework (roles, scopes, SoD lines, composition) does not restructure.
4. **Guardrail**: any finer action that crosses the money-flow boundary (e.g., a future "issue refund credit" that turns out to be a merch action) maps to Payment Manager, and the framework absorbs it without restructuring.

## Consequences

- **+** Separation-of-duties lines (money-flow boundary) locked at coarse grain — deferring finer catalog actions cannot erode them, because none of the deferred actions move money (they're all "manage catalog" tier).
- **+** Seam-respecting: chunks B/C/D own their action surfaces; A does not pre-declare them. Rework risk minimized.
- **+** The matrix is a living document with a locked spine — new actions extend it without restructuring the framework.
- **+** Additive composition means operators are also customers; no odd "operator who can't buy a ticket to their own org's event" constraint.
- **−** The matrix is incomplete at this stage; finer actions are deferred and TBD by the owning chunks. The protocol requires each owning chunk to return to A to map its actions — coordination overhead.
- **−** System Admin's "everything" model recreates the SoD conflict in one person. Accepted as break-glass pragmatism for a small system; if it becomes a concern, an assignment-time policy guardrail (not a schema change) can restrict System Admin from day-to-day sell/confirm/refund.
- **−** `manage_events` and `manage_merch` are coarse gates; chunk B/C may surface that some sub-actions need different role assignments (e.g., "set pricing" might warrant Payment Manager involvement) — the protocol handles this, but it may reveal the coarse skeleton is too coarse for some sub-actions.
