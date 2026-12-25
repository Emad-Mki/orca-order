import 'package:flutter/material.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';

String _fmtQty(double value) {
  if (value == value.roundToDouble()) return value.toInt().toString();
  return value.toStringAsFixed(2);
}

String _fmtDateTime(DateTime? value) {
  if (value == null) return '';
  final d = value.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String _batchStatusLabel(String status) {
  switch (status) {
    case 'pending':
      return 'بانتظار الاعتماد';
    case 'applied':
      return 'مُطبّقة';
    case 'partially_applied':
      return 'مُطبّقة جزئياً';
    case 'rejected':
      return 'مرفوضة';
    case 'rejected_validation':
      return 'مرفوضة (خطأ في البيانات)';
    case 'conflict':
      return 'تعارض';
    default:
      return status;
  }
}

// ---------------------------------------------------------------------------
// ورقة إضافة/تعديل سطر مادة في السلة
// ---------------------------------------------------------------------------

Future<void> showStockLineSheet(
  BuildContext context, {
  required StockProvider provider,
  required StockItem item,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (_) => _StockLineSheet(provider: provider, item: item),
  );
}

class _StockLineSheet extends StatefulWidget {
  final StockProvider provider;
  final StockItem item;

  const _StockLineSheet({required this.provider, required this.item});

  @override
  State<_StockLineSheet> createState() => _StockLineSheetState();
}

class _StockLineSheetState extends State<_StockLineSheet> {
  late StockOperation _operation;
  late String _targetField;
  late final TextEditingController _qty;
  late final TextEditingController _reason;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.provider.lineFor(widget.item.code);
    _operation = existing?.operation ?? StockOperation.set;
    _targetField = existing?.targetField ?? 'physical_quantity';

    double initialQty;
    if (existing != null) {
      initialQty = existing.quantity;
    } else {
      switch (_targetField) {
        case 'isolated_quantity':
          initialQty = widget.item.product.isolatedQuantity;
          break;
        case 'damaged_quantity':
          initialQty = widget.item.product.damagedQuantity;
          break;
        default:
          initialQty = widget.item.quantity;
      }
    }

    _qty = TextEditingController(text: _fmtQty(initialQty));
    _reason = TextEditingController(text: existing?.reason ?? '');
  }

  @override
  void dispose() {
    _qty.dispose();
    _reason.dispose();
    super.dispose();
  }

  double? _parseQty() {
    return tryParseFormattedNumber(_qty.text);
  }

  void _changeQty(double delta) {
    final current = _parseQty() ?? 0;
    final next = (current + delta) < 0 ? 0.0 : current + delta;
    setState(() {
      _qty.text = _fmtQty(next);
      _error = null;
    });
  }

  void _save() {
    final qty = _parseQty();
    final reason = _reason.text.trim();
    if (_targetField != 'physical_quantity') {
      setState(() =>
          _error = 'تعديل المعزول أو التالف غير متاح حاليًا من سلة المخزون');
      return;
    }
    if (qty == null || qty < 0) {
      setState(() => _error = 'أدخل كمية صحيحة (صفر أو أكثر)');
      return;
    }
    if (reason.length < 2) {
      setState(() => _error = 'أدخل سبب التعديل (حرفان على الأقل)');
      return;
    }
    widget.provider.setLine(
      widget.item,
      operation: _operation,
      quantity: qty,
      reason: reason,
      targetField: _targetField,
    );
    AppToast.show(context, 'أُضيفت المادة ${widget.item.code} إلى السلة');
    Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isEditingExisting = widget.provider.hasLine(widget.item.code);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: scheme.outlineVariant,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              widget.item.name,
              style: theme.textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            const SizedBox(height: 2),
            Text(
              'الرمز ${widget.item.code} • الحالية ${_fmtQty(widget.item.quantity)}',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 16),
            SegmentedButton<StockOperation>(
              segments: StockOperation.values
                  .map((op) => ButtonSegment<StockOperation>(
                        value: op,
                        label: Text(op.labelAr),
                      ))
                  .toList(),
              selected: {_operation},
              onSelectionChanged: (selection) {
                setState(() => _operation = selection.first);
              },
            ),
            const SizedBox(height: 16),
            Text(
              'الحقل المستهدف',
              style: theme.textTheme.labelMedium
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'physical_quantity', label: Text('فعلي')),
                ButtonSegment(value: 'isolated_quantity', label: Text('محجوز')),
                ButtonSegment(value: 'damaged_quantity', label: Text('تالف')),
              ],
              selected: {_targetField},
              onSelectionChanged: (selection) {
                setState(() {
                  _targetField = selection.first;
                  // Optional: Reset quantity to current value of the field if it was a fresh edit
                  if (!isEditingExisting) {
                    double currentVal;
                    switch (_targetField) {
                      case 'isolated_quantity':
                        currentVal = widget.item.product.isolatedQuantity;
                        break;
                      case 'damaged_quantity':
                        currentVal = widget.item.product.damagedQuantity;
                        break;
                      default:
                        currentVal = widget.item.quantity;
                    }
                    _qty.text = _fmtQty(currentVal);
                  }
                });
              },
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                IconButton.filledTonal(
                  onPressed: () => _changeQty(-1),
                  icon: const Icon(Icons.remove),
                  tooltip: 'إنقاص',
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _qty,
                    keyboardType:
                        const TextInputType.numberWithOptions(decimal: true),
                    textAlign: TextAlign.center,
                    textInputAction: TextInputAction.next,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w700),
                    inputFormatters: const [ThousandsSeparatorInputFormatter()],
                    decoration: const InputDecoration(
                      labelText: 'الكمية',
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (_) => setState(() => _error = null),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  onPressed: () => _changeQty(1),
                  icon: const Icon(Icons.add),
                  tooltip: 'زيادة',
                ),
              ],
            ),
            const SizedBox(height: 14),
            TextField(
              controller: _reason,
              textInputAction: TextInputAction.done,
              decoration: const InputDecoration(
                labelText:
                    'سبب التعديل (جرد، استلام بضاعة، تالف، تصحيح خطأ...)',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() => _error = null),
              onSubmitted: (_) => _save(),
            ),
            if (_error != null) ...[
              const SizedBox(height: 10),
              Text(
                _error!,
                style:
                    TextStyle(color: scheme.error, fontWeight: FontWeight.w600),
              ),
            ],
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: _save,
              icon: Icon(isEditingExisting
                  ? Icons.edit_outlined
                  : Icons.add_shopping_cart_outlined),
              label: Text(
                  isEditingExisting ? 'تحديث السطر في السلة' : 'إضافة للسلة'),
              style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(50)),
            ),
          ],
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// الشريط السفلي لسلة التعديلات
// ---------------------------------------------------------------------------

