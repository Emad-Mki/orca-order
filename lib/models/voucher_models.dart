String _voucherStr(dynamic value) => value?.toString() ?? '';

double _voucherNum(dynamic value, String field) {
  final parsed = value is num ? value.toDouble() : double.tryParse(value?.toString() ?? '');
  if (parsed == null || !parsed.isFinite) {
    throw FormatException('قيمة مالية غير صالحة في $field');
  }
  return parsed;
}

double? _voucherNumOrNull(dynamic value, String field) {
  if (value == null) return null;
  return _voucherNum(value, field);
}

enum VoucherKind { receipt, voucher, reversal, legacy, unknown }

enum VoucherDirection { incoming, outgoing, unknown }

enum VoucherStatus { active, reversed, reversal, unknown }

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
    final paymentId = _voucherStr(json['payment_id']).trim();
    if (paymentId.isEmpty) {
      throw const FormatException('استجابة السند لا تحتوي معرفًا صالحًا');
    }
    final amount = _voucherNum(json['amount'], 'amount');
    if (amount < 0) {
      throw const FormatException('مبلغ السند لا يمكن أن يكون سالبًا');
    }
    return VoucherItem(
      paymentId: paymentId,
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
      amount: amount,
      currency: _voucherStr(json['currency']),
      method: _voucherStr(json['method']),
      paymentMethod: _voucherStr(json['payment_method']),
      boxType: _voucherStr(json['box_type']),
      paymentDate: _voucherStr(json['payment_date']),
      createdAt: _voucherStr(json['created_at']),
      createdBy: _voucherStr(json['created_by']),
      note: _voucherStr(json['note']),
      reference: _voucherStr(json['reference']),
      exchangeRate: _voucherNumOrNull(json['exchange_rate'], 'exchange_rate') ?? 0,
      equivalentUsd: _voucherNumOrNull(json['equivalent_usd'], 'equivalent_usd'),
    );
  }

  VoucherKind get kindType => switch (kind.toLowerCase()) {
        'receipt' => VoucherKind.receipt,
        'voucher' => VoucherKind.voucher,
        'reversal' => VoucherKind.reversal,
        'legacy' => VoucherKind.legacy,
        _ => VoucherKind.unknown,
      };
  VoucherDirection get directionType => switch (direction.toLowerCase()) {
        'in' => VoucherDirection.incoming,
        'out' => VoucherDirection.outgoing,
        _ => VoucherDirection.unknown,
      };
  VoucherStatus get statusType => switch (status.toLowerCase()) {
        'active' => VoucherStatus.active,
        'reversed' => VoucherStatus.reversed,
        'reversal' => VoucherStatus.reversal,
        _ => VoucherStatus.unknown,
      };
  bool get isIn => directionType == VoucherDirection.incoming;
  bool get hasKnownDirection => directionType != VoucherDirection.unknown;
  bool get hasValidCurrency => const {'USD', 'SYP'}.contains(currency);
  bool get isReversal => kindType == VoucherKind.reversal;
  String get kindLabel => switch (kindType) {
        VoucherKind.receipt => 'سند قبض',
        VoucherKind.voucher => 'سند دفع',
        VoucherKind.reversal => 'عكس سند',
        VoucherKind.legacy => 'حركة سابقة',
        VoucherKind.unknown => 'نوع غير معروف',
      };
  String get statusLabel => switch (statusType) {
        VoucherStatus.active => 'نشط',
        VoucherStatus.reversed => 'ملغى',
        VoucherStatus.reversal => 'عكس',
        VoucherStatus.unknown => 'حالة غير معروفة',
      };
  String get directionLabel => switch (directionType) {
        VoucherDirection.incoming => 'وارد',
        VoucherDirection.outgoing => 'صادر',
        VoucherDirection.unknown => 'اتجاه غير معروف',
      };
  String get currencyLabel =>
      hasValidCurrency ? currency : 'عملة غير معروفة';

  /// الإلغاء متاح فقط لسند صحيح ونشط وليس سند عكس
  bool get canCancel =>
      isActive &&
      statusType == VoucherStatus.active &&
      kindType != VoucherKind.unknown &&
      kindType != VoucherKind.reversal &&
      hasKnownDirection &&
      hasValidCurrency &&
      amount.isFinite &&
      paymentId.isNotEmpty;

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
    final incoming = _voucherNum(json['in'], 'summary.in');
    final outgoing = _voucherNum(json['out'], 'summary.out');
    if (incoming < 0 || outgoing < 0) {
      throw const FormatException('إجمالي العملة لا يمكن أن يكون سالبًا');
    }
    return VoucherCurrencyTotals(
      inAmount: incoming,
      outAmount: outgoing,
      net: _voucherNum(json['net'], 'summary.net'),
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
      count: _nonNegativeInteger(json['count'], 'summary.count'),
      inUsd: _voucherNum(json['in_usd'], 'summary.in_usd'),
      outUsd: _voucherNum(json['out_usd'], 'summary.out_usd'),
      netUsd: _voucherNum(json['net_usd'], 'summary.net_usd'),
      unconvertedCount:
          _nonNegativeInteger(json['unconverted_count'], 'summary.unconverted_count'),
      byCurrency: currencies,
    );
  }
}

int _nonNegativeInteger(dynamic value, String field) {
  final number = _voucherNum(value, field);
  if (number < 0 || number != number.round()) {
    throw FormatException('عدد غير صالح في $field');
  }
  return number.toInt();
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
    if (rows is! List || summaryJson is! Map) {
      throw const FormatException('استجابة صفحة السندات غير مكتملة');
    }
    final page = _nonNegativeInteger(json['page'], 'page');
    final total = _nonNegativeInteger(json['total'], 'total');
    if (page < 1) {
      throw const FormatException('رقم صفحة السندات غير صالح');
    }
    return VoucherPage(
      vouchers: rows.map((row) {
        if (row is! Map) {
          throw const FormatException('يحتوي سجل السندات على صف غير صالح');
        }
        return VoucherItem.fromJson(Map<String, dynamic>.from(row));
      }).toList(),
      page: page,
      total: total,
      hasMore: json['has_more'] == true,
      summary: VoucherSummary.fromJson(Map<String, dynamic>.from(summaryJson)),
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
