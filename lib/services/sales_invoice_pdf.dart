import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:crypto/crypto.dart';
import 'package:mustache_template/mustache_template.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';
import '../app_config.dart';
import '../utils/shipment_summary.dart';
import 'invoice_print_format.dart';

/// Renders the invoice using the HTML template and Headless WebView for PDF generation.
class SalesInvoicePdf {
  static const templateVersion = 'orca-invoice-a4-v10';
  static const engineVersion = 'orca-html-printing-v2';
  static const pdfOperationTimeout = Duration(seconds: 45);
  static const moneyDisplayDecimals = 2;
  static const printableWidthMm = 184.6;
  static const imageColumnTransferMm = 1.5;

  // Keep these constants for backward compatibility if referenced elsewhere.
  static const defaultColumns = [
    'index',
    'image',
    'name',
    'quantity',
    'unit',
    'price',
    'total',
    'note'
  ];
  static const defaultWidths = <String, double>{
    'index': .58,
    'image': 1.58,
    'name': 2.01,
    'quantity': .88,
    'unit': .7,
    'price': .97,
    'total': 1.12,
    'note': 1.56,
  };

  static String exportFileName(
    Map<String, dynamic> invoice,
    DateTime exportedAt,
  ) {
    final invoiceNumber = _safeText(
      _firstPresent([invoice['invoice_number'], invoice['invoice_id']]),
      fallback: 'invoice',
    );
    final safeInvoiceNumber = invoiceNumber
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return 'invoice ${safeInvoiceNumber.isEmpty ? 'invoice' : safeInvoiceNumber}.pdf';
  }

  static String _decimalKey(InvoiceDecimal value) {
    var coefficient = value.coefficient;
    var scale = value.scale;
    while (scale > 0 && coefficient.remainder(BigInt.from(10)) == BigInt.zero) {
      coefficient ~/= BigInt.from(10);
      scale--;
    }
    return '$coefficient/$scale';
  }

  static int? parseCurrencyDecimals(dynamic value) {
    if (value is int && value >= 0 && value <= 4) return value;
    if (value is num &&
        value.isFinite &&
        value == value.roundToDouble() &&
        value >= 0 &&
        value <= 4) {
      return value.toInt();
    }
    return null;
  }

  static int currencyDecimalsFromConfiguration(
    String currency,
    Map<String, dynamic> configuration,
  ) {
    final normalizedCurrency = currency.trim().toUpperCase();
    final key = normalizedCurrency == 'USD'
        ? 'usd_decimals'
        : normalizedCurrency == 'SYP'
            ? 'syp_decimals'
            : null;
    final decimals =
        key == null ? null : parseCurrencyDecimals(configuration[key]);
    if (decimals == null) {
      throw FormatException('دقة العملة $normalizedCurrency غير متوفرة');
    }
    return decimals;
  }

  static Future<Uint8List> build(
    Map<String, dynamic> invoice, {
    Map<String, dynamic>? template,
    Uint8List? logoBytes,
    Map<String, Uint8List> productImages = const {},
    int currencyDecimals = 2,
    DateTime? exportedAt,
    Map<String, String> documentIdentity = const {},
    bool includeAccountantNotes = false,
  }) async {
    final html = await prepareHtml(
      invoice,
      template: template,
      logoBytes: logoBytes,
      productImages: productImages,
      currencyDecimals: currencyDecimals,
      exportedAt: exportedAt,
      documentIdentity: documentIdentity,
      includeAccountantNotes: includeAccountantNotes,
    );
    return buildFromHtml(html);
  }

