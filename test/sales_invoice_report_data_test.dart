import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/sales_invoice_report_data.dart';

Map<String, dynamic> _report({
  List<dynamic>? rows,
  Map<String, dynamic>? totals,
  int count = 1,
  int page = 1,
  int pageSize = 25,
}) =>
    {
      'rows': rows ??
          [
            {
              'invoice_id': 'inv-1',
              'invoice_number': '1001',
              'date': '2026-03-17',
              'customer_name': 'Customer',
              'currency': 'USD',
              'subtotal': 120,
              'discount': 5,
              'net_total': 115,
              'paid_usd': 20,
              'balance_due_usd': 95,
              'needs_financial_review': false,
            },
          ],
      'totals': totals ??
          {
            'USD': {
              'count': 1,
              'subtotal': 120,
              'discount': 5,
              'net_total': 115,
            },
          },
      'count': count,
      'page': page,
      'page_size': pageSize,
    };

void main() {
  test('parses a consistent report response', () {
    final report = SalesInvoiceReportData.fromJson(
      _report(),
      requestedPage: 1,
      requestedPageSize: 25,
    );

    expect(report.count, 1);
    expect(report.rows.single['balance_due_usd'], 95);
    expect(report.totals['USD']!['count'], 1);
  });

  test('rejects invalid rows, totals, and pagination metadata', () {
    expect(
      () => SalesInvoiceReportData.fromJson(
        _report(rows: [null]),
        requestedPage: 1,
        requestedPageSize: 25,
      ),
      throwsFormatException,
    );
    expect(
      () => SalesInvoiceReportData.fromJson(
        _report(count: 2),
        requestedPage: 1,
        requestedPageSize: 25,
      ),
      throwsFormatException,
    );
    expect(
      () => SalesInvoiceReportData.fromJson(
        _report(page: 2),
        requestedPage: 1,
        requestedPageSize: 25,
      ),
      throwsFormatException,
    );
  });
}
