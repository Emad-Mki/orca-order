# Sales returns (current implementation)

New returns are separate records and do not edit the source invoice. The server
creates `RMA` return IDs, `RIT` return-item IDs, and `RAL` settlement-allocation
IDs using the shared locked ID counter. Existing records are not rewritten.
`setupSystem()` adds missing return sheet columns without dropping existing
columns or rows.

## Discount and rounding

The return amount is based on the saved line amount from the source invoice or
financially posted order, not today's catalog price. Order totals use the
saved subtotal less its discount, while invoice totals use the saved net total.
Return and customer-account amounts use USD; cash refunds may be paid in USD or
SYP using the existing payment-method and exchange-rate rules.
For each source line, the cumulative gross amount through the current approved
quantity is rounded in minor units; a fully returned line receives its exact
saved line total. The current return receives the difference from prior
approved returns. The cumulative source discount target is proportional to
returned gross over the source subtotal; the current return receives the
difference from the discount already issued. That discount is allocated among
the current return's items by largest remainder, with item order breaking ties.
This keeps each approval's item discounts equal to the return header total and
avoids cumulative rounding drift when the invoice is fully returned. Currency
precision is read from the existing USD setting at calculation and persistence
time; persisted allocation amounts use that same precision.

Pending returns reserve quantity under the script lock. Approval recalculates
the return from approved predecessors, rechecks sold quantities and invoice
status, then commits the financial allocation. If several returns are pending,
the chosen settlement proportions are reapplied to the recalculated amount,
rounded by largest remainder, so an earlier approval cannot strand a later
return because its amount changed by a minor unit. A return recalculated to
zero net value can be approved without creating a zero-value financial
allocation. Writes are rolled back if an approval step fails; a rollback
failure is surfaced explicitly for manual review. Rejected returns do not
reserve quantity.

## Implemented and deferred behavior

The current server/API supports pending returns against financially posted
orders and posted sales invoices, including cash sales. It supports listing
returns, rejecting a pending return, settling an invoice return against the
remaining balance of its original invoice, or settling an order return as
customer credit against the customer account. The remaining amount can be paid
from a USD/SYP
cash box or recording it as a customer credit,
changing an unreceived disposition between inspection/damaged/restock, and
recording an approved stock receipt. Settled returns appear as credits in the
customer statement. An admin/accountant can apply an available USD customer
credit from a return to another posted invoice for that customer; the server
records paired return/invoice allocations, checks the invoice balance and
remaining source credit, and accepts an idempotency key and reason. Cash refunds create `pay` records
linked to the return (not to the invoice), debit the selected cash box, and
save the native amount, USD equivalent, exchange rate/source, and payment
reference. When paying cash, any outstanding balance on the source invoice or order is
credited first; only the remainder can be paid out. Restock
updates the existing product quantity helper and creates an
`Inventory_Movements` entry. Settled returns can be previewed and printed/shared
as a PDF using the existing invoice template, including the original source
reference and per-item discount/net values. Repeated creation requests reuse
`client_request_id`; create/approval, credit allocation, quantity checks, and
stock receipt are protected by a script lock.
Stock receipt attempts to restore its stock, item and header snapshots and
remove newly written movement/audit rows if a write throws. A failed
compensation produces `SALES_RETURN_RECEIPT_ROLLBACK_FAILED` for manual review.
This is not a transaction: abrupt termination or a rollback failure can still
require manual reconciliation before retrying.

Cash refunds in SYP require an explicit applicable exchange rate; the system
does not infer a historical rate. If the refund reference is blank, the server
uses the return ID on both the payment and return allocation; a supplied
reference is preserved. Existing sales-invoice stock posting subtracts the
stored line quantity without multiplying by `unit_factor`, and the current
return receipt restores the stored return quantity. Multiplying only the return by the factor would
overstate stock. Correct unit conversion requires a separately approved change
to sales posting and a strategy for historical records. Excess invoice-credit value is
issued as an explicit customer credit rather than reducing the invoice below
zero. Credit allocation to another invoice is limited to posted USD invoices
belonging to the same customer. Legacy invoice-less returns, manager approval thresholds, return
reporting, customer-credit payouts, and reversal/cancellation workflows are
not implemented. Existing invoice collections that exceed the amount due
require explicit customer-credit confirmation. The amount due is posted to the
invoice and the excess is split into an unallocated receipt with a generated
receipt ID; it is surfaced in the returns/credit screen for later allocation.
Allocating that receipt to another posted invoice requires a reason and writes
an audit-log entry. Existing receipts and payment rows are not rewritten.

No production spreadsheet is modified by this change. Back up the target
spreadsheet, deploy the updated `Code.gs`, and run `setupSystem()` manually to
create the three return sheets and add new columns before enabling the UI.
Rollback is code rollback only; do not delete return rows after live use.