  static Future<String> prepareHtml(
    Map<String, dynamic> invoice, {
    Map<String, dynamic>? template,
    Uint8List? logoBytes,
    Map<String, Uint8List> productImages = const {},
    int currencyDecimals = 2,
    DateTime? exportedAt,
    Map<String, String> documentIdentity = const {},
    bool includeAccountantNotes = false,
  }) async {
    if (currencyDecimals < 0 || currencyDecimals > 4) {
      throw const FormatException('دقة العملة غير صالحة للطباعة');
    }
    // 1. Load HTML and Assets
    final htmlTemplate = await rootBundle.loadString('Invoice.html');

    final fontCalibriRegular =
        await _getAssetAsDataUri('assets/fonts/calibri.ttf', 'font/ttf');
    final fontCalibriBold =
        await _getAssetAsDataUri('assets/fonts/calibrib.ttf', 'font/ttf');
    final fontTimesRegular =
        await _getAssetAsDataUri('assets/fonts/times.ttf', 'font/ttf');
    final fontTimesBold =
        await _getAssetAsDataUri('assets/fonts/timesbd.ttf', 'font/ttf');
    final productPlaceholderUri = await _getAssetAsDataUri(
      'assets/images/product_placeholder.png',
      'image/png',
    );

    String companyLogoUri;
    if (logoBytes != null) {
      companyLogoUri = _imageDataUri(logoBytes);
      if (companyLogoUri.isEmpty) {
        companyLogoUri =
            await _getAssetAsDataUri('assets/icon/app_logo.png', 'image/png');
      }
    } else {
      companyLogoUri =
          await _getAssetAsDataUri('assets/icon/app_logo.png', 'image/png');
    }
    if (companyLogoUri.isEmpty) {
      throw StateError('تعذر تحميل شعار الشركة للطباعة');
    }

    // 2. Data Mapping
    final isUnsynced = invoice['is_unsynced'] == true;
    final isOrder =
        invoice['kind'] == 'order' || invoice['kind'] == 'order_draft';
    final isDraft =
        isUnsynced || invoice['status']?.toString().toLowerCase() == 'draft';

    final isSalesReturn = invoice['kind'] == 'sales_return';
    final templateSettings = _templateSettings(template);
    final columns = templateSettings['columns'] as List<Map<String, dynamic>>;
    final invoiceType = isSalesReturn
        ? 'إشعار دائن - فاتورة مرتجع'
        : invoice['sync_uncertain'] == true
            ? 'مسودة محلية - حالة الإرسال غير مؤكدة'
            : isUnsynced
                ? (invoice['kind'] == 'order_draft'
                    ? 'مسودة طلب غير متزامنة'
                    : 'مسودة غير متزامنة')
                : (isDraft ? 'مسودة' : (isOrder ? 'كشف طلب' : 'فاتورة مبيعات'));

    final currency = _safeText(invoice['currency'], fallback: r'$');
    dynamic itemsValue = invoice['items'];
    if (itemsValue is! List) {
      debugPrint('Invoice PDF normalized missing items to an empty list');
      itemsValue = const <dynamic>[];
    }
    final rawItems =
        itemsValue.whereType<Map>().map(Map<String, dynamic>.from).toList();

    final mappedItems = rawItems.map((item) {
      final code = _safeText(item['code']);
      final productImage = _getImageDataUri(code, productImages);
      final itemNote = _itemNoteForPdf(
        item,
        includeAccountantNotes: includeAccountantNotes,
      );

      return <String, dynamic>{
        'cells': columns.map((column) {
          switch (column['key']) {
            case 'index':
              return {'is_index': true, 'index': ''};
            case 'image':
              return {
                'is_image': true,
                'image_src': productImage ?? productPlaceholderUri,
                'has_image': true,
              };
            case 'name':
              return {
                'is_name': true,
                'name_parts': _splitMixedText(
                    _safeText(item['name_snapshot'] ?? item['name'])),
                'code': code,
                'has_code': code.trim().isNotEmpty,
              };
            case 'quantity':
              return {
                'is_quantity': true,
                'quantity': _safeInvoiceDecimal(item['quantity'])
                    .formatExactWithoutRounding(currencyDecimals),
              };
            case 'unit':
              return {'is_unit': true, 'unit': _safeText(item['unit'])};
            case 'price':
              return {
                'is_price': true,
                'unit_price': _safeInvoiceDecimal(_firstPresent([
                  item['unit_price'],
                  item['price'],
                  item['unit_price_snapshot'],
                ])).formatAtScale(moneyDisplayDecimals),
              };
            case 'total':
              return {
                'is_total': true,
                'line_total':
                    _lineTotal(item).formatAtScale(moneyDisplayDecimals),
              };
            case 'note':
              return {
                'is_note': true,
                'note_parts': _splitMixedText(itemNote),
              };
          }
          throw StateError('عمود فاتورة غير معروف');
        }).toList(),
      };
    }).toList();

    const itemsPerPage = 14;
    final totalPages =
        mappedItems.isEmpty ? 1 : (mappedItems.length / itemsPerPage).ceil();
    final pages = <Map<String, dynamic>>[];

    final totalQuantity = rawItems.fold<InvoiceDecimal>(
      InvoiceDecimal.parse(0),
      (sum, item) => sum + _safeInvoiceDecimal(item['quantity']),
    );

    for (int i = 0; i < totalPages; i++) {
      final start = i * itemsPerPage;
      final end = (start + itemsPerPage) > mappedItems.length
          ? mappedItems.length
          : (start + itemsPerPage);
      final pageItems =
          mappedItems.sublist(start, end).asMap().entries.map((entry) {
        final item = Map<String, dynamic>.from(entry.value);
        item['index'] = start + entry.key + 1;
        for (final cell in item['cells'] as List<Map<String, dynamic>>) {
          if (cell['is_index'] == true) {
            cell['index'] = item['index'];
          }
        }
        return item;
      }).toList();

      pages.add({
        'page_number': i + 1,
        'is_last_page': i == totalPages - 1,
        'items': pageItems,
      });
    }

    final data = <String, dynamic>{
      'company_logo_src': companyLogoUri,
      ...templateSettings,
      'font_calibri_regular_src': fontCalibriRegular,
      'font_calibri_bold_src': fontCalibriBold,
      'font_times_regular_src': fontTimesRegular,
      'font_times_bold_src': fontTimesBold,
      'invoice_number': _safeText(
        _firstPresent([invoice['invoice_number'], invoice['invoice_id']]),
      ),
      'accounting_invoice_no':
          _safeText(invoice['accounting_invoice_no']).trim(),
      'invoice_date': _safePrintDate(
        _firstPresent([
          invoice['invoice_date'],
          invoice['created_at'],
          invoice['date'],
        ]),
      ),
      'customer_name': _safeText(
        _firstPresent([
          invoice['customer_name'],
          invoice['buyer_name'],
          invoice['full_name'],
          invoice['username'],
        ]),
      ),
      'invoice_type': invoiceType,
      'invoice_statement': _invoiceStatementForPdf(
        invoice,
        includeAccountantNotes: includeAccountantNotes,
      ),
      'subtotal_label':
          isSalesReturn ? 'إجمالي المرتجع الكلي:' : 'مجموع الفاتورة الكلي:',
      'discount_label': isSalesReturn ? 'الحسم الموزع:' : 'قيمة الحسم:',
      'net_total_label': isSalesReturn ? 'صافي المرتجع:' : 'صافي الفاتورة:',
      'shipment_summary': _shipmentSummary(invoice),
      'has_detail_row': _shipmentSummary(invoice).isNotEmpty ||
          (invoice['accounting_invoice_no'] ?? '').toString().trim().isNotEmpty,
      'currency': _safeText(currency, fallback: r'$'),
      'payment_method': _safeText(invoice['payment_method'], fallback: 'آجل'),
      ..._financialValues(invoice, rawItems, exportedAt, currencyDecimals),
      'total_quantity': invoice['total_quantity'] == null
          ? totalQuantity.formatExact()
          : _safeInvoiceDecimal(invoice['total_quantity']).formatExact(),
      'total_pages': totalPages,
      'pages': pages,
    };
    data['has_shipping_cost'] =
        data['shipping_cost'].toString().trim().isNotEmpty;

    final hasShipment = _shipmentSummary(invoice).isNotEmpty;
    final hasOriginalNo = data['accounting_invoice_no'].toString().isNotEmpty;
    data['has_shipment_summary'] = hasShipment;
    data['has_accounting_invoice_no'] = hasOriginalNo;
    data['shipment_colspan'] = hasOriginalNo ? 2 : 4;
    data['invoice_no_colspan'] = hasShipment ? 2 : 4;
    data['has_customer_phone'] =
        data['customer_phone'].toString().trim().isNotEmpty;
    data['has_invoice_statement'] =
        data['invoice_statement'].toString().trim().isNotEmpty;
    data['discount_present'] =
        data['discount_present'].toString().trim().isNotEmpty;
    final pageGlobals = Map<String, dynamic>.from(data)..remove('pages');
    data['pages'] = pages
        .map((page) => <String, dynamic>{...pageGlobals, ...page})
        .toList();

    // 3. Mustache Rendering
    final renderedHtml = renderTemplate(htmlTemplate, data);
    return renderedHtml;
  }

