import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/customer_statement_pdf_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('builds a formatted Arabic customer statement PDF', () async {
    final bytes = await CustomerStatementPdfScreen.buildForTesting({
      'customer': {
        'full_name': 'زبون تجريبي',
        'company_name': 'شركة تجريبية',
        'customer_id': 'CUS-100',
      },
      'currency': 'USD',
      'finalBalance': 60,
      'needs_manual_review': false,
      'statement': [
        {
          'date': '2026-12-01T10:00:00Z',
          'type': 'دفعة زبون',
          'ref': 'PAY-1',
          'debit': 0,
          'credit': 10,
          'balance': 90,
          'note': '1000 SYP · سعر 100 ل.س/USD',
        },
        {
          'date': '2026-12-02T10:00:00Z',
          'type': 'فاتورة مبيع',
          'ref': 'SAL-1',
          'debit': 50,
          'credit': 0,
          'balance': 140,
          'note': '',
        },
      ],
    });

    expect(bytes.length, greaterThan(1000));
    expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
  });

  test('rejects malformed statement data', () async {
    await expectLater(
      CustomerStatementPdfScreen.buildForTesting({
        'customer': <String, dynamic>{},
        'statement': 'invalid',
      }),
      throwsFormatException,
    );
  });
}
