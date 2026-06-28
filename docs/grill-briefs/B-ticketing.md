# Grilling Brief — B. Ticketing

## What this grilling session is
This grilling session covers PocketTix's ticketing scope: events, ticket categories/tiers, capacity models, the ticket artifact itself, and the ticket lifecycle. It draws on the alf.io pattern study for prior art on capacity and reservation design. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- Event, ticket category/tier, pricing, and capacity (per category and per event) tracked entirely locally.
- What a sold ticket IS here — since there's no scanning in PocketTix: the artifact produced for the buyer (DB record + unique code + printable/emailed receipt that some external door system MAY later honour), and whether it's issued at sale time or at payment confirmation (cross-ref chunk D seam).
- Cancellations, refunds, transfers, name-change rules — in or out, and the rules.

## In scope for this grilling
- The Event and TicketCategory/Tier data model
- The capacity model (counter vs pre-created rows — THIS is the key decision, reference alf.io Pattern 1)
- The ticket instance/artifact shape (DB record, unique code, any printable/rendered representation)
- The ticket lifecycle (free/reserved/sold/issued/void/etc. — the states a ticket moves through)
- Issuance timing rules (sale-time vs confirmation-time)
- Cancellation, refund, transfer, name-change scope and rules
- Capacity concurrency (row-level locking? counter with optimistic locking? for <500 attendees, is overkill possible?)

## Out of scope for this grilling (do NOT get drawn in)
- Order/payment state machine → chunk D (B only exposes reserve/commit/release capacity ops)
- Merch inventory model → chunk C
- Who is allowed to edit the catalog → chunk A
- UI for catalog management or ticket rendering → chunk F
- Reporting queries over ticket data → chunk E

## Seam contract — what this chunk assumes from the other chunks
- Ticket capacity and ticket lines are produced and decremented/confirmed via a Line-item contract owned by chunk D, exposing `reserve`, `commit`, `release`, `available_capacity` to the rest of the system.
- B decides the underlying capacity MECHANISM (counter vs pre-created rows, locking strategy); D decides the order-level timing of when those ops are called.
- B assumes chunk A defines an Operator identity for audit purposes; B does not decide authentication.

## What this chunk exposes to the other chunks
- The `reserve`/`commit`/`release`/`available_capacity` operations against ticket categories (the Line-item contract, consumed by chunk D)
- The ticket instance/artifact shape (so chunk F can render it and chunk E can report on it)
- The Event and TicketCategory/Tier schemas (consumed by F for catalog UI and E for reports)
- The capacity model and its guarantees (e.g. "oversell is impossible" or "transient oversell is allowed but bounded")

## alf.io reference (read before grilling)
Read `/Users/user/Documents/Projects/pocket_tix/docs/research/alfio-patterns.md` before grilling. Treat each candidate pattern in that note as a prompt, deciding per pattern: adopt / adapt / reject, with rationale against PocketTix's scope.

Most relevant patterns:
- **Pattern 1** — Pre-created ticket rows with row-level locking: decide whether to pre-create one row per ticket or use a counter. Evaluate for <500 attendees, offline, single-computer.
- **Pattern 2** — Reservation-with-hold: how tickets are held during an order lifecycle, hold expiry, and release. B provides the mechanism; D decides the timing.
- **Pattern 5** — `TO_BE_PAID` ticket status: whether a ticket has an intermediate state between "reserved" and "sold" or whether that lives entirely in the order state machine (chunk D).
- **Pattern 8** — Separate Transaction entity: decide whether the ticket references a transaction/order (for audit linkage). The transaction itself lives in D; B decides only the reference.

For each: state adopt/adapt/reject with one-line rationale against PocketTix constraints.

## Open questions to force during grilling
- Capacity model: counter (simple `tickets_remaining` integer) vs pre-created rows (one DB row per ticket seat) — decide. Justify for <500 attendees, offline, single-computer. What concurrency guarantees are needed?
- The ticket's buyer-facing artifact: is it a printable code (QR/barcode), a printable receipt (text-based), a PDF, or just a DB record the operator can look up? Offline constraint: no email delivery unless LAN SMTP relay exists. What does the buyer actually receive?
- Issuance timing: is a ticket "issued" (buyer-facing artifact created) at sale-time (order create) or confirmation-time (payment confirm)? This is constrained by the Line-item contract with D — decide the mechanism, D decides timing.
- Cancellation rules: can a confirmed ticket be cancelled? Does it restore capacity? What about a pending-payment ticket?
- Refund rules: is there a distinct "refund" concept or is it void + manual cash handling? How does it interact with capacity?
- Transfer rules: can a ticket be transferred to a different buyer/operator? In or out of scope?
- Name-change rules: can the buyer name on a ticket be changed? In or out of scope?
- Ticket states: enumerate the full list. Is it `{reserved, sold, void}` or more? What triggers each transition?

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)
- An explicit adopt/adapt/reject table for each alf.io pattern in the note, with one-line rationale, included IN the relevant ADR (not a separate file)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide another chunk's internals (order state, merch, UI, auth).
- Cite constraints from PocketTix context above when a decision trades off against them (offline, <500 attendees, no scanning, manual confirmation).
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

PocketTix depends on Blank as a library. For this chunk:

### Blank provides
- **CRUD admin UI** for Event and TicketCategory: derive `Blank.Schema` on those Ecto schemas; define `Blank.AdminPage` modules → index/new/show/edit/import/export routes generated. Flop search/filter/pagination included.
- **QR code generation** for ticket artifacts: `Blank.Fields.QRCode` (field) + `Blank.Exporters.QRCode` (export). Directly serves the "ticket buyer-facing artifact" open question.
- **Currency field** (`Blank.Fields.Currency`) for ticket pricing.
- **CSV export** of sold tickets via `Blank.Exporters.CSV`.
- Admin chrome (layout, sidebar nav, component library) — see chunk F.

### PocketTix owns (domain — unaffected by Blank)
- Event / TicketCategory / Tier Ecto schemas and business logic.
- The capacity model (counter vs pre-created rows), locking strategy.
- Ticket lifecycle states and transitions.
- The reserve / commit / release / available_capacity Line-item contract (consumed by chunk D).
- Issuance timing, cancellation / refund / transfer / name-change rules.
- The alf.io pattern adopt/adapt/reject decisions.

The grilling questions in this brief are all domain and are NOT changed by the Blank posture — Blank only supplies the CRUD admin surface and the QR artifact renderer.