  static Future<Uint8List> buildFromHtml(String html) async =>
      await _convertHtmlToPdf(html);

  /// Mustache sections accept only bool/List/Map/function, so every value is
  /// normalised first (null -> '', numbers -> text) before rendering.
  @visibleForTesting
  static String renderTemplate(String htmlTemplate, Map<String, dynamic> data) {
    final templateEngine = Template(htmlTemplate, htmlEscapeValues: true);
    final sectionNames = RegExp(r'\{\{[#^]([a-zA-Z0-9_]+)\}\}')
        .allMatches(htmlTemplate)
        .map((match) => match.group(1)!)
        .toSet();
    final variableNames = RegExp(r'\{\{\{?([a-zA-Z0-9_]+)\}?\}\}')
        .allMatches(htmlTemplate)
        .map((match) => match.group(1)!)
        .toSet();
    final braceVariableNames = RegExp(r'\{\{([a-zA-Z0-9_]+)\}\}')
        .allMatches(htmlTemplate)
        .map((match) => match.group(1)!)
        .toSet();
    variableNames.addAll(braceVariableNames);
    return templateEngine.renderString(
      _safeTemplateValue(
        data,
        sectionNames: sectionNames,
        variableNames: variableNames,
      ),
    );
  }

  static dynamic _safeTemplateValue(
    dynamic value, {
    Set<String>? sectionNames,
    Set<String>? variableNames,
  }) {
    if (value == null) return '';
    if (value is bool || value is String) return value;
    if (value is num) return value.toString();
    if (value is Map) {
      final normalized = value.map(
        (k, v) => MapEntry(
          k.toString(),
          _safeTemplateValue(
            v,
            sectionNames: sectionNames,
            variableNames: variableNames,
          ),
        ),
      );
      if (sectionNames != null) {
        for (final sectionName in sectionNames) {
          normalized.putIfAbsent(sectionName, () => false);
        }
      }
      if (variableNames != null) {
        for (final variableName in variableNames) {
          normalized.putIfAbsent(
            variableName,
            () => sectionNames?.contains(variableName) == true ? false : '',
          );
        }
      }
      return normalized;
    }
    if (value is Iterable) {
      return value
          .map(
            (item) => _safeTemplateValue(
              item,
              sectionNames: sectionNames,
              variableNames: variableNames,
            ),
          )
          .toList();
    }
    return value.toString();
  }

