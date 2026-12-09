String _voucherStr(dynamic value) => value?.toString() ?? '';

double _voucherNum(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '') ?? 0.0;
}

double? _voucherNumOrNull(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString());
}

/// سند موحد (قبض أو دفع أو عكس أو حركة قديمة) كما يرجعه voucher_list
class VoucherItem {
  final String paymentId;
  final String kind;
  final String direction;
  final String status;
  final bool isActive;
  final String reversedBy;
  final String reversalOf;
  final String receiptId;
  final String paymentVoucherId;
  final String customerId;
  final String customerName;
  final String payee;
  final double amount;
  final String currency;
  final String method;
  final String paymentMethod;
  final String boxType;
  final String paymentDate;
  final String createdAt;
  final String createdBy;
  final String note;
  final String reference;
  final double exchangeRate;
  final double? equivalentUsd;

  const VoucherItem({
    required this.paymentId,
    required this.kind,
    required this.direction,
    required this.status,
    required this.isActive,
    required this.reversedBy,
    required this.reversalOf,
    required this.receiptId,
    required this.paymentVoucherId,
    required this.customerId,
    required this.customerName,
    required this.payee,
    required this.amount,
    required this.currency,
    required this.method,
    required this.paymentMethod,
    required this.boxType,
    required this.paymentDate,
    required this.createdAt,
    required this.createdBy,
    required this.note,
    required this.reference,
    required this.exchangeRate,
    required this.equivalentUsd,
  });

  factory VoucherItem.fromJson(Map<String, dynamic> json) {
    return VoucherItem(
      paymentId: _voucherStr(json['payment_id']),
      kind: _voucherStr(json['kind']),
      direction: _voucherStr(json['direction']),
      status: _voucherStr(json['status']),
      isActive: json['is_active'] == true,
      reversedBy: _voucherStr(json['reversed_by']),
      reversalOf: _voucherStr(json['reversal_of']),
      receiptId: _voucherStr(json['receipt_id']),
      paymentVoucherId: _voucherStr(json['payment_voucher_id']),
      customerId: _voucherStr(json['customer_id']),
      customerName: _voucherStr(json['customer_name']),
      payee: _voucherStr(json['payee']),
      amount: _voucherNum(json['amount']),
      currency: _voucherStr(json['currency']),
      method: _voucherStr(json['method']),
      paymentMethod: _voucherStr(json['payment_method']),
      boxType: _voucherStr(json['box_type']),
      paymentDate: _voucherStr(json['payment_date']),
      createdAt: _voucherStr(json['created_at']),
      createdBy: _voucherStr(json['created_by']),
      note: _voucherStr(json['note']),
      reference: _voucherStr(json['reference']),
      exchangeRate: _voucherNum(json['exchange_rate']),
      equivalentUsd: _voucherNumOrNull(json['equivalent_usd']),
    );
  }

  bool get isIn => direction == 'in';
  bool get isReversal => kind == 'reversal';

  /// الإلغاء متاح فقط لسند نشط وليس سند عكس
  bool get canCancel => isActive && !isReversal;

  String get counterpartyName => customerName.isNotEmpty ? customerName : payee;
}

class VoucherCurrencyTotals {
  final double inAmount;
  final double outAmount;
  final double net;

  const VoucherCurrencyTotals({
    required this.inAmount,
    required this.outAmount,
    required this.net,
  });

  factory VoucherCurrencyTotals.fromJson(Map<String, dynamic> json) {
    return VoucherCurrencyTotals(
      inAmount: _voucherNum(json['in']),
      outAmount: _voucherNum(json['out']),
      net: _voucherNum(json['net']),
    );
  }
}

/// ملخص الفترة المفلترة كما يرجعه الخادم
class VoucherSummary {
  final int count;
  final double inUsd;
  final double outUsd;
  final double netUsd;
  final int unconvertedCount;
  final Map<String, VoucherCurrencyTotals> byCurrency;

