import 'package:flutter/material.dart';

import '../models/product.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import '../utils/app_toast.dart';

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
}

/// يحلل نصاً بصيغة: رمز,كمية  (تُقبل الفاصلة أو الفاصلة المنقوطة أو Tab).
/// يتجاهل الأسطر الفارغة وسطر العنوان (code/quantity أو الرمز/الكمية).
List<StockPasteRow> parseStockPaste(String text, List<Product> products) {
  final byCode = <String, Product>{};
  for (final p in products) {
    byCode.putIfAbsent(_normalize(p.code), () => p);
  }
  final seen = <String>{};
  final rows = <StockPasteRow>[];
  final lines = text.split(RegExp(r'\r?\n'));
  for (var i = 0; i < lines.length; i++) {
    final line = lines[i].trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'[,;\t]')).map((s) => s.trim()).toList();
    final rawCode = parts.isNotEmpty ? parts[0] : '';
    final rawQty = parts.length > 1 ? parts[1] : '';
    final header = _normalize(rawCode);
    if (i == 0 &&
        (header == 'code' || header == 'الرمز' || header == 'رمز' ||
            header == 'sku')) {
      continue;
    }
    final key = _normalize(rawCode);
    final product = byCode[key];
    final quantity = double.tryParse(rawQty.replaceAll(',', '.'));
    String? error;
    if (rawCode.isEmpty) {
      error = 'رمز المادة فارغ';
    } else if (product == null) {
      error = 'المادة غير موجودة في المخزون';
    } else if (quantity == null) {
      error = 'الكمية غير صالحة';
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

  @override
  void dispose() {
    _input.dispose();
    _reason.dispose();
    super.dispose();
  }

  void _analyze() {
    setState(() {
      _preview = parseStockPaste(_input.text, widget.products);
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
    if (valid.isEmpty) {
      AppToast.show(context, 'لا توجد أسطر صالحة للإضافة', isError: true);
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

  @override
  Widget build(BuildContext context) {
    final rows = _preview;
    final validCount = rows?.where((r) => r.isValid).length ?? 0;
    final errorRows = rows?.where((r) => !r.isValid).toList() ?? const [];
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
                'الصق الأسطر بصيغة: رمز,كمية (سطر لكل مادة). '
                'تُضاف إلى السلة كتعيين كمية، ثم تراجعها قبل الإرسال.',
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
                label: const Text('معاينة'),
              ),
              if (rows != null) ...[
                const SizedBox(height: 8),
                Text('صالح: $validCount • أخطاء: ${errorRows.length}'),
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
          onPressed: validCount == 0 ? null : _apply,
          child: Text('إضافة $validCount إلى السلة'),
        ),
      ],
    );
  }
}
