# alf.io Pattern Study — Candidate Patterns for PocketTix

> **Status:** Precursor note for the `grill-with-docs` sessions of chunks B (Ticketing) and D (Orders, checkout & payment‑confirmation). This is a list of **candidate patterns to consider**, not decisions. Each pattern is decided per the grill (adopt / adapt / reject) against PocketTix's scope.
>
> **Scope of study (intentionally narrow):** alf.io's offline-mode behaviour, ticket/category/capacity model, order/payment state machine, and manual/offline payment handling. UI/UX, catalog, merch, reporting, multi-tenancy, online payment gateways, check-in/scanning, VAT/invoicing, and plugins were **deliberately excluded**.

## Summary

alf.io is an open-source event ticketing system (Spring Boot / PostgreSQL) for online ticket sales with optional on-site and offline payment workflows. Its "offline mode" is not about offline *sales* — it refers to two distinct features: (1) **offline check-in** (alf.io-PI), where a check-in device pre-loads encrypted attendee data so scanning works without internet; and (2) **offline/bank-transfer payment**, where the buyer selects a non-real-time payment method and an operator manually confirms later. The headline ideas worth carrying into PocketTix are: a reservation-with-hold-then-confirm pattern that cleanly separates "seat held" from "payment confirmed"; a tiered offline payment deadline that respects business days and event start; and a `CUSTOM_OFFLINE` payment concept where the organizer defines their own payment methods with custom instructions — a natural fit for cash/bank-transfer at a pre-event table.

## 1. Offline mode — what it does, what it preloads, what it does not need

**Important distinction:** alf.io has *two* things called "offline" — offline **check-in** (alf.io-PI) and offline **payment** (bank transfer). Neither is an "offline sales" mode.

### Offline Check-in (alf.io-PI)
- **Config keys:** `ALFIO_PI_INTEGRATION_ENABLED` (system-level, default `true`), `OFFLINE_CHECKIN_ENABLED` (event-level, default `true`). (`ConfigurationKeys.java:265-266`)
- **What it preloads:** The admin app syncs all ticket data for an event as an encrypted payload. Each ticket's first name, last name, full name, email, status, UUID, category name, PIN (if polls exist), additional fields, and check-in time windows are encrypted with the event's private key using HMAC-SHA256. (`CheckInManager.java:427-489`)
- **What it does NOT need from the internet:** Once synced, check-in can be performed entirely locally — ticket evaluation, status lookup, and the actual check-in write are done against the preloaded local dataset.
- **Sync endpoint:** `GET /check-in/{eventName}/offline-identifiers` returns all attendee identifiers (with a timestamp header) only when `offlineCheckInEnabled` is true. (`CheckInApiController.java:252-266`)
- **Encrypted payload:** `POST /check-in/{eventName}/offline` returns the full encrypted attendee database for offline storage. (`CheckInApiController.java:270`)
- **Limitation:** This is strictly a *check-in* offline mode. It does not help with sales, reservations, or payment processing.

### Offline Payment (Bank Transfer / Custom Offline)
- This is an *online-initiated* flow: the customer must reach the reservation web app to create a reservation, then is told to pay offline.
- **Config keys:** `BANK_TRANSFER_ENABLED`, `OFFLINE_PAYMENT_DAYS` (default 5), `OFFLINE_PAYMENT_BUSINESS_DAYS` (default true), `OFFLINE_REMINDER_HOURS` (default 24), `AUTOMATIC_REMOVAL_EXPIRED_OFFLINE_PAYMENT`, `CUSTOM_OFFLINE_PAYMENTS`, `SELECTED_CUSTOM_PAYMENTS`, `DENIED_CUSTOM_PAYMENTS`. (`ConfigurationKeys.java:148-168`)
- **Deferred mode:** `DEFERRED_BANK_TRANSFER_ENABLED` — the organizer sends payment instructions manually (e.g., paper invoice). (`ConfigurationKeys.java:149`)
- **Auto-cancel:** `AUTOMATIC_REMOVAL_EXPIRED_OFFLINE_PAYMENT` — when true, reservations auto-cancel when the offline payment deadline passes. Default is false (organizer must manually delete). (`ConfigurationKeys.java:163`)

