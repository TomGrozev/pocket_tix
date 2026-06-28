# Grilling Brief — F. UI/UX Design System

## What this grilling session is
This grilling session covers PocketTix's UI/UX scope: the LiveView module and route structure for each operator surface, the shared design system (tokens, components, navigation), state-visualization patterns, micro-interactions, and accessibility. It is one of six parallel grilling sessions that decompose the PocketTix system into self-contained design chunks. This session produces one or more ADR(s) into `docs/adr/` (numbered ADR-NNNN) and glossary terms appended to `docs/glossary.md`. The grilling is relentless design interrogation — every open question must be driven to a decision, with no deferred "we'll decide later" unless a specific trigger is stated.

## PocketTix system context (read first)
- Offline pre-event ticketing + merch system, run on a computer on an internal network (no internet). Not event-day/gate: no scanning, no kiosks, no on-site ops.
- Small events (<500 attendees).
- Payments: cash or bank transfer, confirmed MANUALLY by an operator. Order state is first-class (pending payment → confirmed → released/void).
- "Offline" = no reliance on internet services. It is a constraint applied within each scope, not a subsystem. Phoenix functions like any Phoenix app.
- Auth = OIDC as a login method. PocketTix is the OIDC client (Relying Party) only — we use OIDC to log operators in; we do NOT design/host the IdP or reason about token strategy beyond a normal RP.
- Stack: pristine Phoenix 1.8.5 scaffold (PocketTix / PocketTixWeb), Postgres via Ecto, Swoosh, Req, Bandit, Tailwind v4, LiveView 1.1. No auth lib, schemas, migrations, or routes yet.
- Repo AGENTS.md has strict Phoenix 1.8 + LiveView 1.1 + Elixir guidelines that any design must respect (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, etc.).

## This chunk's scope
- LiveView module/layout for each scope's operator surfaces: sales screen, the payment-confirmation queue ("pending payments to confirm"), catalog/inventory management, reservation management, reports.
- Design system on Tailwind v4: tokens, components, navigation, states (pending → confirmed → void) and reservation/hold states, micro-interactions, accessibility.
- Adherence to this repo's UI/UX guidelines in AGENTS.md (HEEx, `<.input>`, `<.form for={@form}>`, streams, core_components, Layouts.app, no inline scripts, Tailwind v4 import syntax, world-class modern/clean design).

## In scope for this grilling
- The LiveView module structure and routes for each operator surface
- The navigation/app-chrome shared across scopes (sidebar, topbar, tabs — decide the model)
- The design-token system (color palette, spacing scale, type scale, border-radius, shadows)
- The reusable component library (Workbench chrome, confirmation queue card, catalog editor shell, etc.)
- State-visualization patterns (order states, reservation/hold states, low-stock indicators)
- Micro-interaction library (hover effects, transitions, loading states, success/error feedback)
- Accessibility baseline (WCAG target level, keyboard navigation, focus management for LiveView)
- How streams are used for list surfaces (and the pattern for empty-state alongside streams per AGENTS.md)
- The design system's visual direction (modern, clean, premium, per AGENTS.md)

