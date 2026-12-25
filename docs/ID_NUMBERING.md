# Entity ID numbering

## Scope and compatibility

New server-created record IDs use `{PREFIX}-{SERIES}{YY}{SEQ}`. For example,
`ITM-A2600000001` means an order item in series `A`, year 2026, sequence 1.
`YY` is the last two digits of the UTC year. `SEQ` is zero-padded and defaults
to eight digits (`00000001`); it is configurable from 6 to 12 digits through
the admin numbering setting before the first ID is issued.

The matching expression for the default width is
`^[A-Z]{3,5}-[A-Z]\d{2}\d{8}$`. The server validates width and prefix against
its prefix registry. The Flutter registry mirrors the prefixes for display and
format checks; it does not mint official IDs.

Existing IDs are legacy values. They are intentionally not rewritten, and
reads and relationships continue to accept those values. New IDs are immutable
and never reused: a failed write may leave a gap, and deleting a record does
not decrement its counter. A sequence never wraps; on exhaustion, issuance
fails with an explicit error. An administrator must select a new series letter
for that prefix before issuance resumes.

## Inventory

The inventory below is based on the `Code.gs` sheet schema, current ID
generation call sites, and the Drift tables in `lib/services/database_service.dart`.
It does not inspect or modify a live production spreadsheet.

| Entity / identifier | New prefix and field | Generation / current dependencies |
|---|---|---|
| User account | `USR` / `Users.user_id` | Apps Script managed-user and customer-account creation; referenced by sessions, audit, devices, ownership, and stock assignment. Existing seed/admin IDs remain legacy. |
| Customer | `CUS` / `Customers.customer_id` | Apps Script account and sales-customer creation; referenced by orders, payments, invoice records, prices, balances, receipts, and customer caches. `CUS-SHOP` is a fixed system record and remains unchanged. |
| Offer | `OFR` / `Offers.offer_id` | Apps Script offer creation; referenced by order-item snapshots and offer audit context. Updates preserve the original ID. |
| Order | `ORD` / `Orders.order_id` | Apps Script order creation; referenced by order items, shipments, payments, inventory movements, postings, and notifications. |
| Order item | `ITM` / `Order_Items.item_id` | Apps Script order creation and pricing/edit flows; references `Orders.order_id` and product codes. Items use snapshots for historical product details. |
| Payment | `PAY` / `Payments.payment_id` | Apps Script payment, collection, reversal, and invoice flows; references customers, orders/invoices, receipts, and reversals. `client_request_id` supports deduplication where that operation already accepts it. |
| Sales invoice | `SIV` / `Sales_Invoices.invoice_id` | Apps Script invoice creation; referenced by invoice items, payments, allocations, and movements. |
| Sales invoice item | `SII` / `Sales_Invoice_Items.item_id` | Apps Script invoice creation; references `Sales_Invoices.invoice_id` and product codes. |
| Invoice allocation | `ALC` / `Sales_Invoice_Allocations.allocation_id` | Apps Script receipt, allocation, and reversal flows; references receipts, invoices, and customers. |
| Receipt | `RCP` / `Payments.receipt_id` | Apps Script customer receipts and opening balances; the receipt ID groups one or more payment rows. |
| Shipment | `SHP` / `Shipments.shipment_id` | Apps Script warehouse/shipping flows; references an order and preserves a `client_request_id` for retry-safe creation. |
| Low-stock request | `LSR` / `Low_Stock_Requests.request_id` | Apps Script request creation; references a product code. |
| Support ticket | `TKT` / `Support_Tickets.ticket_id` | Apps Script support submission; `client_request_id` is checked under the same script lock as insertion so retries return the original ticket. |
| Inventory movement | `MOV` / `Inventory_Movements.movement_id` | Apps Script order, invoice, stock, and correction flows; `reference_id` and `posting_id` link to source records. |
| Posting | `PST` / `Orders.posting_id` | Apps Script final order posting; it is stored on the order and copied to related inventory movements. |
| General audit event | `AUD` / `Audit_Log.log_id` | Apps Script audit writes; references the affected entity using `entity` and `entity_id`. |
| Sales invoice audit | `AIA` / `Sales_Invoice_Audit.audit_id` | Apps Script sales-invoice audit writes; references `Sales_Invoices.invoice_id`. |
| Notification record | `NTF` / `Notifications.notification_id` | Apps Script persisted notification creation; references its event/entity and optional order/invoice/product. |
| Sales return | `RMA` / `Sales_Returns.return_id` | Server-created return document linked to its original invoice; see `docs/SALES_RETURNS.md` for current supported workflow and limits. |
| Sales return item | `RIT` / `Sales_Return_Items.return_item_id` | Server-created item row referencing the original `Sales_Invoice_Items.item_id`. |
| Sales return allocation | `RAL` / `Sales_Return_Allocations.return_allocation_id` | Server-created settlement allocation linked to the return, customer, and original invoice. |