### Key takeaway for PocketTix
alf.io's "offline" is really "offline payment confirmation" — it assumes the web app is always reachable for the initial reservation. PocketTix needs true offline *operation* on an internal network, which is a fundamentally different problem. No relevant patterns here for the connectivity model itself.

## 2. Ticket / category / capacity model

### Data model

**Event** (`event` table, `Event.java`)
- `available_seats`: total number of physical ticket rows for the event. This is the global capacity cap.
- `allowed_payment_proxies`: comma-separated list of `PaymentProxy` enum names.
- `begin`, `end`, `time_zone`: event timing.
- `src_price_cts`: default price in cents.
- Status: `DRAFT`, `PUBLIC`, `DISABLED`.

**TicketCategory** (`ticket_category` table, `TicketCategory.java`)
- `max_tickets`: capacity for this category.
- `bounded`: boolean — if `true`, the category draws from its own pre-allocated tickets; if `false`, it draws from the event's unallocated pool.
- `src_price_cts`: price in cents for this category.
- `inception`, `expiration`: when the category is visible/sellable.
- `access_restricted`: whether an access code (special price token) is needed.
- `ticket_check_in_strategy`: `ONCE_PER_EVENT` or `ONCE_PER_DAY`.
- `ticket_access_type`: `INHERIT`, `IN_PERSON`, `ONLINE`.
- Status: `ACTIVE`, `NOT_ACTIVE`.

**Ticket** (`ticket` table, `Ticket.java`)
- Each ticket is a **pre-created physical row** with a UUID and public UUID.
- `category_id`: which category it belongs to (nullable for unbounded tickets initially).
- `tickets_reservation_id`: which reservation holds this ticket (nullable when free).
- `status`: one of `FREE`, `PENDING`, `TO_BE_PAID`, `ACQUIRED`, `CANCELLED`, `CHECKED_IN`, `EXPIRED`, `INVALIDATED`, `RELEASED`, `PRE_RESERVED`.
- `src_price_cts`, `final_price_cts`, `vat_cts`, `discount_cts`, `currency_code`: price tracking.
- Price fields are updated when tickets are assigned to a reservation.

**TicketReservation** (`tickets_reservation` table, `TicketReservation.java`)
- Represents an order/cart. Groups 1+ tickets.
- `validity`: the deadline (as a `Date` column) until which the reservation holds.
- `status`: `PENDING`, `IN_PAYMENT`, `EXTERNAL_PROCESSING_PAYMENT`, `WAITING_EXTERNAL_CONFIRMATION`, `CUSTOM_OFFLINE_PAYMENT`, `OFFLINE_PAYMENT`, `DEFERRED_OFFLINE_PAYMENT`, `FINALIZING`, `OFFLINE_FINALIZING`, `COMPLETE`, `STUCK`, `CANCELLED`, `CREDIT_NOTE_ISSUED`.
- `payment_method`: the `PaymentProxy` enum value.

**Transaction** (`b_transaction` table, `Transaction.java`)
- One or more transactions per reservation (though currently mostly one).
- `status`: `PENDING`, `OFFLINE_MATCHING_PAYMENT_FOUND`, `OFFLINE_PENDING_REVIEW`, `OFFLINE_DISABLE_MATCH`, `COMPLETE`, `FAILED`, `CANCELLED`, `INVALID`.

### Capacity reservation flow

1. **Event creation:** `available_seats` N ticket rows are bulk-inserted into the `ticket` table with status `FREE` (or `RELEASED` for dynamic resizing). (`EventManager.java:354-356`)

2. **Category creation:** A `TicketCategory` is created with `max_tickets`. For bounded categories, N tickets from the free pool are assigned to this category. (`EventManager.java:401-418`)

