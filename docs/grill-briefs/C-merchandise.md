# Grilling Brief — C. Merchandise

## What this grilling session is
This grilling session covers PocketTix's merchandise scope: the merch catalog (items and variants), stock management, reservation/hold semantics, and low-stock surfacing. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- Catalog: merch item, variants (size/colour/etc.), price.
- Inventory/stock: on-hand counts, decrement rules, low-stock surfacing, "view available merch" behaviour.
- Reservations: what "reserve" means operationally — a hold on stock pending payment/pickup, the hold-expiry window, conversion to a sale, cancellation, and restock after release.

## In scope for this grilling
- MerchItem and Variant data model (how variants relate to items, attribute structure, pricing at item vs variant level)
- Stock-on-hand model and decrement/restock rules (counter-based? per-variant? what happens on restock?)
- The reservation/hold model for merch (what "reserve" means, hold-expiry window, conversion to sale, cancellation, restock)
- Hold-expiry window and its computation (fixed duration? configurable? per-event?)
- Low-stock surfacing (threshold model, how low-stock is surfaced to operators)
- The "view available merch" query behaviour (what counts as available: on-hand minus holds?)
- Damages/loss handling (in or out of scope, and rules if in)

## Out of scope for this grilling (do NOT get drawn in)
- Order/payment state machine → chunk D (C only exposes reserve/commit/release/stock ops)
- Ticket capacity → chunk B
- Who may edit catalog → chunk A
- UI for merch management → chunk F
- Reporting queries over merch data → chunk E

## Seam contract — what this chunk assumes from the other chunks
- Merch lines and stock holds are produced and released via the same Line-item contract owned by chunk D, exposing `reserve`, `commit`, `release`, `stock_on_hand`.
- C decides the underlying stock mechanism and hold semantics; D decides order-level timing (when reserve/commit/release are called).
- C assumes chunk A defines an Operator identity for audit purposes; C does not decide authentication.

## What this chunk exposes to the other chunks
- `reserve`/`commit`/`release`/`stock_on_hand` operations against merch variants (the Line-item contract, consumed by chunk D)
- The reservation/hold shape (schema/struct) so chunk D can manage hold lifecycles
- Low-stock thresholds/values for surfacing (consumed by chunk F for UI alerts and chunk E for reports)
- The MerchItem and Variant schemas (consumed by F for catalog UI and E for reports)

## Open questions to force during grilling
- Exact meaning of "reserve merch": hold pending payment? Hold pending pickup at event? Both? These are different semantics — decide which applies in PocketTix.
- Hold-expiry window and rule: is it a fixed duration (e.g. 15 minutes, 1 hour)? Configurable per-event? Per-operator? What happens when it expires — automatic restock?
- Stock decrement timing: is stock decremented at reserve-time (hold reduces available immediately) or commit-time (only on payment confirmation)? This is a MECHANISM decision — D decides the order-level timing, but C decides whether the mechanism supports both.
- Variant model granularity: how are variants represented? One MerchVariant row per physical variant (S-Red, M-Red, S-Blue, ...)? Or a more flexible attribute model? Evaluate for simplicity vs future-proofing.
- Low-stock threshold model: fixed number (e.g. 5 units)? Percentage of total? Configurable per item? Where is the threshold stored?
- Restock-on-release rules: when a hold expires or an order is voided, is stock automatically restored? Is there a delay? Is there operator intervention?
- Damages/loss handling: is there a "write off" concept (stock reduced without a sale)? In or out of scope?
- Can an item have variants that are optional (some items have no variants, some have size, some have size+colour)? How is this modeled?
- Stock reservations: can multiple concurrent holds exist on the same variant? What happens if stock runs out while holds are active — first-come-first-served on commit, or some other rule?

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide another chunk's internals (order state, tickets, UI, auth).
- Cite constraints from PocketTix context above when a decision trades off against them (offline, <500 attendees, no scanning, manual confirmation, no internet).
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

PocketTix depends on Blank as a library. For this chunk:

### Blank provides
- **CRUD admin UI** for MerchItem and Variant: derive `Blank.Schema`; define `Blank.AdminPage` modules.
- **Currency field** for merch pricing.
- **CSV export** of merch/inventory via `Blank.Exporters.CSV`.
- Per-page **stats** via `stat_query/2` for simple counts (e.g. total stock) — but the low-stock *threshold model* and *surfacing rules* are domain (see below).
- Admin chrome — see chunk F.

### PocketTix owns (domain — unaffected by Blank)
- MerchItem / Variant Ecto schemas, variant model granularity.
- Stock-on-hand model, decrement / restock rules.
- Reservation / hold semantics, hold-expiry window.
- Low-stock threshold model and surfacing (Blank's stat_query is too simple for this).
- Damages / loss handling.
- The reserve / commit / release / stock_on_hand Line-item contract (consumed by chunk D).

The grilling questions are all domain; Blank only supplies the catalog CRUD surface.