### Local database and identifiers not converted

`OrderDrafts.id` and `OrderDraftItems.id` are SQLite/Drift auto-increment keys
for local drafts and their child rows, not server record IDs. `LocalOrders` is
keyed by the official server `orderId` plus environment and account; an
unsynchronized order remains a draft and does not receive a pretend official ID.
Local product/customer cache keys use their existing product code/customer ID.

The following are intentionally outside this numbering scheme:

| Identifier | Reason it remains unchanged |
|---|---|
| `Orders.order_number` and `Sales_Invoices.invoice_number` | Existing human-facing document sequences are separate, established numbering systems and are explicitly excluded from this migration. |
| `Products.code`, `New_Products.code`, and product-code references | Business SKU/code, not an internally generated row ID. |
| `CUS-SHOP` and existing seed/admin/customer/user IDs | Fixed system or legacy identifiers; existing relationships must remain intact. |
| `Boxes_Balance.box_id`, `Sham_Cash_Balance.id`, `App_Settings.key`, and `Sales_Stock` composite keys | Stable logical/configuration keys, not independent records needing generated IDs. |
| `Sessions.token`, password salts, request/correlation UUIDs, and FCM delivery IDs | Security/session or transport identifiers; they are not business record IDs and may retain UUID generation. `sendFCMNotification` creates an FCM message identifier but does not insert a `Notifications` row. |
| `User_Devices.device_id`, `Product_Images.file_id`, Drive file IDs, and image job IDs | Device/provider/Drive or transient job identifiers, managed by their owning systems. |
| Notification `event_id` | Event deduplication/correlation key, not the persisted notification primary key. |

The product CSV importer currently imports catalog fields only; it does not
accept or generate any of the numbered entity IDs. There is no bulk import
path for these record IDs to validate. If one is introduced, new-format IDs
must be checked with the server registry/width while legacy IDs remain
readable and explicitly supported.

## Server generation and counters

`Code.gs` owns the authoritative `ID_PREFIXES` registry and `generateId`.
`lib/utils/entity_ids.dart` mirrors the same public prefix constants and
validates format only. Never allocate an official ID in Flutter.

The `Counters` sheet has columns `prefix`, `series`, `year`, `last_number`,
and `updated_at`. `setupSystem()` creates or safely adds this sheet without
deleting data; the generator also creates an empty sheet if needed. A
`LockService` script lock protects read/allocate/write. A counter is persisted
before the lock is released. Batch generation is supported, and order,
invoice, and movement item flows use it where IDs are allocated in batches.

Before allocation, the server reconciles a counter with existing IDs matching
the current prefix/series/year/width, so an existing matching ID is not
reissued. This is a safe starting point for legacy sheets and does not rewrite
any record. The uniqueness guarantee assumes all generator calls with
`lockHeld=true` are made only while their enclosing operation already holds
the same script lock.

Default series is `A`. Optional script properties `ID_SERIES_<PREFIX>` select
another uppercase letter per prefix. The width is `ID_SEQUENCE_WIDTH` (6–12,
default 8). The admin setting refuses a width change after any counter has
issued an ID; do not edit the script property manually after issuance.

## Offline submission and idempotency

`ClientRequestId.create()` creates a UUID v4 in Flutter for a single operation.
It is a temporary idempotency key, not an entity ID and not a substitute for
the official ID. Orders preserve this key in local drafts and receive `ORD`
and `ITM` identifiers when synchronized. Retry-aware invoice, receipt,
shipment, and support flows preserve/reuse their operation key and return
previously issued IDs where their server handlers implement idempotency.

Do not make up a final ID while offline. Persist the operation key with the
pending operation, then store the server response's official ID after
synchronization. Existing server flows that do not accept client request keys
remain online-only and must not be presented as queued offline actions.