  const VoucherSummary({
    required this.count,
    required this.inUsd,
    required this.outUsd,
    required this.netUsd,
    required this.unconvertedCount,
    required this.byCurrency,
  });

  static const empty = VoucherSummary(
    count: 0,
    inUsd: 0,
    outUsd: 0,
    netUsd: 0,
    unconvertedCount: 0,
    byCurrency: {},
  );

  factory VoucherSummary.fromJson(Map<String, dynamic> json) {
    final rawCurrencies = json['by_currency'];
    final currencies = <String, VoucherCurrencyTotals>{};
    if (rawCurrencies is Map) {
      rawCurrencies.forEach((key, value) {
        if (value is Map) {
          currencies[key.toString()] = VoucherCurrencyTotals.fromJson(
            Map<String, dynamic>.from(value),
          );
        }
      });
    }
    return VoucherSummary(
      count: _voucherNum(json['count']).toInt(),
      inUsd: _voucherNum(json['in_usd']),
      outUsd: _voucherNum(json['out_usd']),
      netUsd: _voucherNum(json['net_usd']),
      unconvertedCount: _voucherNum(json['unconverted_count']).toInt(),
      byCurrency: currencies,
    );
  }
}

/// صفحة من السندات مع الملخص
class VoucherPage {
  final List<VoucherItem> vouchers;
  final int page;
  final int total;
  final bool hasMore;
  final VoucherSummary summary;

  const VoucherPage({
    required this.vouchers,
    required this.page,
    required this.total,
    required this.hasMore,
    required this.summary,
  });

  factory VoucherPage.fromJson(Map<String, dynamic> json) {
    final rows = json['vouchers'];
    final summaryJson = json['summary'];
    return VoucherPage(
      vouchers: rows is List
          ? rows
              .whereType<Map>()
              .map((row) =>
                  VoucherItem.fromJson(Map<String, dynamic>.from(row)))
              .toList()
          : const [],
      page: _voucherNum(json['page']).toInt(),
      total: _voucherNum(json['total']).toInt(),
      hasMore: json['has_more'] == true,
      summary: summaryJson is Map
          ? VoucherSummary.fromJson(Map<String, dynamic>.from(summaryJson))
          : VoucherSummary.empty,
    );
  }
}

/// فلاتر السندات. القيم الافتراضية تُرسل كما هي لأن الخادم يتعامل معها
class VoucherFilters {
  final String kind;
  final String direction;
  final String status;
  final String method;
  final String currency;
  final String dateFrom;
  final String dateTo;
  final String search;

  const VoucherFilters({
    this.kind = 'all',
    this.direction = 'all',
    this.status = 'all',
    this.method = '',
    this.currency = '',
    this.dateFrom = '',
    this.dateTo = '',
    this.search = '',
  });

  static const defaults = VoucherFilters();

  bool get isDefault =>
      kind == 'all' &&
      direction == 'all' &&
      status == 'all' &&
      method.isEmpty &&
      currency.isEmpty &&
      dateFrom.isEmpty &&
      dateTo.isEmpty &&
      search.isEmpty;

  VoucherFilters copyWith({
    String? kind,
    String? direction,
    String? status,
    String? method,
    String? currency,
    String? dateFrom,
    String? dateTo,
    String? search,
  }) {
    return VoucherFilters(
      kind: kind ?? this.kind,
      direction: direction ?? this.direction,
      status: status ?? this.status,
      method: method ?? this.method,
      currency: currency ?? this.currency,
      dateFrom: dateFrom ?? this.dateFrom,
      dateTo: dateTo ?? this.dateTo,
      search: search ?? this.search,
    );
  }

  Map<String, dynamic> toRequest() {
    return {
      'kind': kind,
      'direction': direction,
      'status': status,
      if (method.isNotEmpty) 'method': method,
      if (currency.isNotEmpty) 'currency': currency,
      if (dateFrom.isNotEmpty) 'date_from': dateFrom,
      if (dateTo.isNotEmpty) 'date_to': dateTo,
      if (search.trim().isNotEmpty) 'search': search.trim(),
    };
  }
}
