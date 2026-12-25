import 'package:flutter/material.dart';

import '../models/product.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';
import '../services/csv_export.dart';

enum StockPasteDelimiter {
  comma(','),
  semicolon(';'),
  tab('\t');

  const StockPasteDelimiter(this.value);
  final String value;
}

/// نتيجة تحليل سطر واحد من النص الملصوق.
class StockPasteRow {
  final int lineNumber;
  final String rawCode;
  final Product? product;
  final double? quantity;
  final String? error;

  const StockPasteRow({
    required this.lineNumber,
    required this.rawCode,
    this.product,
    this.quantity,
    this.error,
  });

  bool get isValid => error == null && product != null && quantity != null;
  double? get currentQuantity =>
      product == null ? null : product!.stockQuantity ?? product!.quantity;
  double? get difference => quantity == null || currentQuantity == null
      ? null
      : quantity! - currentQuantity!;
}

/// Parses a two-column delimited file. The delimiter is selected explicitly.
List<StockPasteRow> parseStockPaste(
  String text,
  List<Product> products, {
  StockPasteDelimiter delimiter = StockPasteDelimiter.comma,
}) {
  final byCode = <String, Product>{};
  for (final p in products) {
    byCode.putIfAbsent(_normalize(p.code), () => p);
  }
  final seen = <String>{};
  final rows = <StockPasteRow>[];
  final lines = text.split(RegExp(r'\r?\n'));
  var firstNonEmptyLine = true;
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    if (line.trim().isEmpty) continue;
    final parsed = _parseDelimitedLine(line, delimiter.value);
    final parts = parsed.fields;
    final rawCode = parts.isNotEmpty ? parts[0].trim() : '';
    final rawQty = parts.length > 1 ? parts[1].trim() : '';
    if (firstNonEmptyLine &&
        parsed.error == null &&
        parts.length == 2 &&
        _isHeader(parts[0], parts[1])) {
      firstNonEmptyLine = false;
      continue;
    }
    firstNonEmptyLine = false;

    final key = _normalize(rawCode);
    final product = byCode[key];
    final quantity = parsed.error == null && parts.length == 2
        ? _parseQuantity(rawQty, delimiter)
        : null;
    String? error;
    if (parsed.error != null) {
      error = parsed.error;
    } else if (parts.length != 2) {
      error = 'يجب أن يحتوي السطر على عمودين فقط';
    } else if (rawCode.isEmpty) {
      error = 'رمز المادة فارغ';
    } else if (product == null) {
      error = 'المادة غير موجودة في المخزون';
    } else if (quantity == null) {
      error = 'الكمية غير صالحة';
    } else if (!quantity.isFinite) {
      error = 'الكمية يجب أن تكون رقماً محدوداً';
    } else if (quantity < 0) {
      error = 'الكمية لا يمكن أن تكون سالبة';
    } else if (seen.contains(key)) {
      error = 'الرمز مكرر في النص';
    }
    if (key.isNotEmpty) seen.add(key);
    rows.add(StockPasteRow(
      lineNumber: i + 1,
      rawCode: rawCode,
      product: product,
      quantity: quantity,
      error: error,
    ));
  }
  return rows;
}

({List<String> fields, String? error}) _parseDelimitedLine(
  String line,
  String delimiter,
) {
  final fields = <String>[];
  var field = '';
  var inQuotes = false;
  var closedQuote = false;
  for (var i = 0; i < line.length; i++) {
    final character = line[i];
    if (character == '"') {
      if (inQuotes && i + 1 < line.length && line[i + 1] == '"') {
        field += '"';
        i++;
      } else if (inQuotes) {
        inQuotes = false;
        closedQuote = true;
      } else if (field.isEmpty && !closedQuote) {
        inQuotes = true;
      } else {
        return (fields: fields, error: 'اقتباس CSV غير صالح');
      }
    } else if (!inQuotes && character == delimiter) {
      fields.add(field);
      field = '';
      closedQuote = false;
    } else {
      if (closedQuote && character.trim().isNotEmpty) {
        return (fields: fields, error: 'نص غير متوقع بعد اقتباس CSV');
      }
      field += character;
    }
  }
  if (inQuotes) return (fields: fields, error: 'اقتباس CSV غير مغلق');
  fields.add(field);
  return (fields: fields, error: null);
}

