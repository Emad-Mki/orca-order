import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/services/voucher_pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Arabic PDF shaping keeps logical word order in visual output', () {
    expect(
      VoucherPdfService.arabicVisualOrder('سند قبض'),
      'قبض سند',
    );
    expect(
      VoucherPdfService.arabicVisualOrder('شام كاش دولار'),
      'دولار كاش شام',
    );
    expect(
      VoucherPdfService.arabicVisualOrder('شام كاش\nسند قبض'),
      'كاش شام\nقبض سند',
    );
    expect(
      VoucherPdfService.arabicVisualOrder('المرجع\nABC-123\nالملاحظة'),
      'المرجع\nABC-123\nالملاحظة',
    );
  });

  test('builds mixed Arabic receipt and payment vouchers', () async {
    for (final title in ['سند قبض Receipt', 'سند دفع Payment']) {
      final bytes = await VoucherPdfService.build(
        title: title,
        amountText: '1,234.50 USD',
        rows: const [
          ('رقم السند Voucher ID', 'PAY-2026-00123 / RCP-2026-00456'),
          ('طريقة الدفع', 'شام كاش دولار'),
          ('الطرف', 'عماد جلبي'),
          ('نوع السند', 'دفعة'),
          ('الحالة', 'نشط'),
          ('الاسم Name', 'أحمد Smith 012345'),
          ('الملاحظات Notes', 'سطر عربي طويل\nSecond line 55.25'),
          ('مرجع متعدد الأسطر', 'المرجع\nABC-123\nالملاحظة'),
        ],
        generatedAt: '2026-03-17 10:30 UTC',
      );
      expect(bytes.take(4).toList(), [0x25, 0x50, 0x44, 0x46]);
      expect(bytes.length, greaterThan(1000));
    }
  });

  test('voucher PDF pagination handles long multi-line notes', () async {
    final bytes = await VoucherPdfService.build(
      title: 'سند قبض طويل',
      amountText: '987,654.32 USD',
      rows: List.generate(
        100,
        (index) => (
          'الملاحظة Notes $index',
          'شرح عربي طويل للمعاملة رقم $index مع اسم Customer $index '
              'والمبلغ 1,234.50 USD\n'
              'سطر إضافي متعدد اللغات Additional line $index',
        ),
      ),
      generatedAt: '2026-03-17',
    );
    expect(bytes.length, greaterThan(10000));
  });
}