Customer receipt retries retain the request key and frozen payload only while
the screen remains open; leaving an unresolved request requires reconciliation
before creating another receipt. A failed rollback or conflicting request ID
requires manual review, not an automatic retry. Receipt allocations use the
configured currency precision and the `receipt_balances_version: 1` invoice
listing contract. Deploy the updated Apps Script before the updated app;
the app blocks receipt saving when that contract is unavailable.
Receipt postings also reject a pre-existing cash-box balance that cannot be
represented at the configured currency precision; reconcile it before retrying.
The server stores the input SYP exchange rate separately from the rate derived
from the rounded USD equivalent. A retry with a different input rate conflicts,
even when both rates round to the same equivalent. Legacy SYP receipts without
the input-rate snapshot require manual reconciliation instead of a duplicate
success response.

Single-item inventory receipts journal the requested unit and reject a new
request if the product's base unit changed. Retries with a different unit
conflict; legacy requests without a unit snapshot require manual review.
The server adds the receipt snapshot columns to existing sheets under the
operation lock. It does not backfill unknown historical values.

Cash-box opening requests retain their identifier and exact input locally,
scoped to the environment, server and account, until the server confirms the
result or definitively rejects the request. An uncertain result must be retried
with the same data. The cash-box screen reads balances and Syrian-pound
equivalents from one server snapshot; an unknown movement, missing conversion,
or ledger total that does not reconcile with the balance makes the equivalent
unavailable. The reconciliation check cannot prove that historical entries are
complete when missing entries happen to cancel each other. Snapshot locking
coordinates application writers that use the script lock; direct spreadsheet
edits outside the application are not serialized by it.
USD opening balances must not supply an exchange rate. A legacy request that
did so must be reconciled before resubmission. An audit entry without its
corresponding payment is not proof of a successful opening.
The entered opening amount is stored independently of the rounded balance,
so changing it on retry conflicts even if the rounded result is the same.
Legacy opening payments without this input snapshot require reconciliation.

Cash access remains role-based: admins, managers and accountants can access
both supported boxes (`cash_box`, `sham_cash`) in either USD or SYP. Other
roles cannot use these cash-box endpoints. There are no per-account box or
currency restrictions under the selected policy.

## Prefix registry

| Prefix | Entity | Example |
|---|---|---|
| `USR` | User account | `USR-A2600000001` |
| `CUS` | Customer | `CUS-A2600000001` |
| `OFR` | Offer | `OFR-A2600000001` |
| `ORD` | Order | `ORD-A2600000001` |
| `ITM` | Order item | `ITM-A2600000001` |
| `PAY` | Payment | `PAY-A2600000001` |
| `SIV` | Sales invoice | `SIV-A2600000001` |
| `SII` | Sales invoice item | `SII-A2600000001` |
| `ALC` | Invoice allocation | `ALC-A2600000001` |
| `RCP` | Receipt | `RCP-A2600000001` |
| `SHP` | Shipment | `SHP-A2600000001` |
| `LSR` | Low-stock request | `LSR-A2600000001` |
| `TKT` | Support ticket | `TKT-A2600000001` |
| `MOV` | Inventory movement | `MOV-A2600000001` |
| `PST` | Posting | `PST-A2600000001` |
| `AUD` | General audit event | `AUD-A2600000001` |
| `AIA` | Sales invoice audit | `AIA-A2600000001` |
| `NTF` | Persisted notification | `NTF-A2600000001` |
| `RMA` | Sales return | `RMA-A2600000001` |
| `RIT` | Sales return item | `RIT-A2600000001` |
| `RAL` | Sales return allocation | `RAL-A2600000001` |

## Adding a new entity

1. Confirm the value is a new record ID, not a document number, SKU, stable
   business key, provider ID, or existing legacy identifier.
2. Add a unique prefix and its sheet/ID column to `ID_PREFIXES` in `Code.gs`,
   then add the matching constant to `EntityIdPrefixes` in Flutter.
3. Add the field to the existing sheet schema if necessary and include its
   relationship references. Do not rename or backfill legacy IDs.
4. Generate the ID only on the server under the script lock. For a batch, use
   one `generateId(prefix, count, true)` call inside the already locked
   operation; otherwise call `generateId(prefix)`.
5. Add a stable client request key and server deduplication if the operation
   can be queued/retried offline.
6. Add tests for formatting, sequence progression, prefix/year independence,
   exhaustion, lock persistence, idempotency, and legacy compatibility.