class StockDraftBar extends StatelessWidget {
  final StockProvider provider;
  final VoidCallback onReview;

  const StockDraftBar(
      {super.key, required this.provider, required this.onReview});

  Future<void> _confirmDiscard(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تجاهل كل التعديلات؟'),
        content: const Text('سيتم حذف كل المواد المعدّلة في السلة ولن تُرسل.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تجاهل')),
        ],
      ),
    );
    if (confirmed == true) provider.clearDraft();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: provider,
      builder: (context, _) {
        if (!provider.hasDraft && provider.draftRestoreIssues.isEmpty) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        return Material(
          elevation: 10,
          color: scheme.surface,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 12, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${provider.draftCount} مادة معدّلة',
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                        ),
                        if (provider.restoredDraft)
                          Text(
                            'توجد تعديلات غير مرسلة من جلسة سابقة',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.tertiary),
                          ),
                        if (provider.hasPendingBatch)
                          Text(
                            'هناك إرسال سابق غير محسوم؛ ستُعاد المحاولة بالحمولة نفسها.',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.tertiary),
                          ),
                        for (final issue in provider.draftRestoreIssues)
                          Text(
                            issue,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.error),
                          ),
                      ],
                    ),
                  ),
                  if (provider.hasDraft) ...[
                    TextButton(
                      onPressed: provider.hasPendingBatch
                          ? null
                          : () => _confirmDiscard(context),
                      child: const Text('تجاهل الكل'),
                    ),
                    const SizedBox(width: 4),
                    FilledButton(
                      onPressed: () {
                        provider.acknowledgeRestoredDraft();
                        onReview();
                      },
                      child: const Text('مراجعة'),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ---------------------------------------------------------------------------
// شاشة المراجعة قبل الحفظ
// ---------------------------------------------------------------------------

class StockReviewScreen extends StatefulWidget {
  final StockProvider provider;
  final bool isAdmin;

  const StockReviewScreen(
      {super.key, required this.provider, required this.isAdmin});

  @override
  State<StockReviewScreen> createState() => _StockReviewScreenState();
}

class _StockReviewScreenState extends State<StockReviewScreen> {
  final _note = TextEditingController();
  bool _allowNegative = false;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (widget.provider.isSubmitting) return;
    try {
      final outcome = await widget.provider.submitDraft(
        note: _note.text,
        allowNegative: widget.isAdmin && _allowNegative,
      );
      if (!mounted || outcome == null) return;
      await _handleOutcome(outcome);
    } on ApiException catch (error) {
      if (mounted) AppToast.show(context, error.message, isError: true);
    }
  }

  Future<void> _handleOutcome(StockBatchOutcome outcome) async {
    switch (outcome.status) {
      case 'applied':
        AppToast.show(context, 'تم حفظ ${outcome.applied.length} مادة بنجاح');
        Navigator.pop(context, true);
        return;
      case 'pending':
        AppToast.show(context, 'أُرسل التعديل للمدير لاعتماده');
        Navigator.pop(context, true);
        return;
      case 'conflict':
        await _handleConflicts(outcome);
        return;
      case 'partially_applied':
        await _showErrorsDialog(
          'تم حفظ بعض المواد',
          outcome.errors.map((e) => '${e.code}: ${e.message}').toList(),
          applied: outcome.applied.length,
        );
        if (!mounted) return;
        if (!widget.provider.hasDraft) {
          Navigator.pop(context, true);
        }
        return;
      default:
        await _showErrorsDialog(
          'لم يُحفظ أي تعديل',
          outcome.errors.isEmpty
              ? ['حدث خطأ غير متوقع، حاول مرة أخرى']
              : outcome.errors.map((e) => '${e.code}: ${e.message}').toList(),
        );
    }
  }

  Future<void> _handleConflicts(StockBatchOutcome outcome) async {
    final keepServer = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تعارض في الكميات'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('تغيّرت هذه المواد على الخادم بعد أن بدأت التعديل:'),
              const SizedBox(height: 10),
              ...outcome.conflicts.map(
                (c) => Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Text(
                    '${c.code} ${c.name.isEmpty ? '' : '- ${c.name}'}\n'
                    'الكمية الحالية على الخادم: ${_fmtQty(c.serverQuantity)}',
                  ),
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'اختر: إبقاء قيمة الخادم (إلغاء تعديلك لهذه المواد) أو تطبيق تعديلك على القيمة الحالية.',
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('تطبيق تعديلي'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('إبقاء قيمة الخادم'),
          ),
        ],
      ),
    );
    if (keepServer == null || !mounted) return;

    widget.provider.resolveConflicts(keepServerValue: keepServer);
    if (widget.provider.hasDraft) {
      await _submit();
    } else {
      AppToast.show(context, 'تم الإبقاء على قيم الخادم، لم يُعدَّل شيء');
      Navigator.pop(context, false);
    }
  }

  Future<void> _showErrorsDialog(
    String title,
    List<String> messages, {
    int applied = 0,
  }) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (applied > 0) Text('تم تطبيق $applied مادة بنجاح.'),
              if (applied > 0) const SizedBox(height: 8),
              ...messages.map((m) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text('• $m'),
                  )),
            ],
          ),
        ),
        actions: [
          FilledButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('حسناً')),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: widget.provider,
      builder: (context, _) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final lines = widget.provider.draftLines;
        final submitting = widget.provider.isSubmitting;

        return Scaffold(
          appBar: AppBar(
            title: Text('مراجعة التعديلات (${lines.length})'),
          ),
          body: lines.isEmpty
              ? Center(
                  child: Text(
                    'السلة فارغة',
                    style: theme.textTheme.titleMedium
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                )
              : ListView(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, 16),
                  children: [
                    ...lines.map((line) => _ReviewLineCard(
                          line: line,
                          enabled: !submitting,
                          onRemove: () => widget.provider.removeLine(line.code),
                        )),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _note,
                      enabled: !submitting,
                      decoration: const InputDecoration(
                        labelText: 'ملاحظة للدفعة (اختياري)',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (widget.isAdmin) ...[
                      const SizedBox(height: 8),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('السماح بكمية سالبة'),
                        subtitle: const Text('يُستخدم فقط عند الحاجة الصريحة'),
                        value: _allowNegative,
                        onChanged: submitting
                            ? null
                            : (value) => setState(() => _allowNegative = value),
                      ),
                    ] else ...[
                      const SizedBox(height: 8),
                      Text(
                        'سيُرسل التعديل للمدير لاعتماده قبل تطبيقه.',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ],
                ),
          bottomNavigationBar: lines.isEmpty
              ? null
              : SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: FilledButton.icon(
                      onPressed: submitting ? null : _submit,
                      icon: submitting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cloud_upload_outlined),
                      label: Text(
                          submitting ? 'جارٍ الحفظ...' : 'إرسال وحفظ الكل'),
                      style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(50)),
                    ),
                  ),
                ),
        );
      },
    );
  }
}

