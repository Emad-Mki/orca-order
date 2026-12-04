import 'dart:math';

class EntityIdPrefixes {
  const EntityIdPrefixes._();

  static const users = 'USR';
  static const customers = 'CUS';
  static const offers = 'OFR';
  static const orders = 'ORD';
  static const orderItems = 'ITM';
  static const payments = 'PAY';
  static const salesInvoices = 'SIV';
  static const salesInvoiceItems = 'SII';
  static const allocations = 'ALC';
  static const receipts = 'RCP';
  static const paymentVouchers = 'PVO';
  static const shipments = 'SHP';
  static const lowStockRequests = 'LSR';
  static const supportTickets = 'TKT';
  static const inventoryMovements = 'MOV';
  static const postings = 'PST';
  static const auditLog = 'AUD';
  static const salesInvoiceAudit = 'AIA';
  static const notifications = 'NTF';
  static const salesReturns = 'RMA';
  static const salesReturnItems = 'RIT';
  static const salesReturnAllocations = 'RAL';

  static const all = <String>{
    users,
    customers,
    offers,
    orders,
    orderItems,
    payments,
    salesInvoices,
    salesInvoiceItems,
    allocations,
    receipts,
    paymentVouchers,
    shipments,
    lowStockRequests,
    supportTickets,
    inventoryMovements,
    postings,
    auditLog,
    salesInvoiceAudit,
    notifications,
    salesReturns,
    salesReturnItems,
    salesReturnAllocations,
  };

  static bool isNewFormat(
    String id, {
    int sequenceWidth = 8,
  }) {
    if (sequenceWidth < 6 || sequenceWidth > 12) return false;
    final prefix = id.split('-').first;
    if (!all.contains(prefix)) return false;
    return RegExp(
      r'^[A-Z]{3,5}-[A-Z]\d{2}\d{' + sequenceWidth.toString() + r'}$',
    ).hasMatch(id);
  }
}

class ClientRequestId {
  const ClientRequestId._();

  static String create() {
    final random = Random.secure();
    final bytes = List<int>.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((value) => value.toRadixString(16).padLeft(2, '0'));
    final value = hex.join();
    return '${value.substring(0, 8)}-${value.substring(8, 12)}-'
        '${value.substring(12, 16)}-${value.substring(16, 20)}-'
        '${value.substring(20)}';
  }
}