  /// Logs the technical error and returns a short Arabic message for the user.
  static String friendlyError(Object error, [StackTrace? stack]) {
    debugPrint('Invoice export failed: $error\n${stack ?? ''}');
    return 'تعذر إنشاء الفاتورة. يرجى المحاولة مرة أخرى، وإذا استمرت المشكلة '
        'فتواصل مع الدعم الفني.';
  }

  static String _shipmentSummary(Map<String, dynamic> invoice) {
    final stored = _safeText(invoice['shipment_summary']).trim();
    if (stored.isNotEmpty) return stored;
    final shipmentData = invoice['shipment_data'];
    if (shipmentData is Map) {
      try {
        return ShipmentSummary.formatAll(
          Map<String, dynamic>.from(shipmentData),
        );
      } catch (error, stack) {
        debugPrint(
          'Invoice PDF ignored invalid shipment data: $error\n$stack',
        );
      }
    }
    return '';
  }

  static String _formatNotes(Iterable<dynamic> values) {
    final seen = <String>{};
    final result = <String>[];
    for (final v in values) {
      final s = _safeText(v).trim();
      if (s.isNotEmpty && seen.add(s)) {
        result.add(s);
      }
    }
    return result.join('\n');
  }

  static String _itemNoteForPdf(
    Map<String, dynamic> item, {
    required bool includeAccountantNotes,
  }) =>
      _formatNotes([
        _firstPresent([item['customer_note'], item['note']]),
        if (includeAccountantNotes) item['accountant_note'],
      ]);

  static String _invoiceStatementForPdf(
    Map<String, dynamic> invoice, {
    required bool includeAccountantNotes,
  }) =>
      _formatNotes([
        _firstPresent([invoice['note'], invoice['notes']]),
        if (includeAccountantNotes) invoice['accountant_notes'],
      ]);

  static dynamic _firstPresent(Iterable<dynamic> values) {
    for (final value in values) {
      if (value != null && (value is! String || value.trim().isNotEmpty)) {
        return value;
      }
    }
    return null;
  }

  static String _safeText(dynamic value, {String fallback = ''}) {
    if (value == null) return fallback;
    if (value is String) return value.trim().isEmpty ? fallback : value;
    if (value is num || value is bool) return value.toString();
    return fallback;
  }

  static InvoiceDecimal _safeInvoiceDecimal(dynamic value) {
    try {
      return InvoiceDecimal.parse(value);
    } catch (error, stack) {
      debugPrint(
        'Invoice PDF ignored invalid decimal $value: $error\n$stack',
      );
      return InvoiceDecimal(BigInt.zero, 0);
    }
  }

  static String _safePrintDate(dynamic value) {
    try {
      return InvoicePrintFormat.date(value);
    } catch (error, stack) {
      debugPrint('Invoice PDF ignored invalid date $value: $error\n$stack');
      return 'غير متوفر';
    }
  }

  static String _safePhone(dynamic value) {
    try {
      return InvoicePrintFormat.phone(value);
    } catch (error, stack) {
      debugPrint('Invoice PDF ignored invalid phone $value: $error\n$stack');
      return '';
    }
  }

  static InvoiceDecimal _lineTotal(Map<String, dynamic> item) {
    final stored = _firstPresent(
      [item['line_total'], item['total_price'], item['total']],
    );
    if (stored != null) return _safeInvoiceDecimal(stored);
    final quantity = _safeInvoiceDecimal(item['quantity']);
    final price = _safeInvoiceDecimal(
      _firstPresent(
        [item['unit_price'], item['price'], item['unit_price_snapshot']],
      ),
    );
    return quantity * price;
  }