bool _isHeader(String code, String quantity) {
  final normalizedCode = _normalize(code);
  final normalizedQuantity = _normalize(quantity);
  return const {'code', 'الرمز', 'رمز', 'sku'}.contains(normalizedCode) &&
      const {'quantity', 'qty', 'الكمية', 'كمية'}.contains(normalizedQuantity);
}

double? _parseQuantity(String rawQuantity, StockPasteDelimiter delimiter) {
  var normalized = rawQuantity.trim();
  if (delimiter == StockPasteDelimiter.semicolon &&
      RegExp(r'^[+-]?\d+,\d{1,2}$').hasMatch(normalized)) {
    normalized = normalized.replaceFirst(',', '.');
  } else if (normalized.contains(',') &&
      !RegExp(r'^[+-]?\d{1,3}(,\d{3})+(\.\d+)?$').hasMatch(normalized)) {
    return null;
  }
  return tryParseFormattedNumber(normalized);
}

String stockPasteReportCsv(List<StockPasteRow> rows) {
  return buildCsv(
    const [
      'رقم السطر',
      'رمز المادة',
      'اسم المادة',
      'الرصيد الحالي',
      'الرصيد الجديد',
      'الفرق',
      'النتيجة',
    ],
    rows.map((row) => [
          row.lineNumber.toString(),
          row.rawCode,
          row.product?.name ?? '',
          row.currentQuantity?.toString() ?? '',
          row.quantity?.toString() ?? '',
          row.difference?.toString() ?? '',
          row.error ?? 'صالح',
        ]),
  );
}

String _normalize(String value) {
  return value.replaceAll(RegExp(r'\s+'), '').toLowerCase();
}

/// يفتح نافذة لصق CSV، ويعرض معاينة، ثم يضيف الأسطر الصالحة إلى السلة.
/// يعيد عدد الأسطر المضافة (أو null عند الإلغاء).
Future<int?> showStockPasteImportDialog(
  BuildContext context, {
  required StockProvider provider,
  required List<Product> products,
}) {
  return showDialog<int>(
    context: context,
    builder: (_) => _StockPasteImportDialog(
      provider: provider,
      products: products,
    ),
  );
}

class _StockPasteImportDialog extends StatefulWidget {
  final StockProvider provider;
  final List<Product> products;

  const _StockPasteImportDialog({
    required this.provider,
    required this.products,
  });

  @override
  State<_StockPasteImportDialog> createState() =>
      _StockPasteImportDialogState();
}

class _StockPasteImportDialogState extends State<_StockPasteImportDialog> {
  final TextEditingController _input = TextEditingController();
  final TextEditingController _reason = TextEditingController(text: 'استيراد');
  List<StockPasteRow>? _preview;
  StockPasteDelimiter _delimiter = StockPasteDelimiter.comma;

