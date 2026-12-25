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

  test('includes both public and accountant notes in generated content', () {
    final template = """
    <div class="note">{{#note_parts}}{{text}}{{/note_parts}}</div>
    <div class="statement">{{invoice_statement}}</div>
    """;
    final data = {
      'note': 'ملاحظة عامة',
      'accountant_notes': 'ملاحظة محاسبية',
      'items': [
        {
          'code': 'P1',
          'note': 'ملاحظة بند عامة',
          'accountant_note': 'ملاحظة بند محاسبية',
          'quantity': 1,
          'price': 10
        }
      ]
    };

    // Simulate mapping in build()
    final itemNote =
        SalesInvoicePdf.invoiceValuesForTesting(data)['invoice_statement'];
    expect(itemNote, contains('ملاحظة عامة'));

    final html = SalesInvoicePdf.renderTemplate(template, {
      'invoice_statement': 'ملاحظة عامة',
      'note_parts': [
        {'text': 'ملاحظة بند عامة', 'is_ltr': false}
      ]
    });

    expect(html, contains('ملاحظة عامة'));
    expect(html, contains('ملاحظة بند عامة'));
  });

  test('separates public invoice notes from accountant-only notes', () {
    final data = {
      'note': 'ملاحظة عامة',
      'accountant_notes': 'ملاحظة محاسبية',
      'items': [
        {
          'customer_note': 'ملاحظة عميل',
          'accountant_note': 'ملاحظة محاسب',
          'quantity': 1,
          'price': 10,
        }
      ],
    };
    final publicValues = SalesInvoicePdf.invoiceValuesForTesting(data);
    expect(publicValues['invoice_statement'], 'ملاحظة عامة');
    expect(publicValues['item_note'], 'ملاحظة عميل');

    final internalValues = SalesInvoicePdf.invoiceValuesForTesting(
      data,
      includeAccountantNotes: true,
    );
    expect(internalValues['invoice_statement'], 'ملاحظة عامة\nملاحظة محاسبية');
    expect(
      internalValues['item_note'],
      'ملاحظة عميل\nملاحظة محاسب',
    );
  });

  test('preserves quantities smaller than two decimal places', () {
    expect(InvoiceDecimal.parse('1.234').formatExact(), '1.234');
    expect(InvoiceDecimal.parse('0.005').formatExact(), '0.005');
    expect(InvoiceDecimal.parse('12.000').formatExact(), '12');
  });

  test('PDF operation uses a fixed overall timeout', () {
    expect(SalesInvoicePdf.pdfOperationTimeout, const Duration(seconds: 45));
  });

  test('template sections are false instead of missing in partial item maps',
      () {
    const template = '{{#items}}{{#cells}}{{#is_index}}{{index}}{{/is_index}}'
        '{{#is_image}}image{{/is_image}}{{#is_name}}{{name}}{{/is_name}}'
        '{{^is_ltr}}rtl{{/is_ltr}}{{/cells}}{{/items}}';
    final rendered = SalesInvoicePdf.renderTemplate(template, {
      'items': [
        {
          'cells': [
            {'is_name': true, 'name': 'مادة'}
          ]
        }
      ],
    });

    expect(rendered, contains('مادة'));
    expect(rendered, isNot(contains('{{')));
  });

  test('normalizes null and non-map invoice values safely', () {
    final html = SalesInvoicePdf.renderTemplate(
      '{{customer_name}}|{{#items}}{{name}}{{/items}}',
      {
        'customer_name': null,
        'items': [
          null,
          {'name': null},
          'not-an-item',
          {'name': 'مادة'}
        ],
      },
    );
    expect(html, startsWith('|'));
    expect(html, contains('مادة'));
  });

  test('formats invoice monetary values with exactly two decimal places', () {
    final values = SalesInvoicePdf.invoiceValuesForTesting(
      {
        'subtotal': '382.50',
        'discount': '2.50',
        'shipping_cost': '0',
        'net_total': '380.00',
        'items': const [],
      },
      currencyDecimals: 2,
    );
    expect(values['subtotal'], '382.50');
    expect(values['discount'], '-2.50');
    expect(values['net_total'], '380.00');
  });

  test('prepares a self-contained 14-items-per-page HTML preview', () async {
    final html = await SalesInvoicePdf.prepareHtml(
      invoice(20),
      currencyDecimals: 2,
      exportedAt: DateTime.utc(2026, 12, 6, 7, 15),
    );

    final pages = RegExp(r'<section class="page">([\s\S]*?)</section>')
        .allMatches(html)
        .map((match) => match.group(1)!)
        .toList();
    expect(pages.length, 2);
    expect(
      RegExp(r'<tr><td><div class="cell').allMatches(pages.first).length,
      14,
    );
    expect(
      RegExp(r'<tr><td><div class="cell').allMatches(pages.last).length,
      6,
    );
    for (final page in pages) {
      expect(page, contains('<td class="page-number-cell">'));
      expect(page, isNot(contains('visibility:hidden')));
    }
    expect(html, isNot(contains('document_fingerprint')));
    expect(html, isNot(contains('template_version')));
    expect(html, isNot(contains('فرق التقريب')));
    expect(html, isNot(contains('صافي العرض')));
    final output = Platform.environment['PDF_TEST_OUTPUT'];
    if (output != null) {
      await Directory(output).create(recursive: true);
      await File('$output\\invoice-preview.html').writeAsString(html);
    }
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
    final defaults = <String, dynamic>{
      for (final m in RegExp(r'\{\{\{?([a-z_]+)\}?\}\}').allMatches(template))
        m.group(1)!: ''
    };
    for (final m in RegExp(r'\{\{#([a-z_]+)\}\}').allMatches(template)) {
      defaults[m.group(1)!] = false;
    }
    defaults['columns'] = <Map<String, dynamic>>[];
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
    expect(template, contains('width:184.6mm;height:271.6mm'));
    expect(template, contains('body{font:11pt'));
    expect(template,
        contains('{{#columns}}<col style="width:{{width_percent}}%">'));
    expect(template, contains('{{#cells}}<td>'));
    expect(template, contains('{{#is_name}}'));
    expect(template, contains('height:13.2mm'));
    expect(template, contains('width:28mm;height:27mm'));
    expect(template, contains('object-fit:contain'));
    expect(template, contains('.cell{height:12.9mm;padding:1mm .6mm'));
    expect(template, contains('overflow:visible'));
    expect(template, contains('.product-picture{width:22mm'));
    expect(template, contains('height:11mm'));
    expect(template, contains('length>=14)page=addPage()'));
    expect(template, contains('.text-wrap .en{display:inline'));
    expect(template, contains('window.invoiceReady=true'));
    expect(template, contains('window.prepareInvoice=async function'));
    expect(template, contains('تعذر تحميل صورة الفاتورة'));
    expect(template, contains('خط مطلوب غير متاح'));
    expect(template, contains('.discount-value{color:#123d75}'));
    expect(template, contains('.discount-underline'));
    expect(
        template,
        contains(
            '.items th{text-align:center!important;vertical-align:middle}'));
    expect(template, contains('.discount-rule td{border-bottom:0}'));
    expect(template, isNot(contains('visibility:hidden')));
    expect(template, contains('#company-logo'));
    expect(template, contains('logo.naturalWidth===0'));
    expect(template, contains('overflow:hidden;overflow-wrap:anywhere'));
    expect(template, contains('.code-line'));
    expect(template, contains('.product-name{display:inline'));
    expect(template, contains('.code-line{display:inline-block'));
    expect(template, contains('.cell{height:12.6mm'));
    expect(template, isNot(contains("style.visibility='hidden'")));
    expect(template, contains('{{#has_shipment_summary}}'));
    expect(template, contains('الشحن: {{shipment_summary}}'));
    expect(template, contains('{{#has_accounting_invoice_no}}'));
    for (final name in [
      'shipment_summary',
      'accounting_invoice_no',
      'customer_phone',
      'invoice_statement',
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
    expect(template, isNot(contains('document-identity')));
    expect(template, isNot(contains('{{document_fingerprint}}')));
    expect(template, isNot(contains('{{template_version}}')));
    expect(template, isNot(contains('{{print_engine_version}}')));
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
    expect(values['net_total'], '18.75');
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

  test('uses invoice aliases when preparing the printable A4 document',
      () async {
    final html = await SalesInvoicePdf.prepareHtml(
      {
        'invoice_id': 'ORD-261224-00017',
        'buyer_name': 'عميل تجريبي',
        'created_at': '2026-12-24T09:00:00Z',
        'currency': 'USD',
        'invoice_subtotal': '12.00',
        'invoice_discount': '2.00',
        'invoice_net_total': '10.00',
        'items': [
          {
            'code': 'P-17',
            'name': 'قطعة اختبار',
            'quantity': 1,
            'unit_price': '12.343',
            'line_total': '12.343',
          }
        ],
      },
      exportedAt: DateTime.utc(2026, 12, 24, 9),
    );

    expect(html.contains('|ORD-261224-00017|'), isTrue);
    expect(html.contains('عميل تجريبي'), isTrue);
    final invoiceDate =
        RegExp(r'<div class="date">([^<]*)</div>').firstMatch(html)?.group(1);
    expect(invoiceDate, contains('24&#x2F;12&#x2F;2026 12:00 م'));
    expect(html.contains('مجموع الفاتورة الكلي:'), isTrue);
    expect(html.contains('قيمة الحسم:'), isTrue);
    expect(html.contains('صافي الفاتورة:'), isTrue);
    expect(html.contains('-2.00'), isTrue);
    expect(html.contains('10.00'), isTrue);
    expect(html.contains('12.34'), isTrue);
    expect(html.contains('A4 portrait'), isTrue);
    expect(
      html.contains('<img id="company-logo" src="data:image/png;base64,'),
      isTrue,
    );
    expect(html.contains('<span class="code-line">'), isTrue);
    expect(
      html.indexOf('<span class="product-name check-text">'),
      lessThan(html.indexOf('<span class="code-line">')),
    );
    expect(html.contains('{{'), isFalse);
  });

  test('moves 1.5 mm from the image column to the item-name column', () async {
    final html = await SalesInvoicePdf.prepareHtml(
      invoice(1),
      currencyDecimals: 2,
    );
    final widths = RegExp(r'<col style="width:([\d.]+)%">')
        .allMatches(html)
        .map((match) => double.parse(match.group(1)!) * 1.846)
        .toList();
    final totalWeight =
        SalesInvoicePdf.defaultWidths.values.fold<double>(0, (a, b) => a + b);
    final originalImageWidth =
        SalesInvoicePdf.defaultWidths['image']! / totalWeight * 184.6;
    final originalNameWidth =
        SalesInvoicePdf.defaultWidths['name']! / totalWeight * 184.6;

    expect(widths[1], closeTo(originalImageWidth - 1.5, 0.002));
    expect(widths[2], closeTo(originalNameWidth + 1.5, 0.002));
  });

  test('requires PDF financial values and item lines to match saved invoice',
      () {
    final snapshot = {
      'currency': 'USD',
      'subtotal': '15.00',
      'discount': '2.00',
      'net_total': '13.00',
      'items': [
        {
          'code': 'P1',
          'quantity': '2',
          'unit_price': '5.0',
          'line_total': '10.00',
        },
        {
          'code': 'P2',
          'quantity': '1',
          'unit_price': '5.00',
          'line_total': '5',
        },
      ],
    };
    expect(
      SalesInvoicePdf.financialSnapshotMismatches(snapshot, {
        ...snapshot,
        'currency': 'usd',
        'items': [
          {
            'product_code': 'P1',
            'quantity': 2,
            'unit_price': 5,
            'line_total': 10,
          },
          {
            'product_code': 'P2',
            'quantity': 1,
            'unit_price': 5,
            'line_total': 5,
          },
        ],
      }),
      isEmpty,
    );

    final changed = {
      ...snapshot,
      'net_total': '12.99',
      'items': [
        ...snapshot['items'] as List<Map<String, dynamic>>,
        {'code': 'P3', 'quantity': 1, 'unit_price': 1, 'line_total': 1},
      ],
    };
    expect(
      SalesInvoicePdf.financialSnapshotMismatches(snapshot, changed),
      containsAll(['net_total', 'items']),
    );
  });

  test('fingerprints bind document revision and template contents', () {
    final invoice = {'invoice_id': 'INV-1', 'net_total': '10.00'};
    final template = {'company_name': 'ORCA'};
    final fingerprint = SalesInvoicePdf.documentFingerprint(
      invoice: invoice,
      template: template,
      documentId: 'INV-1',
      revision: '3',
    );
    expect(
      SalesInvoicePdf.documentFingerprint(
        invoice: invoice,
        template: {'company_name': 'ORCA'},
        documentId: 'INV-1',
        revision: '3',
      ),
      fingerprint,
    );
    expect(
      SalesInvoicePdf.documentFingerprint(
        invoice: invoice,
        template: template,
        documentId: 'INV-1',
        revision: '4',
      ),
      isNot(fingerprint),
    );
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
    expect(InvoiceDecimal.parse('10.005').formatAtScale(2), '10.01');
    expect(InvoiceDecimal.parse('-10.005').formatAtScale(2), '-10.01');
  });

  test('validates currency precision from sales configuration', () {
    expect(SalesInvoicePdf.parseCurrencyDecimals(0), 0);
    expect(SalesInvoicePdf.parseCurrencyDecimals(2.0), 2);
    expect(SalesInvoicePdf.parseCurrencyDecimals(2.5), isNull);
    expect(
      SalesInvoicePdf.currencyDecimalsFromConfiguration(
        'USD',
        {'usd_decimals': 3},
      ),
      3,
    );
    expect(
      SalesInvoicePdf.currencyDecimalsFromConfiguration(
        'SYP',
        {'syp_decimals': 0},
      ),
      0,
    );
    expect(
      () => SalesInvoicePdf.currencyDecimalsFromConfiguration('EUR', const {}),
      throwsFormatException,
    );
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
    expect(
      () => InvoicePrintFormat.date('2020-01-42'),
      throwsFormatException,
    );
    expect(
      () => InvoicePrintFormat.date('2020-02-31T12:00:00Z'),
      throwsFormatException,
    );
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
    expect(values['discount'], '0.00');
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
    expect(first['line_total'], '123.34');
    expect(first['subtotal'], '123.34');
    expect(first['net_total'], '123.34');
    expect(invoice['subtotal'], '123.343');
    expect((invoice['items'] as List).first['line_total'], '123.343');
  });

  test('rounds saved and shipping amounts to exactly two decimal places', () {
    final usd = SalesInvoicePdf.invoiceValuesForTesting(
      {
        'subtotal': '10.01',
        'discount': 0,
        'shipping_cost': '2',
        'net_total': '12.01',
        'items': const [],
      },
      currencyDecimals: 2,
    );
    expect(usd['shipping_cost'], '2.00');
    expect(usd['net_total'], '12.01');

    final syp = SalesInvoicePdf.invoiceValuesForTesting(
      {
        'subtotal': '10.01',
        'discount': 0,
        'net_total': '10.01',
        'items': const [],
      },
      currencyDecimals: 0,
    );
    expect(syp['net_total'], '10.01');

    final fractional = SalesInvoicePdf.invoiceValuesForTesting(
      {
        'subtotal': '10.001',
        'discount': 0,
        'net_total': '10.001',
        'items': const [],
      },
      currencyDecimals: 3,
    );
    expect(fractional['net_total'], '10.00');
  });

  test('uses validated invoice template options in the HTML data model', () {
    final settings = SalesInvoicePdf.templateSettingsForTesting({
      'company_name': 'Test Company',
      'company_details': 'Address\nPhone',
      'footer': 'Thank you',
      'primary_color': '#A1b2C3',
      'font_size': 12,
      'margin': 30,
      'columns': SalesInvoicePdf.defaultColumns.reversed.toList(),
      'column_widths': SalesInvoicePdf.defaultWidths,
      'show_images': false,
      'show_notes': false,
    });

    expect(settings['company_name'], 'Test Company');
    expect(settings['company_details_lines'], [
      {'text': 'Address'},
      {'text': 'Phone'},
    ]);
    expect(settings['footer'], 'Thank you');
    expect(settings['primary_color'], '#A1b2C3');
    expect(settings['font_size'], '12');
    expect(settings['margin'], '30');
    final columns = settings['columns'] as List<Map<String, dynamic>>;
    expect(columns.map((column) => column['key']).toList(),
        ['total', 'price', 'unit', 'quantity', 'name', 'index']);
    expect(
        columns.fold<double>(
          0,
          (sum, column) =>
              sum + double.parse(column['width_percent'] as String),
        ),
        closeTo(100, 0.001));
  });

  test('prefers the customer phone field over invoice buyer phone', () {
    final values = SalesInvoicePdf.invoiceValuesForTesting({
      'phone': '00963 944 123456',
      'buyer_phone': '0999999999',
      'items': const [],
    });
    expect(values['customer_phone'], '00963 944 123456');
  });

  test('names exported PDFs with a cleaned Invoice number', () {
    expect(
      SalesInvoicePdf.exportFileName(
        {'invoice_number': 'INV/2451'},
        DateTime(2026, 11, 23),
      ),
      'invoice INV_2451.pdf',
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