  static Map<String, String> _financialValues(
    Map<String, dynamic> invoice,
    List<Map<String, dynamic>> items,
    DateTime? exportedAt,
    int currencyDecimals,
  ) {
    final storedSubtotal =
        _firstPresent([invoice['subtotal'], invoice['invoice_subtotal']]);
    final subtotal = storedSubtotal == null
        ? items.fold<InvoiceDecimal>(
            InvoiceDecimal.parse(0), (sum, item) => sum + _lineTotal(item))
        : _safeInvoiceDecimal(storedSubtotal);
    final rawDiscount = _safeInvoiceDecimal(
      _firstPresent([invoice['discount'], invoice['invoice_discount']]),
    );
    final discount =
        InvoiceDecimal(rawDiscount.coefficient.abs(), rawDiscount.scale);
    final shipping = _safeInvoiceDecimal(invoice['shipping_cost']);
    final storedNet =
        _firstPresent([invoice['net_total'], invoice['invoice_net_total']]);
    final net = storedNet == null
        ? subtotal - discount + shipping
        : _safeInvoiceDecimal(storedNet);
    final subtotalText = subtotal.formatAtScale(moneyDisplayDecimals);
    final discountText =
        discount.formatAtScale(moneyDisplayDecimals).replaceFirst('-', '');
    final netText = net.formatAtScale(moneyDisplayDecimals);
    final phone = _firstPresent([
          invoice['phone'],
          invoice['customer_phone'],
          invoice['buyer_phone'],
        ]) ??
        '';
    return {
      'customer_phone': _safePhone(phone),
      'subtotal': subtotalText,
      'discount': discount.coefficient == BigInt.zero
          ? InvoiceDecimal.formatScaled(BigInt.zero, moneyDisplayDecimals)
          : '-$discountText',
      'discount_present': discount.coefficient == BigInt.zero ? '' : 'yes',
      'shipping_cost': shipping.coefficient == BigInt.zero
          ? ''
          : shipping.formatAtScale(moneyDisplayDecimals),
      'net_total': netText,
      'currency_decimals': currencyDecimals.toString(),
      'print_date': InvoicePrintFormat.date(exportedAt ?? DateTime.now()),
    };
  }

  @visibleForTesting
  static Map<String, String> invoiceValuesForTesting(
    Map<String, dynamic> invoice, {
    int currencyDecimals = 2,
    DateTime? exportedAt,
    bool includeAccountantNotes = false,
  }) {
    final itemsValue = invoice['items'];
    final items = itemsValue is List
        ? itemsValue.whereType<Map>().map(Map<String, dynamic>.from).toList()
        : <Map<String, dynamic>>[];
    return {
      'line_total':
          (items.isEmpty ? InvoiceDecimal.parse(0) : _lineTotal(items.first))
              .formatAtScale(moneyDisplayDecimals),
      'item_note': items.isEmpty
          ? ''
          : _itemNoteForPdf(
              items.first,
              includeAccountantNotes: includeAccountantNotes,
            ),
      'invoice_statement': _invoiceStatementForPdf(
        invoice,
        includeAccountantNotes: includeAccountantNotes,
      ),
      ..._financialValues(invoice, items, exportedAt, currencyDecimals),
    };
  }

  static List<String> financialSnapshotMismatches(
    Map<String, dynamic> displayed,
    Map<String, dynamic> saved,
  ) {
    final mismatches = <String>[];
    if ((displayed['currency'] ?? '').toString().trim().toUpperCase() !=
        (saved['currency'] ?? '').toString().trim().toUpperCase()) {
      mismatches.add('currency');
    }
    for (final field in ['subtotal', 'discount', 'net_total']) {
      if (displayed[field] == null || saved[field] == null) {
        mismatches.add(field);
        continue;
      }
      try {
        if (!_sameDecimal(
          InvoiceDecimal.parse(displayed[field]),
          InvoiceDecimal.parse(saved[field]),
        )) {
          mismatches.add(field);
        }
      } on FormatException {
        mismatches.add(field);
      }
    }
    final displayedItems = _financialItemSignatures(displayed['items']);
    final savedItems = _financialItemSignatures(saved['items']);
    if (displayedItems == null ||
        savedItems == null ||
        displayedItems.length != savedItems.length) {
      mismatches.add('items');
    } else {
      for (var index = 0; index < displayedItems.length; index++) {
        if (displayedItems[index] != savedItems[index]) {
          mismatches.add('items');
          break;
        }
      }
    }
    return mismatches;
  }

