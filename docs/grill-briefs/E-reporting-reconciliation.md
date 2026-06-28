# Grilling Brief — E. Reporting & Reconciliation

## What this grilling session is
This grilling session covers PocketTix's reporting and reconciliation scope: sales reports, cash and bank-transfer reconciliation, reservation/hold outstanding reports, capacity-utilization reports, and export formats. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- Sales reports by category (ticket vs merch, by tier/variant), counts and totals.
- Cash reconciliation (drawer vs recorded cash sales) and bank-transfer reconciliation (recorded transfers vs confirmed payments).
- Reservation/hold outstanding report; capacity-utilization report.
- Export (CSV/printable) — data leaves via files, not sync. No internet dependency.

## In scope for this grilling
- The report set (what reports exist, their inputs, their shape)
- The reconciliation model (cash drawer vs recorded, bank transfer recorded vs confirmed)
- Reservation-outstanding and capacity-utilization reports (what they show, what queries they need)
- Export formats (CSV, printable PDF/HTML — note Phoenix can render printable HTML/PDF via existing deps only; no new external services)
- The read-model queries against B/C/D data (E defines WHAT it queries; it does not change B/C/D state)
- Settlement-period concept (per-day? per-event? ad-hoc range?)

## Out of scope for this grilling (do NOT get drawn in)
- Any write to order/payment/ticket/merch state (E is READ-ONLY over B/C/D data)
- UI of reports → chunk F (E defines the data, F renders it)
- Permission to run reports → chunk A (E does not gate access; F or the route does)
- Alf.io reporting (tied to its billing/invoice/VAT system which was explicitly rejected)

## Seam contract — what this chunk assumes from the other chunks
- READ-ONLY access to the order/payment model (chunk D): order states, payment methods, amounts, timestamps, operator IDs
- READ-ONLY access to the ticket domain data (chunk B): events, categories, capacity, ticket states
- READ-ONLY access to the merch domain data (chunk C): items, variants, stock-on-hand, holds
- Chunk A exposes the audit log and operator identities for "who did what" reports
- E does not change any state in B/C/D — it only reads

## What this chunk exposes to the other chunks
- The report set and their query interfaces (consumed by chunk F for rendering in LiveViews)
- The export-file format specs (CSV schema, printable HTML template structure)
- Glossary terms for report concepts (SettlementPeriod, ReconciliationReport, CapacityUtilization, etc.)

## Open questions to force during grilling
- Exact report set: enumerate every report. What data does each show? What are its inputs/filters? Suggested candidates: SalesSummary, SalesByCategory, SalesByTier, CashReconciliation, BankTransferReconciliation, ReservationOutstanding, CapacityUtilization, AuditLog. Decide which are in/out.
- Cash reconciliation model: is there a "drawer open/close" concept (operator opens a drawer at start of session, closes at end, system computes expected vs actual)? Or just a sum of recorded cash sales with no physical-drawer concept? How does this work in practice for small events?
- Bank-transfer reconciliation model: manual match table (operator sees unmatched transfers, clicks to match to an order)? What data does the operator see (amount, date, reference)? Is this a separate screen or part of the confirmation flow?
- Capacity-utilization and reservation-outstanding: separate reports or one combined view? What exactly do they show (percentage filled? absolute numbers? per-category breakdown?)
- Export formats: CSV only? Printable HTML (Phoenix can render print-friendly templates)? PDF generation (no internet, no new deps — is a pure-Elixir PDF lib like `Puppeteer`/`WeasyPrint` in scope, or is printable HTML sufficient?)? Decide.
- Settlement-period concept: per-day (natural day boundary)? Per-event (all data for one event)? Ad-hoc date range picker? What is the primary use case?
- Reports as LiveView screens vs file exports vs both: are reports interactive LiveView pages with filters, or static file exports, or both? What is the minimal viable set?
- Audit-log reports: what queries are needed (by operator? by action type? by time range?)? How much history is retained?

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide another chunk's internals (order state, tickets, merch, UI, auth).
- Cite constraints from PocketTix context above when a decision trades off against them (offline, <500 attendees, no internet, no new external deps).
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

PocketTix depends on Blank as a library. For this chunk:

### Blank provides
- **CSV exporter** via `Blank.Exporters.CSV` + the `Blank.Exporter` behaviour for custom export formats (e.g. a reconciliation CSV).
- **Per-page stats** via `stat_query/2` for simple numeric counts on admin pages.
- **Basic dashboard** (Presence + recent audit) as a starting point.
- **Component library** for rendering reports as LiveView tables (`Blank.Components.table`, `page_table`, filter forms).

### PocketTix owns (domain — unaffected by Blank)
- The report set (SalesSummary, SalesByCategory, SalesByTier, CashReconciliation, BankTransferReconciliation, ReservationOutstanding, CapacityUtilization, AuditLog queries).
- The reconciliation models (cash drawer vs recorded; bank-transfer matching).
- Settlement-period concept.
- The read-model queries over B/C/D data (E defines WHAT it queries; reads only).
- Printable HTML report templates (Blank has no PDF — printable HTML is sufficient per the brief's lean).

The export-formats open question is partly answered: CSV via Blank; custom formats via the `Blank.Exporter` behaviour; PDF out of scope (no Blank PDF, printable HTML sufficient).