3. **Reserve (create reservation):** Tickets are selected with `SELECT ... FOR UPDATE SKIP LOCKED` from either the bounded category or the unallocated pool, then updated to `PENDING` and linked to the reservation. This is an atomic lock-and-reserve. (`TicketReservationManager.java:570-577`, `TicketRepository.java:74-84`)

4. **Availability query:** `CategoryAvailability` counts `FREE` (available) and `PENDING + RELEASED` (pending) tickets. The display shows "available + pending" so capacity doesn't flicker during active reservations. (`TicketRepository.java:105-119`)

5. **Release/cancel (expiry or cancellation):** On expiry or cancellation, `batchReleaseTickets` sets tickets to `RELEASED` and clears all personal/price fields (name, email, price, etc.), assigning new UUIDs. `RELEASED` is distinct from `FREE` — it means "was once sold, now returned to pool." (`TicketRepository.java:52-53`, `EventReservationManager.java:108-125`)

6. **Revert to free:** Periodically, `RELEASED` tickets can be bulk-reverted to `FREE` via `revertToFree`. (`TicketRepository.java:429-433`)

### Key insight: pre-created ticket rows
alf.io does **not** store a capacity counter. It creates one row per physical ticket and uses row-level locking (`FOR UPDATE SKIP LOCKED`) for concurrent reservation. This gives strong correctness but means the `ticket` table has N rows even before sales begin. For PocketTix's small scale (<500 attendees), this pattern is straightforward and correct.

## 3. Order / payment state machine

### Reservation states (`TicketReservationStatus`)

| State | Meaning | Holds capacity? |
|---|---|---|
| `PENDING` | Reservation created, tickets set to `PENDING`, waiting for user to complete checkout | Yes (tickets are `PENDING`) |
| `IN_PAYMENT` | User is actively paying with Stripe or similar real-time gateway | Yes |
| `EXTERNAL_PROCESSING_PAYMENT` | Payment handed off to external processor (e.g., PayPal redirect) | Yes |
| `WAITING_EXTERNAL_CONFIRMATION` | Waiting for external processor callback | Yes |
| `OFFLINE_PAYMENT` | Bank transfer selected, waiting for admin confirmation | Yes |
| `CUSTOM_OFFLINE_PAYMENT` | Custom offline method selected, waiting for admin confirmation | Yes |
| `DEFERRED_OFFLINE_PAYMENT` | Organizer sends payment instructions manually | Yes |
| `FINALIZING` | Payment received, reservation being finalized (invoice generated, tickets acquired) | Yes (transitional) |
| `OFFLINE_FINALIZING` | Same as FINALIZING but for offline payments | Yes (transitional) |
| `COMPLETE` | Done — tickets are `ACQUIRED` | No (fully confirmed) |
| `STUCK` | Reservation is stuck in `IN_PAYMENT`/`EXTERNAL_PROCESSING_PAYMENT` past validity | No (will be cleaned up) |
| `CANCELLED` | Reservation cancelled or expired | No (tickets released) |
| `CREDIT_NOTE_ISSUED` | Refund/credit note issued for this reservation | No |

### Key transitions

- **PENDING → IN_PAYMENT:** When user selects Stripe and has a positive balance. (`TicketReservationManager.java:902-919`)
- **PENDING → OFFLINE_PAYMENT:** When user selects bank transfer. `BankTransferManager.doPayment()` sets status and computes a deadline. (`BankTransferManager.java:95-99, 125-128`)
- **PENDING → CUSTOM_OFFLINE_PAYMENT:** When user selects a custom offline method. (`CustomOfflinePaymentManager.java:167-203`)
- **PENDING → NONE (complete directly):** When reservation is free (`PaymentProxy.NONE`). Goes straight to FINALIZING → COMPLETE.
- **IN_PAYMENT → COMPLETE:** On successful Stripe payment. (`TicketReservationManager.java:656-658`)
- **IN_PAYMENT → PENDING:** On failed payment, revert. (`TicketReservationManager.java:659-661`)
- **OFFLINE_PAYMENT → COMPLETE:** Admin confirms payment. (`ReservationFinalizer.java:428-463`)
- **OFFLINE_PAYMENT → CANCELLED:** Admin deletes, or auto-cancel when deadline passes. (`TicketReservationManager.java:801-818`)
- **Any active → PENDING:** On cancellation/retry. (`TicketReservationManager.java:953-962`)
- **Any active → STUCK:** When `IN_PAYMENT`/`EXTERNAL_PROCESSING_PAYMENT` past validity. (`TicketReservationRepository.java:164-165`)
- **COMPLETE → CREDIT_NOTE_ISSUED:** Refund path. (`TicketReservationManager.java:820-840`)

