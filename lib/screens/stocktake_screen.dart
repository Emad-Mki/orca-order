import 'package:flutter/material.dart';

import '../models/product.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import '../utils/app_toast.dart';

/// جرد المخزون: يدخل المستخدم الكمية الفعلية، والفروقات فقط تُضاف
/// إلى سلة التعديلات كتعيين كمية، ثم تمر عبر شاشة المراجعة المعتادة.
class StocktakeScreen extends StatefulWidget {
  final StockProvider provider;
  final List<Product> products;

  const StocktakeScreen({
    super.key,
    required this.provider,
    required this.products,
  });

  @override
  State<StocktakeScreen> createState() => _StocktakeScreenState();
}

class _StocktakeScreenState extends State<StocktakeScreen> {
  final TextEditingController _reasonController =
      TextEditingController(text: 'جرد');
  final Map<String, TextEditingController> _counts = {};

  @override
  void dispose() {
    _reasonController.dispose();
    for (final c in _counts.values) {
      c.dispose();
    }
    super.dispose();
  }

  TextEditingController _controllerFor(String code) {
    return _counts.putIfAbsent(code, () => TextEditingController());
  }

  static double? _parse(String text) {
    final cleaned = text.trim().replaceAll(',', '.');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  /// فرق الجرد لمادة معينة، أو null إن لم تُدخل كمية صالحة.
  double? _diffFor(Product p) {
    final counted = _parse(_controllerFor(p.code).text);
    if (counted == null || counted < 0) return null;
    return counted - p.quantity;
  }

  List<({Product product, double counted, double diff})> _pendingDiffs() {
    final result = <({Product product, double counted, double diff})>[];
    for (final p in widget.products) {
      final counted = _parse(_counts[p.code]?.text ?? '');
      if (counted == null || counted < 0) continue;
      final diff = counted - p.quantity;
      if (diff == 0) continue;
      result.add((product: p, counted: counted, diff: diff));
    }
    return result;
  }

  void _applyToDraft() {
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      AppToast.show(context, 'اكتب سبب الجرد أولاً', isError: true);
      return;
    }
    final diffs = _pendingDiffs();
    if (diffs.isEmpty) {
      AppToast.show(context, 'لا توجد فروقات لإضافتها', isError: true);
      return;
    }
    for (final d in diffs) {
      widget.provider.setLine(
        StockItem(
          product: d.product,
          status: d.product.quantity <= 0
              ? StockStatus.out
              : StockStatus.ok,
        ),
        operation: StockOperation.set,
        quantity: d.counted,
        reason: reason,
      );
    }
    Navigator.pop(context, diffs.length);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pendingDiffs();
    return Scaffold(
      appBar: AppBar(title: const Text('جرد المخزون')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _reasonController,
                  decoration: const InputDecoration(
                    labelText: 'سبب الجرد',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'أدخل الكمية الفعلية للمواد التي عددتها فقط. '
                  'الفروقات فقط تُضاف إلى السلة كتعيين كمية، ثم تراجعها قبل الإرسال.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
          Expanded(
            child: widget.products.isEmpty
                ? const Center(child: Text('لا توجد مواد للجرد'))
                : ListView.builder(
                    padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                    itemCount: widget.products.length,
                    itemBuilder: (context, index) {
                      final p = widget.products[index];
                      final diff = _diffFor(p);
                      final controller = _controllerFor(p.code);
                      final invalid = controller.text.trim().isNotEmpty &&
                          (_parse(controller.text) == null ||
                              _parse(controller.text)! < 0);
                      return Card(
                        margin: const EdgeInsets.symmetric(vertical: 4),
                        child: Padding(
                          padding: const EdgeInsets.all(10),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      p.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w600),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'الرمز: ${p.code} • في النظام: ${_fmt(p.quantity)}',
                                      style: theme.textTheme.bodySmall,
                                    ),
                                    if (diff != null && diff != 0)
                                      Text(
                                        'الفرق: ${diff > 0 ? '+' : ''}${_fmt(diff)}',
                                        style: TextStyle(
                                          color: diff > 0
                                              ? Colors.green
                                              : Colors.red,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                width: 110,
                                child: TextField(
                                  controller: controller,
                                  keyboardType: const TextInputType.numberWithOptions(
                                      decimal: true),
                                  textAlign: TextAlign.center,
                                  onChanged: (_) => setState(() {}),
                                  decoration: InputDecoration(
                                    labelText: 'الفعلية',
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                    errorText:
                                        invalid ? 'قيمة غير صالحة' : null,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: FilledButton.icon(
                onPressed: pending.isEmpty ? null : _applyToDraft,
                icon: const Icon(Icons.playlist_add_check),
                label: Text(pending.isEmpty
                    ? 'لا توجد فروقات'
                    : 'إضافة ${pending.length} فرق إلى السلة'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _fmt(double value) {
    if (value == value.truncateToDouble()) return value.toInt().toString();
    return value.toStringAsFixed(2);
  }
}