  @override
  void dispose() {
    _input.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _analyze() {
    setState(() {
      _preview = parseStockPaste(
        _input.text,
        widget.products,
        delimiter: _delimiter,
      );
    });
  }

  void _apply() {
    final rows = _preview ?? const <StockPasteRow>[];
    final valid = rows.where((r) => r.isValid).toList();
    final reason = _reason.text.trim();
    if (reason.isEmpty) {
      AppToast.show(context, 'اكتب سبب الاستيراد أولاً', isError: true);
      return;
    }
    if (rows.isEmpty || valid.isEmpty) {
      AppToast.show(context, 'لا توجد أسطر صالحة للإضافة', isError: true);
      return;
    }
    if (valid.length != rows.length) {
      AppToast.show(
        context,
        'صحح جميع أخطاء الفحص قبل إضافة الملف إلى السلة',
        isError: true,
      );
      return;
    }
    for (final row in valid) {
      final product = row.product!;
      widget.provider.setLine(
        StockItem(
          product: product,
          status: product.quantity <= 0 ? StockStatus.out : StockStatus.ok,
        ),
        operation: StockOperation.set,
        quantity: row.quantity!,
        reason: reason,
      );
    }
    Navigator.pop(context, valid.length);
  }

  Future<void> _exportReport(List<StockPasteRow> rows) async {
    try {
      await shareCsvFile(
        stockPasteReportCsv(rows),
        fileName: 'stock-import-preflight.csv',
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(context, 'تعذر تصدير تقرير الفحص: $error', isError: true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final rows = _preview;
    final validCount = rows?.where((r) => r.isValid).length ?? 0;
    final errorRows = rows?.where((r) => !r.isValid).toList() ?? const [];
    final missingCount = errorRows
        .where((row) => row.error == 'المادة غير موجودة في المخزون')
        .length;
    final duplicateCount =
        errorRows.where((row) => row.error == 'الرمز مكرر في النص').length;
    final largestChanges = rows
        ?.where((row) => row.isValid && row.difference != null)
        .toList()
      ?..sort((a, b) => b.difference!.abs().compareTo(a.difference!.abs()));
    return AlertDialog(
      title: const Text('استيراد من CSV'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'الصق سطرًا لكل مادة بعمودين: الرمز والكمية. '
                'تُضاف كتعيين للرصيد بعد مراجعة الرصيد الحالي والجديد والفرق.',
              ),
              const SizedBox(height: 8),
              DropdownButtonFormField<StockPasteDelimiter>(
                initialValue: _delimiter,
                decoration: const InputDecoration(
                  labelText: 'الفاصل بين الأعمدة',
                  border: OutlineInputBorder(),
                ),
                items: const [
                  DropdownMenuItem(
                    value: StockPasteDelimiter.comma,
                    child: Text('CSV — فاصلة ,'),
                  ),
                  DropdownMenuItem(
                    value: StockPasteDelimiter.semicolon,
                    child: Text('فاصلة منقوطة ;'),
                  ),
                  DropdownMenuItem(
                    value: StockPasteDelimiter.tab,
                    child: Text('Tab'),
                  ),
                ],
                onChanged: (delimiter) {
                  if (delimiter == null) return;
                  setState(() {
                    _delimiter = delimiter;
                    _preview = null;
                  });
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _input,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(
                  hintText: 'ABC-1,25\nXYZ-2,0',
                  border: OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_preview != null) setState(() => _preview = null);
                },
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _reason,
                decoration: const InputDecoration(
                  labelText: 'سبب الاستيراد',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: _analyze,
                icon: const Icon(Icons.preview_outlined),
                label: const Text('فحص فقط — معاينة دون تعديل'),
              ),
              if (rows != null) ...[
                const SizedBox(height: 8),
                Text(
                  'مواد: ${rows.length} • صالحة: $validCount • '
                  'غير موجودة: $missingCount • مكررة: $duplicateCount • '
                  'أخطاء: ${errorRows.length}',
                ),
                const Text('الفحص لا يكتب إلى المخزون ولا يضيف شيئًا للسلة.'),
                if (errorRows.isNotEmpty)
                  OutlinedButton.icon(
                    onPressed: () => _exportReport(rows),
                    icon: const Icon(Icons.file_download_outlined),
                    label: const Text('تصدير تقرير الفحص والأخطاء CSV'),
                  ),
                if (largestChanges != null && largestChanges.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  const Text('أكبر تغييرات متوقعة:'),
                  for (final row in largestChanges.take(5))
                    Text(
                      '${row.rawCode}: ${row.currentQuantity} ← '
                      '${row.quantity} (فرق ${row.difference})',
                    ),
                ],
                for (final row in rows)
                  if (row.product != null) _StockPastePreviewRow(row: row),
                for (final row in errorRows)
                  Text(
                    'سطر ${row.lineNumber} (${row.rawCode}): ${row.error}',
                    style: const TextStyle(color: Colors.red),
                  ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: validCount == 0 || errorRows.isNotEmpty ? null : _apply,
          child: Text(
            errorRows.isNotEmpty
                ? 'صحح الأخطاء قبل الإضافة'
                : 'إضافة $validCount إلى السلة',
          ),
        ),
      ],
    );
  }
}

class _StockPastePreviewRow extends StatelessWidget {
  final StockPasteRow row;

  const _StockPastePreviewRow({required this.row});

  @override
  Widget build(BuildContext context) {
    final current = row.currentQuantity!;
    final proposed = row.quantity;
    final difference = row.difference;
    return Card(
      margin: const EdgeInsets.only(top: 6),
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${row.product!.name} (${row.rawCode})'),
            Text(
              'الحالي: ${current.toString()} • '
              'الجديد: ${proposed?.toString() ?? '—'} • '
              'الفرق: ${difference?.toString() ?? '—'}',
            ),
          ],
        ),
      ),
    );
  }
}