### Finalization flow

The `completeReservation` method in `TicketReservationManager.java:990-1004`:
1. Pre-acquires special price tokens.
2. Sets reservation status to `FINALIZING` (or `OFFLINE_FINALIZING` for offline).
3. Publishes a `FinalizeReservation` event.

The `ReservationFinalizer` handles the event in a **separate transaction** (with retry on failure):
1. Generates invoice number.
2. Acquires tickets (sets `PENDING` → `ACQUIRED` for online, or `TO_BE_PAID` for desk payment).
3. Updates reservation to `COMPLETE`.
4. Sends confirmation email.

### Ticket status lifecycle within a reservation

```
FREE → PENDING (reserve) → TO_BE_PAID/ACQUIRED (acquire) → CHECKED_IN → RELEASED/CANCELLED/EXPIRED/INVALIDATED
```

## 4. Manual / offline payment handling

### Payment proxies for non-real-time payments

| Proxy | Enum | Behavior |
|---|---|---|
| Bank Transfer | `PaymentProxy.OFFLINE` | Customer selects at checkout, gets bank details, deadline is `OFFLINE_PAYMENT_DAYS` business days. Admin confirms manually. |
| Custom Offline | `PaymentProxy.CUSTOM_OFFLINE` | Organizer defines named payment methods (e.g., "Venmo", "Cash at door"). Each has instructions shown to customer. Deadline is event end. Admin confirms manually. |
| On-site | `PaymentProxy.ON_SITE` | Desk payment at check-in. No deadline during online flow — tickets go to `TO_BE_PAID` and are confirmed during check-in. |
| Deferred Bank Transfer | (same `OFFLINE` proxy, with `DEFERRED_BANK_TRANSFER_ENABLED`) | Organizer sends instructions manually. Reservation stays in `DEFERRED_OFFLINE_PAYMENT`. |

### Admin confirmation flow

1. **View pending:** Admin sees reservations in `OFFLINE_PAYMENT` / `CUSTOM_OFFLINE_PAYMENT` / `DEFERRED_OFFLINE_PAYMENT` status. (`TicketReservationManager.java:1616-1620`)
2. **Confirm:** Admin clicks "Confirm payment received" → calls `confirmOfflinePayment()` → `ReservationFinalizer.confirmOfflinePayment()`. This:
   - Validates the reservation is in a pending-offline state.
   - Sets status to `COMPLETE`.
   - Registers a transaction with `Transaction.Status.COMPLETE`.
   - Acquires tickets (`PENDING` → `ACQUIRED`).
   - Sends confirmation email (configurable via `DEFERRED_BANK_TRANSFER_SEND_CONFIRMATION_EMAIL`).
   - Creates billing document.
   (`ReservationFinalizer.java:428-463`)
3. **Delete/cancel:** Admin can delete overdue offline reservations, optionally sending an expiry email. (`TicketReservationManager.java:801-818`)
4. **Bulk CSV:** Admin can upload a CSV of confirmed payments for bulk confirmation. (Documented in `Bank Transfer/_index.md:82-83`)

### Automatic payment matching (Revolut integration)

alf.io can optionally match incoming Revolut bank transfers against pending offline reservations via the `RevolutBankTransferManager` (`OfflineProcessor` interface). It can auto-confirm or flag for manual review based on `REVOLUT_MANUAL_REVIEW`. (`ConfigurationKeys.java:166`, `TicketReservationManager.java:2089-2142`)

