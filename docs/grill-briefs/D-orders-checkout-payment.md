# Grilling Brief — D. Orders, Checkout & Payment Confirmation

## What this grilling session is
This grilling session covers PocketTix's orders, checkout, and payment-confirmation scope: the cart supporting mixed ticket + merch line items, the order/payment state machine, hold-vs-commit timing, payment methods (cash and bank transfer), confirmation audit, and receipts. It draws on the alf.io pattern study for prior art on reservation, payment, and finalization design. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- Cart supporting mixed ticket + merch line items; OWN the Line-item contract (the seam) and decide hold-vs-commit timing for capacity and stock.
- Order/payment state machine: pending_payment → confirmed (manual confirm by a role from chunk A) → released/void; reserve-only orders and their hold lifecycle (links via the contract to chunk C).
- Payment methods: cash and bank transfer; how a bank transfer is matched/confirmed manually later; the evidence/audit captured per confirmation.
- Receipts/record issuance on confirmation; voids and refunds with audit (operator identity from chunk A).

## In scope for this grilling
- The Order and OrderLine data model (schemas, relationships, state fields)
- The Line-item contract exposed to B and C (reserve/commit/release + availability reads) — D owns this contract
- The order state machine and transitions (exact states, triggers, guards)
- Hold-vs-commit TIMING (this chunk decides WHEN reserve/commit/release fire — e.g. reserve at order-create, commit at payment-confirm)
- Payment method representation (cash, bank transfer — reference alf.io Pattern 4 for custom-named offline methods, simplified)
- The per-confirmation audit/evidence (what is recorded when a payment is confirmed)
- Receipt issuance rules (printable? emailable? offline constraint: email only via LAN SMTP relay or omitted)
- Void/refund semantics with audit (what happens to capacity/stock, what is recorded)

## Out of scope for this grilling (do NOT get drawn in)
- Ticket lifecycle internals → chunk B (D just calls B's reserve/commit/release)
- Merch inventory internals → chunk C (D just calls C's reserve/commit/release)
- Which roles may confirm/void → chunk A (D just calls `can?(operator, :confirm_payment)` etc.)
- UI of the confirmation queue → chunk F
- Reporting queries over order data → chunk E

## Seam contract — what this chunk assumes from the other chunks
- Chunk A gives an `Operator` with permission checks (`can?(operator, :confirm_payment)`, `:void`, `:refund`) and an audit-log write entry point.
- Chunks B and C give `reserve`/`commit`/`release` and `available_capacity`/`stock_on_hand` operations via the Line-item contract.
- D does NOT decide ticket or merch internals — it only decides when to call the contract operations.

## What this chunk exposes to the other chunks
- The Line-item contract (reserve/commit/release + availability reads) to B and C — this is the central seam
- The Order and OrderLine schema with its state machine (consumed by F for UI and E for reports)
- The receipt artifact shape to F and E (what is produced on confirmation)
- The payment-method enum/set (consumed by F for UI selection and E for reconciliation reports)

## alf.io reference (read before grilling)
Read `/Users/user/Documents/Projects/pocket_tix/docs/research/alfio-patterns.md` before grilling. Treat each candidate pattern in that note as a prompt, deciding per pattern: adopt / adapt / reject, with rationale against PocketTix's scope.

Most relevant patterns:
- **Pattern 2** — Reservation-with-hold: SIMPLIFY alf.io's 12 order states to ~4. Decide what the minimal state set is for PocketTix (pre-event, manual confirmation, offline).
- **Pattern 3** — Payment deadline with business-day awareness: decide whether to keep a payment deadline concept or simplify (offline, manual confirmation — do deadlines matter?).
- **Pattern 4** — Custom offline payment methods: adopt in simplified form for single-tenant use. Cash and bank transfer; is the set extensible or fixed?
- **Pattern 6** — Finalization in a separate transaction with retry: translate to Elixir-native concepts (Oban job? GenServer? or just synchronous in the confirm action?). Not Spring.
- **Pattern 8** — Separate Transaction entity: adopt in simplified form. What statuses does the transaction have? How does it relate to the order?

For each: state adopt/adapt/reject with one-line rationale against PocketTix constraints.

## Open questions to force during grilling
- Exact order states and transitions: target ~4 states, not 12. Enumerate them. What triggers each transition? What guards apply?
- Hold-vs-commit timing: reserve at order-create, commit at payment-confirmation? Is transient oversell allowed between reserve and commit (e.g. two orders reserve the last ticket simultaneously)? How does this interact with B and C's capacity/stock models?
- Bank transfer matching: how does an operator match a bank transfer to an order? Customer reference code? Manual lookup by amount/date? What evidence is captured?
- Cash handling: is cash "confirmed" immediately at order-create (tendered) or is there a separate confirmation step? How does this affect the state machine?
- What evidence is captured per confirmation: operator identity, timestamp, payment method, amount, reference code (bank transfer), any notes?
- Void rules: can any order be voided? Only pending-payment? Only confirmed? Does void restore capacity/stock? What audit is recorded?
- Refund rules: is refund a separate state or a transition from confirmed? Does it restore capacity/stock? Is it operator-initiated only?
- Line-item contract: can an order hold both ticket and merch lines simultaneously? Is a "mixed hold" (some lines reserved, some committed) allowed, or must all lines transition together?
- Receipts: are they printable (HTML rendered for print)? Emailable (offline constraint: only via LAN SMTP relay)? Both? Neither (just a DB record)?
- Payment deadline: is there a deadline by which payment must be confirmed? What happens when it expires (auto-void? operator action?)? Or is this unnecessary for offline/manual workflows?

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)
- An explicit adopt/adapt/reject table for each alf.io pattern in the note, with one-line rationale, included IN the relevant ADR (not a separate file)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide ticket or merch internals (B/C), auth internals (A), or UI (F).
- Cite constraints from PocketTix context above when a decision trades off against them (offline, <500 attendees, no scanning, manual confirmation, no internet).
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

PocketTix depends on Blank as a library. For this chunk:

### Blank provides
- **Audit logging** via `Blank.Audit` — payment confirmation, void, refund all audited through `Blank.Audit.log!` / `Blank.Audit.multi` (transactional, matches ADR-0007). The per-confirmation evidence (operator, timestamp, method, amount, reference) is recorded as Blank audit params/fields. See chunk A's ADR-0007 reframe.
- **Component library** (`Blank.Components` — table, modal, flash, page_table) for the confirmation-queue UI and order-list surfaces.
- **CSV export** of orders via `Blank.Exporters.CSV`.

### PocketTix owns (domain — unaffected by Blank)
- Order / OrderLine Ecto schemas and the order state machine (~4 states).
- The Line-item contract OWNERSHIP (D owns reserve/commit/release + availability reads consumed by B/C) — D decides WHEN these fire.
- Hold-vs-commit timing.
- Payment methods (cash / bank transfer), bank-transfer matching, confirmation evidence shape.
- Receipts: **Blank has NO PDF export** (only CSV + QR). Receipts are custom in PocketTix — printable HTML (matches the brief's offline lean). Note for chunk F.
- Void / refund semantics and their effect on capacity / stock.

Note: Blank's audit captures generic CRUD actions automatically; PocketTix's domain actions (confirm_payment, void_order, refund_order) are logged via `Blank.Audit.log!` with custom action strings (prefixed per Blank's convention, e.g. `app.confirm_payment`).