  static bool _sameDecimal(InvoiceDecimal a, InvoiceDecimal b) {
    final scale = a.scale > b.scale ? a.scale : b.scale;
    return a.coefficient * BigInt.from(10).pow(scale - a.scale) ==
        b.coefficient * BigInt.from(10).pow(scale - b.scale);
  }

  static List<String>? _financialItemSignatures(dynamic rawItems) {
    if (rawItems is! List) return null;
    try {
      return rawItems.map((raw) {
        if (raw is! Map) throw const FormatException('Invalid invoice item');
        final item = Map<String, dynamic>.from(raw);
        final unitPrice = _firstPresent([
          item['unit_price'],
          item['price'],
          item['unit_price_snapshot'],
        ]);
        if (unitPrice == null) throw const FormatException('Missing price');
        return [
          (item['code'] ?? item['product_code'] ?? item['item_code'] ?? '')
              .toString(),
          _decimalKey(InvoiceDecimal.parse(item['quantity'])),
          _decimalKey(InvoiceDecimal.parse(unitPrice)),
          _decimalKey(_lineTotal(item)),
        ].join('|');
      }).toList();
    } on FormatException {
      return null;
    }
  }

  static String documentFingerprint({
    required Map<String, dynamic> invoice,
    required Map<String, dynamic> template,
    required String documentId,
    required String revision,
  }) {
    dynamic sortJson(dynamic value) {
      if (value is Map) {
        final keys = value.keys.map((key) => key.toString()).toList()..sort();
        return {
          for (final key in keys) key: sortJson(value[key]),
        };
      }
      if (value is List) return value.map(sortJson).toList();
      return value;
    }

    final input = jsonEncode(sortJson({
      'document_id': documentId,
      'revision': revision,
      'template_version': templateVersion,
      'engine_version': engineVersion,
      'invoice': invoice,
      'template': template,
    }));
    return sha256.convert(utf8.encode(input)).toString();
  }

  static List<Map<String, dynamic>> _templateColumns(
    Map<String, dynamic>? template,
  ) {
    const labels = <String, String>{
      'index': '#',
      'image': 'صورة المادة',
      'name': 'المادة',
      'quantity': 'عدد الوحدة',
      'unit': 'الوحدة',
      'price': 'سعر الوحدة',
      'total': 'الإجمالي',
      'note': 'الملاحظات',
    };
    final rawColumns = template?['columns'];
    final configured = rawColumns is List
        ? rawColumns.whereType<String>().toList()
        : defaultColumns;
    final showImages = template?['show_images'] != false;
    final showNotes = template?['show_notes'] != false;
    final visible = configured
        .where((key) =>
            labels.containsKey(key) &&
            (key != 'image' || showImages) &&
            (key != 'note' || showNotes))
        .toList();
    if (visible.isEmpty) throw const FormatException('أعمدة الفاتورة فارغة');

    final rawWidths = template?['column_widths'];
    final widths = rawWidths is Map ? rawWidths : defaultWidths;
    final columnWidths = <String, double>{
      for (final key in visible)
        key: widths[key] is num &&
                (widths[key] as num).isFinite &&
                (widths[key] as num) > 0
            ? (widths[key] as num).toDouble()
            : defaultWidths[key]!,
    };
    if (columnWidths.containsKey('image') && columnWidths.containsKey('name')) {
      final totalWidth =
          columnWidths.values.fold<double>(0, (sum, width) => sum + width);
      final imageWidthMm =
          columnWidths['image']! / totalWidth * printableWidthMm;
      final transferMm = imageWidthMm < imageColumnTransferMm
          ? imageWidthMm
          : imageColumnTransferMm;
      final transferWidth = transferMm / printableWidthMm * totalWidth;
      columnWidths['image'] = columnWidths['image']! - transferWidth;
      columnWidths['name'] = columnWidths['name']! + transferWidth;
    }
    final totalWidth =
        columnWidths.values.fold<double>(0, (sum, width) => sum + width);
    return visible.map((key) {
      final value = columnWidths[key]!;
      return {
        'key': key,
        'label': labels[key]!,
        'width_percent': (value / totalWidth * 100).toStringAsFixed(4),
      };
    }).toList();
  }