This is NOT a general pattern for PocketTix — it's Revolut-specific.

### Offline payment deadline computation

`BankTransferManager.getOfflinePaymentDeadline()`:
- Takes `OFFLINE_PAYMENT_DAYS` (default 5) and `OFFLINE_PAYMENT_BUSINESS_DAYS` (default true).
- Caps the deadline at the event start (or end for multi-day events).
- If business days mode, uses `WorkingDaysAdjusters` to skip weekends.
- If the event starts today, adds 2 hours as a minimum. (`BankTransferManager.java:136-152`)

## 5. Candidate patterns to bring into PocketTix (with "use carefully" notes)

### Pattern 1: Pre-created ticket rows with row-level locking
**The pattern:** Pre-insert one row per physical ticket into the database; use `SELECT ... FOR UPDATE SKIP LOCKED` to atomically reserve N tickets. No separate capacity counter needed.
**Why it fits:** PocketTix has <500 attendees — pre-creating rows is cheap and gives strong concurrent correctness even on an internal network with multiple terminals.
**Use carefully:** alf.io's `RELEASED` status (distinct from `FREE`) tracks tickets that were once sold and returned. PocketTix may not need this distinction — a simpler `available`/`reserved`/`sold` model might suffice. Also, alf.io resets all personal fields and generates new UUIDs on release to prevent stale data leakage — worth considering for data hygiene.

### Pattern 2: Reservation-with-hold separates "seat held" from "payment confirmed"
**The pattern:** A reservation is a separate entity that holds tickets. Tickets go to `PENDING` during reservation, then `ACQUIRED` only after payment is confirmed. The reservation has its own validity deadline.
**Why it fits:** PocketTix has manual cash and bank-transfer confirmations. A clerk can "hold" tickets while a customer pays, and a supervisor can confirm later. The two-step pattern naturally models this.
**Use carefully:** alf.io's reservation state machine is complex (12 states) partly because it supports multiple online payment gateways. PocketTix needs far fewer states — perhaps `pending`, `held`, `confirmed`, `cancelled`. Don't over-engineer the state machine.

### Pattern 3: Offline payment deadline with business-day awareness
**The pattern:** When a customer selects an offline payment method, compute a deadline that respects business days (skip weekends) and caps at the event date. Send reminders before expiry.
**Why it fits:** For bank-transfer customers at PocketTix, a configurable payment deadline (e.g., "3 business days") prevents indefinite holds on capacity.
**Use carefully:** alf.io's `WorkingDaysAdjusters` and the complex deadline calculation (capping at event start/end, handling same-day events) may be overkill. A simple "N calendar days from now" with an event-date cap would suffice for PocketTix's scale.

### Pattern 4: Custom offline payment methods
**The pattern:** Organizers define their own named payment methods (e.g., "Venmo", "Cash at Door", "Check") with custom descriptions and instructions shown to customers. These are stored as JSON at the organization level and selectable per event.
**Why it fits:** PocketTix's clerk-operated model could benefit from naming specific payment methods ("Cash", "Bank Transfer", "IOU") rather than a generic "offline" flag. Each could have different instructions or confirmation workflows.
**Use carefully:** alf.io's implementation is organization-scoped with event-level filtering and category-level deny-lists — a multi-tenant feature set that's irrelevant for PocketTix's single-tenant model. A simpler approach: an enum or simple config list of payment methods with optional instructions text.

### Pattern 5: `TO_BE_PAID` ticket status for desk/on-site payments
**The pattern:** When payment happens at a desk (not online), tickets go to `TO_BE_PAID` instead of `ACQUIRED`. This distinguishes "paid online" from "pending desk confirmation" at the ticket level, not just the reservation level.
**Why it fits:** PocketTix is entirely clerk-operated. A `TO_BE_PAID` status could model "clerk initiated sale, awaiting cash/card handoff" — useful for tracking sales that started but didn't complete.
**Use carefully:** alf.io uses this for check-in-time on-site payments, which is a different use case. For PocketTix, a simpler "pending" / "sold" split might be enough unless you need to track abandoned transactions.

