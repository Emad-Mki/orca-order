class SalesInvoiceReportData {
  final List<Map<String, dynamic>> rows;
  final Map<String, Map<String, dynamic>> totals;
  final int count;
  final int page;
  final int pageSize;

  const SalesInvoiceReportData({
    required this.rows,
    required this.totals,
    required this.count,
    required this.page,
    required this.pageSize,
  });

  factory SalesInvoiceReportData.fromJson(
    Map<String, dynamic> json, {
    required int requestedPage,
    required int requestedPageSize,
  }) {
    final rawRows = json['rows'];
    final rawTotals = json['totals'];
    final count = _integer(json['count'], 'count');
    final page = _integer(json['page'], 'page');
    final pageSize = _integer(json['page_size'], 'page_size');
    if (rawRows is! List || rawTotals is! Map) {
      throw const FormatException('بنية تقرير فواتير المبيعات غير صالحة.');
    }
    if (count < 0 ||
        page != requestedPage ||
        pageSize != requestedPageSize ||
        requestedPage < 1 ||
        requestedPageSize < 1) {
      throw const FormatException('بيانات ترقيم تقرير الفواتير غير متسقة.');
    }
    final lastPage = count == 0 ? 1 : (count + pageSize - 1) ~/ pageSize;
    if (page > lastPage) {
      throw const FormatException('رقم الصفحة يتجاوز عدد صفحات التقرير.');
    }
    final expectedRows = (count - (page - 1) * pageSize).clamp(0, pageSize);
    if (rawRows.length != expectedRows) {
      throw const FormatException(
        'عدد صفوف صفحة تقرير الفواتير لا يطابق العدد الكلي.',
      );
    }

    final rows = <Map<String, dynamic>>[];
    for (var index = 0; index < rawRows.length; index++) {
      final raw = rawRows[index];
      if (raw is! Map) {
        throw FormatException('صف الفاتورة رقم ${index + 1} غير صالح.');
      }
      final row = Map<String, dynamic>.from(raw);
      for (final field in const [
        'invoice_id',
        'invoice_number',
        'date',
        'customer_name',
        'currency',
      ]) {
        if (row[field] is! String) {
          throw FormatException(
            'الحقل $field مفقود أو غير صالح في صف الفاتورة رقم ${index + 1}.',
          );
        }
      }
      if ((row['invoice_id'] as String).trim().isEmpty ||
          !const {'USD', 'SYP'}.contains(row['currency'])) {
        throw FormatException(
            'هوية أو عملة الفاتورة رقم ${index + 1} غير صالحة.');
      }
      for (final field in const ['subtotal', 'discount', 'net_total']) {
        row[field] = _number(
          row[field],
          '$field في صف الفاتورة رقم ${index + 1}',
        );
      }
      for (final field in const ['paid_usd', 'balance_due_usd']) {
        final value = row[field];
        row[field] =
            value == null ? null : _number(value, '$field في الفاتورة');
      }
      if (row['needs_financial_review'] is! bool) {
        throw FormatException(
          'حالة المراجعة المالية غير صالحة في صف الفاتورة رقم ${index + 1}.',
        );
      }
      rows.add(row);
    }

    final totals = <String, Map<String, dynamic>>{};
    var totalsCount = 0;
    for (final entry in rawTotals.entries) {
      final currency = entry.key;
      final raw = entry.value;
      if (currency is! String ||
          !const {'USD', 'SYP'}.contains(currency) ||
          raw is! Map) {
        throw const FormatException('مجاميع تقرير الفواتير غير صالحة.');
      }
      final value = Map<String, dynamic>.from(raw);
      final groupCount = _integer(value['count'], 'totals.$currency.count');
      if (groupCount < 0) {
        throw const FormatException('عدد فواتير المجاميع غير صالح.');
      }
      totalsCount += groupCount;
      value['count'] = groupCount;
      for (final field in const ['subtotal', 'discount', 'net_total']) {
        value[field] = _number(value[field], 'totals.$currency.$field');
      }
      totals[currency] = value;
    }
    if (totalsCount != count) {
      throw const FormatException(
        'عدد الفواتير في المجاميع لا يطابق العدد الكلي للتقرير.',
      );
    }

    return SalesInvoiceReportData(
      rows: List.unmodifiable(rows),
      totals: Map.unmodifiable(totals),
      count: count,
      page: page,
      pageSize: pageSize,
    );
  }

  static int _integer(dynamic value, String field) {
    if (value is! num || !value.isFinite || value != value.truncateToDouble()) {
      throw FormatException('قيمة $field ليست عددًا صحيحًا صالحًا.');
    }
    return value.toInt();
  }

  static double _number(dynamic value, String field) {
    if (value is! num || !value.isFinite) {
      throw FormatException('قيمة $field ليست رقمًا صالحًا.');
    }
    return value.toDouble();
  }
}