## Out of scope for this grilling (do NOT get drawn in)
- What each screen shows data-wise (that is each scope's decision — F only decides the chrome and the components)
- Permission gating → chunk A (F consumes permission checks, does not define them)
- Business rules for any flow → chunks B/C/D (F renders flows others define)
- Reporting data definitions → chunk E (F renders the reports E defines)

## Seam contract — what this chunk assumes from the other chunks
- Each scope exposes the LiveViews/assign shapes it owns (F consumes these to build templates)
- Chunk A exposes the current operator and a `can?/2` permission check usable in templates
- Chunks B/C/D expose their state enums/labels for visualization (e.g. `:pending_payment`, `:confirmed`, `:reserved`)
- F decides the shared chrome, navigation, and design tokens they all inherit — it does not depend on their internals beyond the assign shapes

## What this chunk exposes to the other chunks
- The design-token set (Tailwind CSS custom properties or theme config)
- The shared component library ("Workbench" chrome, confirmation queue component, catalog editor shell, etc.)
- The LiveView layout/navigation conventions other scopes' LiveViews plug into
- Glossary terms for UI concepts (Workbench, ConfirmationQueue, DesignToken, AppChrome)

## Open questions to force during grilling
- LiveView/route layout: enumerate every route. What is the URL structure? Which LiveView modules exist? How do they map to the four scopes (sales, catalog, orders/payments, reports)?
- Sales and confirmation: separate top-level surfaces or a unified "workbench" view? What is the primary operator workflow — do they live on one screen or navigate between distinct views?
- Design-token set: define the color palette (primary, secondary, neutral, success, warning, error), spacing scale (4px base?), type scale (which sizes?), border-radius values, shadow levels. Pick concrete values, not abstractions.
- Navigation model: sidebar navigation? Top bar? Tabs? Mixed? What is persistent across all screens? What is contextual?
- State-visualization pattern for order states: how are `pending_payment`, `confirmed`, `void` rendered (color badges? icons? both?)? What about reservation/hold states?
- Empty-state and loading-state patterns: what does an empty list look like? What does a loading skeleton look like? How do these interact with streams (per AGENTS.md empty-state constraints)?
- Accessibility baseline: what WCAG level is the target (AA? A+?)? Keyboard navigation rules? Focus management when LiveView updates the DOM?
- Micro-interaction set: what micro-interactions are included (button hover, form submission feedback, state transitions, delete confirmations)? What is the restraint boundary — when is "too much" animation?
- How streams are used for list surfaces: what is the canonical pattern for rendering streamed lists with empty states? What is the parent-element structure?
- Confirmation queue: is it a dedicated live route or a persistent panel/badge that appears across the workbench? How does the operator navigate to it?

## Expected output
- One or more ADR(s) in `docs/adr/` (numbered ADR-NNNN, Markdown, with Status/Context/Decision/Consequences sections)
- Glossary terms appended to `docs/glossary.md` (one line per term: `Term — definition`)

## Operating rules for the session
- Be relentless: do not accept unresolved "we'll decide later" — force a decision, even if it's "decide to defer with a stated trigger."
- Respect the seams: do not decide another chunk's internals (business rules, auth, data models).
- Cite constraints from PocketTix context above when a decision trades off against them (offline, <500 attendees, Phoenix 1.8 LiveView, AGENTS.md UI guidelines, Tailwind v4, no inline scripts).
- Every ADR must state the alternatives considered, not just the chosen path.

## Blank consumption contract (decided posture)

PocketTix depends on Blank as a library. This chunk is MATERIALLY AFFECTED: chunk F's surface splits into two, one of which Blank already provides.

### The two UI surfaces

PocketTix has TWO distinct operator-facing UI surfaces. Grilling must treat them separately:

1. **Admin panel chrome (Blank-provided, generic).** The back-office CRUD/admin surface: catalog management (Event/TicketCategory/MerchItem/Variant CRUD pages), the audit-log viewer, admin-user management, the dashboard. Blank already ships this: `Blank.LayoutView` (sidebar, topbar, `admin.html.heex` / `basic.html.heex`), `Blank.Nav`, `Blank.Components` (modal, flash, button, table, input system, page_table, filter_form), DaisyUI theming. PocketTix does NOT redesign this — it consumes Blank's chrome and registers its admin pages via `Blank.AdminPage`.

2. **Operator workbench (PocketTix-owned, domain).** The bespoke workflow UI: the sales screen, the payment-confirmation queue, reservation management. These are NOT CRUD — they are domain workflow LiveViews with custom routes. They USE Blank's component library but are PocketTix-owned LiveViews.

### Blank provides (for surface 1, and as building blocks for surface 2)
- Admin layout, sidebar/topbar navigation, login/basic layouts.
- The full component library (`Blank.Components.*`).
- DaisyUI + Tailwind v4 theming.
- The CRUD page generation (`Blank.AdminPage`) for all catalog/admin resources.

### PocketTix owns (surface 2 + workbench-specific design)
- The workbench LiveView modules, routes, and navigation model (how operators move between sell/confirm/manage).
- State-visualization patterns for order/ticket/reservation states (PocketTix-specific state enums from B/C/D).
- Micro-interaction and a11y decisions for the workbench surface.

### Open question introduced by the Blank posture (add to grilling)
- **Q-Blank-F1 (DaisyUI vs core_components tension):** Blank's components use **DaisyUI** classes (`btn`, `btn-primary`, `table`, `input`, ...). This repo's `AGENTS.md` mandates Phoenix 1.8 **core_components** style (`<.input>`, `<.form for={@form}>`, Layouts.app). Decide:
  - (a) Adopt Blank's DaisyUI-based components wholesale for BOTH surfaces (relax AGENTS.md's core_components mandate), OR
  - (b) Use Blank's DaisyUI chrome for the admin panel (surface 1) and keep core_components for the workbench (surface 2) — two component systems coexist, OR
  - (c) Contribute a core_components-style component set back to Blank.
  This must be decided before the workbench design-system grilling proceeds.

### Scope adjustment
The grilling questions about design tokens, navigation model, state visualization, micro-interactions, a11y now apply to the WORKBENCH surface (surface 2) primarily. The admin panel (surface 1) inherits Blank's design system as-is — grilling it is mostly "what to configure / how to brand," not "design from scratch."