### Pattern 6: Finalization in a separate transaction with retry
**The pattern:** Reservation finalization (invoice generation, ticket acquisition, email sending) happens in a detached transaction. If it fails, it's retried automatically via an admin job queue. (`ReservationFinalizer.java:152-211`)
**Why it fits:** Even in PocketTix's simpler context, the "mark as sold" step involves multiple writes (update ticket, update reservation, record transaction, send notification). If the network blips during any step, a retry mechanism prevents half-completed sales.
**Use carefully:** alf.io's retry uses a `AdminJobQueue` table with a 2-second delay — a Spring `@TransactionalEventListener` pattern. In Phoenix, a simpler approach would be an Oban job or a GenServer with a retry queue. Don't replicate the Java-specific transactional event architecture.

### Pattern 7: Configurable payment deadline per event
**The pattern:** `OFFLINE_PAYMENT_DAYS` is configurable at system, organization, and event level, with inheritance. The system default is 5 days.
**Why it fits:** Different PocketTix events might need different payment windows — a one-day fair might need same-day, while a multi-week pre-sale might allow a week.
**Use carefully:** alf.io's three-level configuration hierarchy (system → organization → event) is designed for multi-tenant SaaS. PocketTix only needs event-level or global-level config.

### Pattern 8: Separate `Transaction` entity for financial audit trail
**The pattern:** Even for offline/manual payments, a `Transaction` row is created with `COMPLETE` status, recording the amount, timestamp, payment proxy, and optional notes. This is distinct from the reservation status.
**Why it fits:** PocketTix needs an audit trail for cash and bank-transfer sales. Recording each payment as a separate entity (even if manually entered) gives clean reconciliation.
**Use carefully:** alf.io's `Transaction` has statuses like `OFFLINE_MATCHING_PAYMENT_FOUND` and `OFFLINE_PENDING_REVIEW` for its Revolut auto-matching feature. PocketTix won't need these — a simpler `pending`/`complete`/`reversed` would suffice.

## 6. What's clearly NOT worth borrowing

- **Online payment gateway integration** (Stripe, PayPal, Mollie, Saferpay, Revolut) — PocketTix is offline-only. Don't study the `PaymentProvider` interface hierarchy or any webhook handling.
- **alf.io-PI offline check-in** (encrypted attendee sync, check-in app) — PocketTix doesn't do scanning/check-in. This is a complex subsystem (HMAC encryption, device sync, QR code validation) that's irrelevant.
- **Multi-tenant organization model** — alf.io has Organizations → Events → Categories with row-level security. PocketTix is single-tenant.
- **Waiting queue / promo codes / special price tokens** — Alf.io's access-restricted categories with `SpecialPrice` tokens and waiting queue management are sophisticated capacity-allocation features irrelevant to PocketTix's simple model.
- **Subscription/membership system** — alf.io has a full subscription model (`SubscriptionDescriptor`, `Subscription`) that's completely outside PocketTix's scope.
- **VAT/tax handling** — alf.io has complex EU VAT management, `VatStatus` (INCLUDED/EXCLUDED/NOT_APPLICABLE), and billing document generation. PocketTix likely doesn't need this.
- **Billing document / invoice / credit note generation** — Full Italian e-invoicing support, EU reverse-charge VAT. Way beyond PocketTix's scope.
- **Additional services** (merch add-ons in alf.io's model) — alf.io's `AdditionalService` / `AdditionalServiceItem` is for conference add-ons (workshops, dinners), not merch sales. The model is not appropriate for PocketTix's merch needs.
- **Extension/plugin system** — alf.io has a full extension framework for third-party integrations. Irrelevant.
- **Ticket transfer / reassignment** — alf.io allows ticket holders to transfer tickets to others. Not needed for PocketTix.
- **Email notification system** — Complex multi-provider email with template rendering. PocketTix likely won't email tickets.
- **QR code / HMAC ticket verification** — Security features for anti-fraud. Not needed for clerk-operated sales.