class _ReviewLineCard extends StatelessWidget {
  final StockDraftLine line;
  final bool enabled;
  final VoidCallback onRemove;

  const _ReviewLineCard({
    required this.line,
    required this.enabled,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final delta = line.delta;
    final Color deltaColor;
    final String deltaText;
    if (delta > 0) {
      deltaColor = Colors.green.shade700;
      deltaText = '+${_fmtQty(delta)}';
    } else if (delta < 0) {
      deltaColor = scheme.error;
      deltaText = _fmtQty(delta);
    } else {
      deltaColor = scheme.onSurfaceVariant;
      deltaText = '0';
    }

    String targetLabel;
    switch (line.targetField) {
      case 'isolated_quantity':
        targetLabel = 'محجوز';
        break;
      case 'damaged_quantity':
        targetLabel = 'تالف';
        break;
      default:
        targetLabel = 'فعلي';
    }

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 4, 10),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '${line.code} - ${line.name}',
                          style: theme.textTheme.titleSmall
                              ?.copyWith(fontWeight: FontWeight.w700),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          targetLabel,
                          style: theme.textTheme.labelSmall?.copyWith(
                              color: scheme.onSecondaryContainer,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      _valueChip(
                          context, 'القديمة', _fmtQty(line.baseQuantity)),
                      const SizedBox(width: 8),
                      _valueChip(
                          context, 'الجديدة', _fmtQty(line.resultingQuantity)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: deltaColor.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          deltaText,
                          style: TextStyle(
                              color: deltaColor, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '${line.operation.labelAr} ${_fmtQty(line.quantity)} • ${line.reason}',
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            IconButton(
              tooltip: 'حذف من السلة',
              onPressed: enabled ? onRemove : null,
              icon: Icon(Icons.delete_outline, color: scheme.error),
            ),
          ],
        ),
      ),
    );
  }

  Widget _valueChip(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall
              ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        Text(
          value,
          style:
              theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------
// طلبات الدفعات بانتظار الاعتماد (المدير)
// ---------------------------------------------------------------------------

class StockBatchesScreen extends StatefulWidget {
  final StockProvider provider;
  final bool canUndo;

  const StockBatchesScreen({
    super.key,
    required this.provider,
    this.canUndo = false,
  });

  @override
  State<StockBatchesScreen> createState() => _StockBatchesScreenState();
}

class _StockBatchesScreenState extends State<StockBatchesScreen> {
  static const _statuses = <String, String>{
    'pending': 'بانتظار الاعتماد',
    'applied': 'مُطبّقة',
    'partially_applied': 'جزئية',
    'rejected': 'مرفوضة',
    'all': 'الكل',
  };

  final List<StockBatchRecord> _items = [];
  String _status = 'pending';
  int _page = 0;
  bool _hasMore = false;
  bool _loading = true;
  bool _loadingMore = false;
  String? _error;
  int _requestSeq = 0;

  @override
  void initState() {
    super.initState();
    _load(reset: true);
  }

  Future<void> _load({bool reset = false}) async {
    final seq = ++_requestSeq;
    final nextPage = reset ? 1 : _page + 1;
    setState(() {
      _error = null;
      if (reset) {
        _loading = true;
      } else {
        _loadingMore = true;
      }
    });
    try {
      final page =
          await widget.provider.fetchBatches(status: _status, page: nextPage);
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        if (reset) _items.clear();
        _items.addAll(page.items);
        _page = page.page;
        _hasMore = page.hasMore;
      });
    } on ApiException catch (error) {
      if (!mounted || seq != _requestSeq) return;
      setState(() => _error = error.message);
    } finally {
      if (mounted && seq == _requestSeq) {
        setState(() {
          _loading = false;
          _loadingMore = false;
        });
      }
    }
  }

  void _setStatus(String value) {
    if (_status == value) return;
    _status = value;
    _load(reset: true);
  }

  Future<void> _approve(StockBatchRecord batch) async {
    bool allowNegative = false;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('اعتماد الدفعة؟'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                  '${batch.itemCount} مادة من ${batch.requestedByName.isEmpty ? batch.requestedBy : batch.requestedByName}'),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('السماح بكمية سالبة'),
                value: allowNegative,
                onChanged: (value) =>
                    setDialogState(() => allowNegative = value ?? false),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('إلغاء')),
            FilledButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: const Text('اعتماد وتطبيق')),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      final outcome = await widget.provider.approveBatch(
        batch.batchId,
        allowNegative: allowNegative,
      );
      if (!mounted) return;
      switch (outcome.status) {
        case 'applied':
          AppToast.show(context, 'تم اعتماد الدفعة وتطبيقها');
          break;
        case 'partially_applied':
          AppToast.show(context, 'طُبّقت الدفعة جزئياً، راجع الأخطاء',
              isError: true);
          break;
        case 'conflict':
          AppToast.show(
              context, 'توجد تعارضات، لم تُطبَّق الدفعة. أعد الطلب من الموظف',
              isError: true);
          break;
        default:
          AppToast.show(context, _batchStatusLabel(outcome.status),
              isError: true);
      }
      _load(reset: true);
    } on ApiException catch (error) {
      if (mounted) AppToast.show(context, error.message, isError: true);
    }
  }

  Future<void> _undo(StockBatchRecord batch) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('التراجع عن الدفعة؟'),
        content: Text(
          'سيُعاد الكمية السابقة لـ ${batch.itemCount} مادة. '
          'لا يتم التراجع إذا تغيّرت كمية أي مادة بعد تطبيق الدفعة.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تراجع')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    try {
      await widget.provider.undoBatch(batch.batchId);
      if (!mounted) return;
      AppToast.show(context, 'تم التراجع عن الدفعة وإعادة الكميات');
      _load(reset: true);
    } on ApiException catch (error) {
      if (mounted) AppToast.show(context, error.message, isError: true);
    }
  }

  Future<void> _reject(StockBatchRecord batch) async {
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('رفض الدفعة؟'),
        content: TextField(
          controller: controller,
          decoration: const InputDecoration(
            labelText: 'سبب الرفض (اختياري)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('رفض'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (note == null || !mounted) return;

    try {
      await widget.provider.rejectBatch(batch.batchId, decisionNote: note);
      if (!mounted) return;
      AppToast.show(context, 'تم رفض الدفعة');
      _load(reset: true);
    } on ApiException catch (error) {
      if (mounted) AppToast.show(context, error.message, isError: true);
    }
  }

  void _showDetails(StockBatchRecord batch) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.6,
          maxChildSize: 0.9,
          builder: (ctx, controller) => ListView(
            controller: controller,
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'تفاصيل الدفعة',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 6),
              Text(
                'بواسطة ${batch.requestedByName.isEmpty ? batch.requestedBy : batch.requestedByName}'
                ' (${batch.requestedRole}) • ${_fmtDateTime(batch.createdAt)}',
                style: theme.textTheme.bodySmall,
              ),
              if (batch.note.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text('ملاحظة: ${batch.note}'),
              ],
              const Divider(height: 24),
              ...batch.items.map((item) {
                final code = item['code']?.toString() ?? '';
                final op = StockOperation.parse(item['operation']);
                final qty =
                    double.tryParse(item['quantity']?.toString() ?? '') ?? 0;
                final reason = item['reason']?.toString() ?? '';
                return ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(code,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(
                      '${op.labelAr} ${_fmtQty(qty)}${reason.isEmpty ? '' : ' • $reason'}'),
                );
              }),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('طلبات الدفعات')),
      body: Column(
        children: [
          SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              children: _statuses.entries.map((entry) {
                final selected = _status == entry.key;
                return Padding(
                  padding: const EdgeInsetsDirectional.only(end: 8),
                  child: ChoiceChip(
                    label: Text(entry.value),
                    selected: selected,
                    onSelected: (_) => _setStatus(entry.key),
                  ),
                );
              }).toList(),
            ),
          ),
          Expanded(child: _buildBody(theme, scheme)),
        ],
      ),
    );
  }

  Widget _buildBody(ThemeData theme, ColorScheme scheme) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null && _items.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(_error!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: () => _load(reset: true),
                child: const Text('إعادة المحاولة')),
          ],
        ),
      );
    }
    if (_items.isEmpty) {
      return Center(
        child: Text(
          'لا توجد دفعات في هذه الفئة',
          style: theme.textTheme.bodyLarge
              ?.copyWith(color: scheme.onSurfaceVariant),
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: () => _load(reset: true),
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 16),
        itemCount: _items.length + 1,
        itemBuilder: (context, index) {
          if (index == _items.length) {
            if (!_hasMore) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Center(
                child: _loadingMore
                    ? const CircularProgressIndicator()
                    : OutlinedButton(
                        onPressed: () => _load(),
                        child: const Text('تحميل المزيد'),
                      ),
              ),
            );
          }
          final batch = _items[index];
          final requester = batch.requestedByName.isEmpty
              ? batch.requestedBy
              : batch.requestedByName;
          return Card(
            margin: const EdgeInsets.only(bottom: 10),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: () => _showDetails(batch),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            requester,
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.w700),
                          ),
                        ),
                        Text(
                          _batchStatusLabel(batch.status),
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: batch.isPending
                                ? scheme.tertiary
                                : scheme.onSurfaceVariant,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${batch.itemCount} مادة • ${_fmtDateTime(batch.createdAt)}',
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (batch.note.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(batch.note, style: theme.textTheme.bodySmall),
                    ],
                    if (batch.isPending)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          TextButton.icon(
                            onPressed: () => _reject(batch),
                            icon: Icon(Icons.close, color: scheme.error),
                            label: Text('رفض',
                                style: TextStyle(color: scheme.error)),
                          ),
                          const SizedBox(width: 6),
                          FilledButton.icon(
                            onPressed: () => _approve(batch),
                            icon: const Icon(Icons.check),
                            label: const Text('اعتماد'),
                          ),
                        ],
                      ),
                    if (widget.canUndo &&
                        (batch.status == 'applied' ||
                            batch.status == 'partially_applied'))
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => _undo(batch),
                            icon: const Icon(Icons.undo),
                            label: const Text('تراجع'),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