  static Map<String, dynamic> _templateSettings(
    Map<String, dynamic>? template,
  ) {
    final companyDetails = _templateText(template, 'company_details', '');
    return {
      'company_name':
          _templateText(template, 'company_name', AppConfig.companyName),
      'company_details': companyDetails,
      'has_company_details': companyDetails.trim().isNotEmpty,
      'company_details_lines': companyDetails
          .split(RegExp(r'\r?\n'))
          .where((line) => line.trim().isNotEmpty)
          .map((line) => {'text': line})
          .toList(),
      'footer': _templateText(template, 'footer', ''),
      'has_custom_footer':
          _templateText(template, 'footer', '').trim().isNotEmpty,
      'primary_color': _templateColor(template),
      'font_size': _templateNumber(template, 'font_size', 11).toString(),
      'margin': _templateNumber(template, 'margin', 36).toString(),
      'columns': _templateColumns(template),
    };
  }

  @visibleForTesting
  static Map<String, dynamic> templateSettingsForTesting(
    Map<String, dynamic>? template,
  ) =>
      _templateSettings(template);

  static String _templateText(
    Map<String, dynamic>? template,
    String key,
    String fallback,
  ) {
    final value = template?[key];
    return value is String ? value : fallback;
  }

  static String _templateColor(Map<String, dynamic>? template) {
    final value = template?['primary_color'];
    return value is String && RegExp(r'^#[A-Fa-f0-9]{6}$').hasMatch(value)
        ? value
        : '#00658F';
  }

  static num _templateNumber(
    Map<String, dynamic>? template,
    String key,
    num fallback,
  ) {
    final value = template?[key];
    return value is num && value.isFinite ? value : fallback;
  }

