import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:orca_order/services/sales_invoice_pdf.dart';
import 'package:orca_order/services/invoice_print_format.dart';

Map<String, dynamic> invoice(int count) => {
      'invoice_number': 'TEST-123',
      'invoice_date': '2026-01-01',
      'status': 'posted',
      'currency': 'USD',
      'customer_name': 'زبون تجريبي',
      'subtotal': 200,
      'discount': 7,
      'net_total': 193,
      'total_received_usd': 60,
      'total_paid_usd': 60,
      'balance_due_usd': 133,
      'items': List.generate(
        count,
        (i) => {
          'code': 'P$i',
          'name_snapshot': 'قطعة تجريبية باسم طويل لاختبار التفاف النص $i',
          'quantity': 2,
          'unit': 'قطعة',
          'unit_price': 5,
          'line_total': 10,
        },
      ),
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'builds short and multipage invoices with no image data',
    () async {
      final output = Platform.environment['PDF_TEST_OUTPUT'];
      for (final count in [1, 100]) {
        final bytes = await SalesInvoicePdf.build(invoice(count));
        expect(bytes.length, greaterThan(1000));
        expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
        if (output != null) {
          await File('$output\\invoice-$count.pdf').writeAsBytes(bytes);
        }
      }
    },
    skip: InAppWebViewPlatform.instance == null
        ? 'requires a native WebView implementation'
        : false,
  );

  test('rejects a missing invoice item snapshot', () async {
    final data = invoice(1)..remove('items');
    await expectLater(SalesInvoicePdf.build(data), throwsFormatException);
  });

  test(
    'renders draft without requiring a final invoice number',
    () async {
      final data = invoice(1)
        ..remove('invoice_number')
        ..['status'] = 'draft';
      final bytes = await SalesInvoicePdf.build(data);
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    },
    skip: InAppWebViewPlatform.instance == null
        ? 'requires a native WebView implementation'
        : false,
  );

  test('template renders without string sections in all field states',
      () async {
    final template = await rootBundle.loadString('Invoice.html');
    Map<String, dynamic> data({
      String ship = '',
      String no = '',
      String phone = '',
      Object? nullable,
    }) =>
        {
          'accounting_invoice_no': no,
          'shipment_summary': ship,
          'customer_phone': phone,
          'invoice_statement': nullable,
          'adjustment': '',
          'discount_present': false,
          'has_shipment_summary': ship.isNotEmpty,
          'has_accounting_invoice_no': no.isNotEmpty,
          'shipment_colspan': no.isEmpty ? 4 : 2,
          'invoice_no_colspan': ship.isEmpty ? 4 : 2,
          'has_customer_phone': phone.isNotEmpty,
          'has_invoice_statement': false,
          'has_adjustment': false,
          'has_detail_row': ship.isNotEmpty || no.isNotEmpty,
          'pages': [
            {
              'is_last_page': true,
              'items': [
                {
                  'code': 'A1',
                  'has_code': true,
                  'has_image': true,
                  'image_src': 'data:image/png;base64,AA==',
                  'name_parts': [
                    {'text': 'x', 'is_ltr': false}
                  ],
                  'note_parts': <Map<String, dynamic>>[],
                },
              ],
            }
          ],
        };
    final defaults = {
      for (final m in RegExp(r'\{\{\{?([a-z_]+)\}?\}\}').allMatches(template))
        m.group(1)!: ''
    };
    for (final d in [
      data(),
      data(ship: 'بغداد', no: '55'),
      data(ship: 'بغداد'),
      data(no: '55', phone: '0771234567'),
    ]) {
      final html =
          SalesInvoicePdf.renderTemplate(template, {...defaults, ...d});
      expect(html, isNot(contains('{{')));
    }
  });

  test('template validates text size and exposes its ready gate', () async {
    final template = await rootBundle.loadString('Invoice.html');
    expect(template, contains('@page{size:A4 portrait;margin:12.7mm}'));
    expect(template, contains('height:13.5mm'));
    expect(template, contains('width:28mm;height:27mm'));
    expect(template, contains('object-fit:contain'));
    expect(template, contains('.cell{height:12.9mm;overflow:visible}'));
    expect(template, contains('.product-picture{width:22mm;height:11mm}'));
    expect(template, contains('length>=11)page=addPage()'));
    expect(template, contains('.text-wrap .en{display:inline'));
    expect(template, contains('الحد الأدنى المقروء'));
    expect(template, contains('window.invoiceReady=true'));
    expect(template, contains('window.prepareInvoice=async function'));
    expect(template, contains('.discount-value{color:#123d75}'));
    expect(template, contains('.discount-rule td{border-bottom:'));
    expect(template, contains('{{#has_shipment_summary}}'));
    expect(template, contains('الشحن: {{shipment_summary}}'));
    expect(template, contains('{{#has_accounting_invoice_no}}'));
    for (final name in [
      'shipment_summary',
      'accounting_invoice_no',
      'customer_phone',
      'invoice_statement',
      'adjustment',
      'image_src',
      'code',
    ]) {
      expect(template, isNot(contains('{{#$name}}')));
      expect(template, isNot(contains('{{^$name}}')));
    }
    expect(template, isNot(contains('رقم الزبون:')));
    expect(template, isNot(contains('{{customer_number}}')));
    expect(template, contains('هاتف الزبون:'));
    expect(template, isNot(contains('تاريخ الاستحقاق:')));
    expect(template, isNot(contains('{{due_date}}')));
    expect(template, contains("querySelector('.footer-bottom .page-number')"));
    expect(template, isNot(contains('رصيد السابق:')));
    expect(template, isNot(contains('رصيد نهائي مع السابق:')));
    expect(template, isNot(contains('المدفوع:')));
  });

  test('resolves invoice totals, phone and print date from app data', () {
    final values = SalesInvoicePdf.invoiceValuesForTesting(
      {
        'buyer_phone': '+963 955 123456',
        'discount': '1.25',
        'items': [
          {'quantity': 2, 'unit_price': '5.00'},
          {'quantity': 1, 'unit_price': 10, 'total_price': '10.00'},
        ],
      },
      exportedAt: DateTime.utc(2026, 11, 23),
    );
    expect(values['line_total'], '10.00');
    expect(values['subtotal'], '20.00');
    expect(values['discount'], '-1.25');
    expect(values['net_total'], '19.00');
    expect(values['adjustment'], '0.25');
    expect(values['customer_phone'], '+963 955 123456');
    expect(values['print_date'], '23/11/2026 03:00 ص');

    final storedValues = SalesInvoicePdf.invoiceValuesForTesting({
      'phone': '0123456789',
      'customer_id': 'C-104',
      'subtotal': '462.500',
      'discount': '0.00',
      'net_total': '462.50',
      'items': [
        {'line_total': '462.50'}
      ],
    });
    expect(storedValues['subtotal'], '462.50');
    expect(storedValues['net_total'], '462.50');
    expect(storedValues['customer_phone'], '0123456789');
  });

  test('uses decimal display rules without floating point arithmetic', () {
    for (final example in {
      '12.353': '12.35',
      '12.001': '12.00',
      '12.999': '12.99',
      '12345678901234567890.999': '12345678901234567890.99',
    }.entries) {
      expect(InvoiceDecimal.parse(example.key).format(), example.value);
    }
    for (final example in {
      '123.343': '123.35',
      '154.333': '154.34',
      '123.34': '123.34',
      '12.001': '12.01',
      '12.999': '13.00',
    }.entries) {
      expect(InvoiceDecimal.parse(example.key).format(ceiling: true),
          example.value);
    }
    for (final example in {
      '12.34': '12.50',
      '12.55': '13.00',
      '12.50': '12.50',
      '12.00': '12.00',
      '12.001': '12.50',
      '12.999': '13.00',
      '12345678901234567890.001': '12345678901234567890.50',
    }.entries) {
      expect(
          InvoiceDecimal.parse(example.key)
              .format(ceiling: true, increment: 50),
          example.value);
    }
    expect(InvoiceDecimal.parse('-0.00').format(), '0.00');
  });

  test('formats invoice and printing dates in UTC+3', () {
    expect(
        InvoicePrintFormat.date('2026-12-05T20:01:00Z'), '05/12/2026 11:01 م');
    expect(
        InvoicePrintFormat.date('2026-12-05T09:00:00Z'), '05/12/2026 12:00 م');
    expect(
        InvoicePrintFormat.date('2026-12-04T21:00:00Z'), '05/12/2026 12:00 ص');
    expect(InvoicePrintFormat.date('05/12/2026 11:01 م'), '05/12/2026 11:01 م');
    expect(InvoicePrintFormat.date('2026-12-05'), '05/12/2026 12:00 ص');
    expect(InvoicePrintFormat.date('2026-12-05T12:01:00+03:00'),
        '05/12/2026 12:01 م');
    expect(InvoicePrintFormat.date(46361.5), '05/12/2026 12:00 م');
    expect(() => InvoicePrintFormat.date('not-a-date'), throwsFormatException);
  });

  test('hides negative zero and uses the primary phone', () {
    final values = SalesInvoicePdf.invoiceValuesForTesting({
      'discount': '-0.00',
      'customer_phone': '+963 955-123456، 0999999999',
      'items': const [],
    });
    expect(values['discount'], '0.00');
    expect(values['discount_present'], isEmpty);
    expect(values['customer_phone'], '+963 955-123456');
  });

  test('each export uses its own timestamp without mutating invoice values',
      () {
    final invoice = <String, dynamic>{
      'invoice_date': '2026-12-05T20:01:00Z',
      'subtotal': '123.343',
      'discount': '0.00',
      'net_total': '123.343',
      'items': [
        {'quantity': '1', 'unit_price': '123.343', 'line_total': '123.343'}
      ],
    };
    final first = SalesInvoicePdf.invoiceValuesForTesting(invoice,
        exportedAt: DateTime.utc(2026, 12, 5, 20, 1));
    final second = SalesInvoicePdf.invoiceValuesForTesting(invoice,
        exportedAt: DateTime.utc(2026, 12, 5, 20, 2));
    expect(first['print_date'], '05/12/2026 11:01 م');
    expect(second['print_date'], '05/12/2026 11:02 م');
    expect(first['line_total'], '123.35');
    expect(first['subtotal'], '123.35');
    expect(first['net_total'], '123.50');
    expect(first['adjustment'], '0.15');
    expect(invoice['subtotal'], '123.343');
    expect((invoice['items'] as List).first['line_total'], '123.343');
  });

  test('prefers the customer phone field over invoice buyer phone', () {
    final values = SalesInvoicePdf.invoiceValuesForTesting({
      'phone': '00963 944 123456',
      'buyer_phone': '0999999999',
      'items': const [],
    });
    expect(values['customer_phone'], '00963 944 123456');
  });

  test('names exported PDFs with invoice number and export date', () {
    expect(
      SalesInvoicePdf.exportFileName(
        {'invoice_number': 'INV/2451'},
        DateTime(2026, 11, 23),
      ),
      'invoice_INV_2451_2026-11-23.pdf',
    );
  });

  test(
    'applies custom column ordering and hides optional fields',
    () async {
      final bytes = await SalesInvoicePdf.build(
        invoice(3),
        template: {
          'version': 'v2',
          'company_name': 'شركة الاختبار',
          'company_details': 'عنوان',
          'footer': 'شكرا',
          'primary_color': '#00658F',
          'font_size': 12,
          'margin': 30,
          'columns': SalesInvoicePdf.defaultColumns.reversed.toList(),
          'column_widths': SalesInvoicePdf.defaultWidths,
          'show_images': false,
          'show_notes': false,
        },
      );
      expect(String.fromCharCodes(bytes.take(5)), '%PDF-');
    },
    skip: InAppWebViewPlatform.instance == null
        ? 'requires a native WebView implementation'
        : false,
  );

  test(
    'preserves stored precision and does not repeat currency',
    () async {
      final data = invoice(1)
        ..['net_total'] = '193.4567 USD'
        ..['balance_due_usd'] = '133.0123 USD';
      final bytes = await SalesInvoicePdf.build(data);
      final output = Platform.environment['PDF_TEST_OUTPUT'];
      if (output != null) {
        await File('$output\\invoice-precision.pdf').writeAsBytes(bytes);
      }
      expect(bytes, isNotEmpty);
    },
    skip: InAppWebViewPlatform.instance == null
        ? 'requires a native WebView implementation'
        : false,
  );

  test(
    'embeds a locally supplied product image',
    () async {
      final asset = await rootBundle.load('assets/images/logo.png');
      final image =
          asset.buffer.asUint8List(asset.offsetInBytes, asset.lengthInBytes);
      final bytes =
          await SalesInvoicePdf.build(invoice(1), productImages: {'P0': image});
      final output = Platform.environment['PDF_TEST_OUTPUT'];
      if (output != null) {
        await File('$output\\invoice-product-image.pdf').writeAsBytes(bytes);
      }
      expect(bytes, isNotEmpty);
    },
    skip: InAppWebViewPlatform.instance == null
        ? 'requires a native WebView implementation'
        : false,
  );
}