  static Future<String> _getAssetAsDataUri(
      String assetPath, String mimeType) async {
    try {
      final bytes = await rootBundle.load(assetPath);
      final assetBytes =
          bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes);
      final b64 = base64Encode(assetBytes);
      return 'data:$mimeType;base64,$b64';
    } catch (error, stack) {
      debugPrint(
        'Invoice PDF asset unavailable $assetPath: $error\n$stack',
      );
      return '';
    }
  }

  static String? _getImageDataUri(
      String code, Map<String, Uint8List> productImages) {
    if (code.isEmpty || !productImages.containsKey(code)) return null;
    return _imageDataUri(productImages[code]!);
  }

  static String _imageDataUri(Uint8List bytes) {
    try {
      return 'data:${_imageMimeType(bytes)};base64,${base64Encode(bytes)}';
    } catch (error, stack) {
      debugPrint('Invoice PDF ignored invalid image bytes: $error\n$stack');
      return '';
    }
  }

  static String _imageMimeType(Uint8List bytes) {
    const pngSignature = [137, 80, 78, 71, 13, 10, 26, 10];
    if (bytes.length >= pngSignature.length &&
        pngSignature.indexed.every((entry) => bytes[entry.$1] == entry.$2)) {
      return 'image/png';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0xff &&
        bytes[1] == 0xd8 &&
        bytes[2] == 0xff &&
        bytes[bytes.length - 2] == 0xff &&
        bytes.last == 0xd9) {
      return 'image/jpeg';
    }
    throw const FormatException('نوع صورة الفاتورة غير مدعوم');
  }

  static List<Map<String, dynamic>> _splitMixedText(String text) {
    if (text.isEmpty) return [];
    final runes = text.runes.toList();
    final List<Map<String, dynamic>> parts = [];

    bool isArabic(int rune) => (rune >= 0x0600 && rune <= 0x06FF);
    bool isLtr(int rune) =>
        (rune >= 0x30 && rune <= 0x39) ||
        (rune >= 0x41 && rune <= 0x5A) ||
        (rune >= 0x61 && rune <= 0x7A) ||
        (rune == 0x2E) ||
        (rune == 0x2D) ||
        (rune == 0x2F) ||
        (rune == 0x5C);

    String currentText = "";
    bool? currentIsLtr;

    for (int i = 0; i < runes.length; i++) {
      final rune = runes[i];
      final char = String.fromCharCode(rune);

      bool direction;
      if (isArabic(rune)) {
        direction = false;
      } else if (isLtr(rune)) {
        direction = true;
      } else {
        direction = currentIsLtr ?? false;
      }

      if (currentIsLtr == null) {
        currentIsLtr = direction;
        currentText = char;
      } else if (direction == currentIsLtr) {
        currentText += char;
      } else {
        parts.add({'text': currentText, 'is_ltr': currentIsLtr});
        currentText = char;
        currentIsLtr = direction;
      }
    }
    if (currentText.isNotEmpty) {
      parts.add({'text': currentText, 'is_ltr': currentIsLtr ?? true});
    }
    return parts;
  }

  static Future<Uint8List> _convertHtmlToPdf(String html) async {
    if (kIsWeb || defaultTargetPlatform == TargetPlatform.android) {
      return _convertHtmlWithPrinting(html);
    }

    final completer = Completer<Uint8List>();
    HeadlessInAppWebView? headlessWebView;
    var preparationStarted = false;

    try {
      headlessWebView = HeadlessInAppWebView(
        initialSize: const Size(794, 1123), // Roughly A4 portrait at 96dpi
        initialData: InAppWebViewInitialData(data: html),
        onReceivedError: (controller, request, error) {
          if (!completer.isCompleted) {
            completer.completeError(
                Exception("تعذر تحميل محرك الطباعة: ${error.description}"));
          }
        },
        onReceivedHttpError: (controller, request, errorResponse) {
          if (!completer.isCompleted) {
            completer.completeError(Exception(
                "خطأ في استجابة محرك الطباعة: ${errorResponse.statusCode}"));
          }
        },
        onLoadStop: (controller, url) async {
          if (preparationStarted || completer.isCompleted) return;
          preparationStarted = true;
          try {
            // Trigger the preparation and validation logic
            await controller.evaluateJavascript(source: """
            (async () => {
              try {
                if (typeof window.prepareInvoice !== 'function') {
                   throw new Error('محرك الطباعة غير جاهز (prepareInvoice missing)');
                }
                await window.prepareInvoice();
              } catch (e) {
                window.invoiceErrors = window.invoiceErrors || [];
                window.invoiceErrors.push(e.message || e.toString());
              }
            })();
          """);

            // Poll for completion (window.invoiceReady)
            int retries = 0;
            while (retries < 100) {
              if (completer.isCompleted) return;
              // Up to 20 seconds
              final ready = await controller.evaluateJavascript(
                      source: "window.invoiceReady") ??
                  false;
              if (ready) break;

              final errors = await controller.evaluateJavascript(
                  source: "window.invoiceErrors");
              if (errors != null && errors is List && errors.isNotEmpty) {
                if (!completer.isCompleted) {
                  completer.completeError(
                      Exception("خطأ في تحقق الفاتورة: ${errors.join(' | ')}"));
                }
                return;
              }

              await Future.delayed(const Duration(milliseconds: 200));
              retries++;
            }

            if (retries >= 100) {
              if (!completer.isCompleted) {
                completer.completeError(Exception(
                    "تجاوز وقت تحميل الفاتورة أو التحقق منها (20 ثانية)"));
              }
              return;
            }

            final preparedHtml = await controller.evaluateJavascript(
              source: """
                (() => {
                  if (window.invoiceReady !== true) {
                    throw new Error('الفاتورة لم تجتز التحقق قبل التصدير');
                  }
                  document.documentElement.setAttribute('data-invoice-ready', 'true');
                  document.querySelectorAll('script').forEach(script => script.remove());
                  return document.documentElement.outerHTML;
                })();
              """,
            );
            if (preparedHtml is! String) {
              throw StateError('تعذر تجهيز HTML المعتمد لإنشاء PDF');
            }
            Uint8List? pdf;
            if (defaultTargetPlatform == TargetPlatform.android) {
              pdf = await _convertHtmlWithPrinting(preparedHtml);
            } else {
              try {
                pdf = await controller.createPdf();
              } catch (error) {
                debugPrint('Invoice native PDF creation failed: $error');
              }
              if (pdf == null || pdf.isEmpty) {
                pdf = await _convertHtmlWithPrinting(preparedHtml);
              }
            }
            _validatePdfBytes(pdf);
            if (!completer.isCompleted) completer.complete(pdf);
          } catch (e) {
            if (!completer.isCompleted) completer.completeError(e);
          }
        },
      );

      await headlessWebView.run();
      return await completer.future.timeout(pdfOperationTimeout);
    } catch (e) {
      if (e is TimeoutException) {
        throw Exception("تجاوز الوقت المسموح لإنشاء الملف (45 ثانية)");
      }
      rethrow;
    } finally {
      await headlessWebView?.dispose();
    }
  }

  static Future<Uint8List> _convertHtmlWithPrinting(String html) async {
    // ignore: deprecated_member_use
    final pdf = await Printing.convertHtml(
      html: html,
      format: PdfPageFormat.a4.copyWith(
        marginTop: 0,
        marginBottom: 0,
        marginLeft: 0,
        marginRight: 0,
      ),
    );
    _validatePdfBytes(pdf);
    return pdf;
  }

  static void _validatePdfBytes(Uint8List pdf) {
    if (pdf.isEmpty) {
      throw const FormatException('استجابة إنشاء PDF فارغة');
    }
    if (pdf.length < 5 ||
        pdf[0] != 0x25 ||
        pdf[1] != 0x50 ||
        pdf[2] != 0x44 ||
        pdf[3] != 0x46 ||
        pdf[4] != 0x2d) {
      throw const FormatException('استجابة إنشاء PDF غير صالحة');
    }
  }
}
