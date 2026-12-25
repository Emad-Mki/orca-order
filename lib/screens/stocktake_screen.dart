import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/product.dart';
import '../models/stock_models.dart';
import '../providers/stock_provider.dart';
import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/entity_ids.dart';
import '../utils/number_utils.dart';

typedef StocktakeSessionCreator = Future<Map<String, dynamic>> Function({
  required String requestId,
  required String note,
  required List<Map<String, dynamic>> items,
});

class _StocktakeNumberFormatter extends ThousandsSeparatorInputFormatter {
  const _StocktakeNumberFormatter();

  @override
  TextEditingValue formatEditUpdate(
      TextEditingValue oldValue, TextEditingValue newValue) {
    final oldText = oldValue.text;
    final newText = newValue.text;
    var prefix = 0;
    while (prefix < oldText.length &&
        prefix < newText.length &&
        oldText[prefix] == newText[prefix]) {
      prefix++;
    }
    var suffix = 0;
    while (suffix < oldText.length - prefix &&
        suffix < newText.length - prefix &&
        oldText[oldText.length - suffix - 1] ==
            newText[newText.length - suffix - 1]) {
      suffix++;
    }
    final inserted = newText.substring(prefix, newText.length - suffix);
    if (inserted.contains(',') || inserted.contains('٬')) {
      final grouped = RegExp(
          r'^-?[0-9٠-٩۰-۹]{1,3}([,٬][0-9٠-٩۰-۹]{3})+([.٫][0-9٠-٩۰-۹]*)?$');
      if (!grouped.hasMatch(newText)) return oldValue;
    }
    return super.formatEditUpdate(oldValue, newValue);
  }
}

/// يسجل الجرد كل المواد المعدودة، ثم يضيف الفروقات إلى سلة التعديلات للمراجعة.
class StocktakeScreen extends StatefulWidget {
  final StockProvider provider;
  final List<Product> products;
  final StocktakeSessionCreator? sessionCreator;

  const StocktakeScreen({
    super.key,
    required this.provider,
    required this.products,
    this.sessionCreator,
  });

  @override
  State<StocktakeScreen> createState() => _StocktakeScreenState();
}

class _StocktakeScreenState extends State<StocktakeScreen> {
  static const String _persistenceKeyPrefix = 'stocktake_session_v1_';
  static const int _persistenceSchemaVersion = 1;

  final TextEditingController _reasonController =
      TextEditingController(text: 'جرد');
  String _targetField = 'physical_quantity';
  final Map<String, TextEditingController> _counts = {};
  final Map<String, ({double quantity, int version})> _snapshots = {};
  String? _pendingRequestId;
  String? _pendingNote;
  List<Map<String, dynamic>>? _pendingSessionItems;
  List<({Product product, double counted, double diff, String targetField})>?
      _pendingCounts;
  bool _savingSession = false;
  String? _sessionError;
  bool _initialized = false;
  bool _requiresProductRefresh = false;
  bool _restoreFailed = false;
  String? _persistenceError;
  Future<void> _persistenceWrites = Future<void>.value();

  @override
  void initState() {
    super.initState();
    _loadPersisted();
  }

  @override
  void dispose() {
    _reasonController.dispose();
    for (final c in _counts.values) {
      c.dispose();
    }
    super.dispose();
  }

  String get _persistenceKey {
    final scope = widget.provider.storageScope;
    final digest = sha256.convert(utf8.encode(scope));
    return '$_persistenceKeyPrefix$digest';
  }

  Future<void> _loadPersisted() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_persistenceKey);
      if (raw == null || raw.isEmpty) return;

      final data = jsonDecode(raw);
      if (data is! Map || data['schema_version'] != _persistenceSchemaVersion) {
        throw const FormatException('Invalid stocktake draft');
      }

      if (mounted) {
        setState(() {
          _reasonController.text = data['reason']?.toString() ?? 'جرد';
          _targetField =
              data['target_field']?.toString() ?? 'physical_quantity';
          final counts = data['counts'] as Map?;
          if (counts != null) {
            counts.forEach((key, value) {
              _counts[key.toString()]?.dispose();
              _counts[key.toString()] =
                  TextEditingController(text: value.toString());
            });
          }
          final snapshots = data['snapshots'];
          if (snapshots is Map) {
            snapshots.forEach((key, value) {
              if (value is Map &&
                  value['quantity'] is num &&
                  value['version'] is int) {
                final quantity = (value['quantity'] as num).toDouble();
                final version = value['version'] as int;
                if (quantity.isFinite && version >= 0) {
                  _snapshots[key.toString()] =
                      (quantity: quantity, version: version);
                }
              }
            });
          }
        });
      }
    } catch (e) {
      debugPrint('Failed to load persisted stocktake: $e');
      if (mounted) {
        setState(() => _persistenceError =
            'تعذر استعادة مسودة الجرد؛ لا تحفظ قبل حل مشكلة التخزين.');
        _restoreFailed = true;
      }
    } finally {
      if (mounted) setState(() => _initialized = true);
    }
  }

  Future<void> _persist() {
    if (!_initialized) return Future<void>.value();
    final countsData = <String, String>{};
    _counts.forEach((key, controller) {
      if (controller.text.isNotEmpty) countsData[key] = controller.text;
    });
    final payload = jsonEncode({
      'schema_version': _persistenceSchemaVersion,
      'reason': _reasonController.text,
      'target_field': _targetField,
      'counts': countsData,
      'snapshots': _snapshots.map((key, value) => MapEntry(key, {
            'quantity': value.quantity,
            'version': value.version,
          })),
    });
    _persistenceWrites = _persistenceWrites.then((_) async {
      try {
        final prefs = await SharedPreferences.getInstance();
        if (!await prefs.setString(_persistenceKey, payload)) {
          throw StateError('Stocktake draft was not saved');
        }
        if (mounted && _persistenceError != null) {
          setState(() => _persistenceError = null);
        }
      } catch (e) {
        debugPrint('Failed to persist stocktake: $e');
        if (mounted) {
          setState(() => _persistenceError =
              'تعذر حفظ مسودة الجرد على الجهاز؛ تحقق من التخزين.');
        }
      }
    });
    return _persistenceWrites;
  }

  TextEditingController _controllerFor(String code, String field) {
    final key = '$code:$field';
    return _counts.putIfAbsent(key, () => TextEditingController());
  }

  Set<String> get _duplicateCodes {
    final seen = <String>{};
    final duplicates = <String>{};
    for (final product in widget.products) {
      final code = product.code.trim();
      if (!seen.add(code)) duplicates.add(code);
    }
    return duplicates;
  }

  Map<String, ({Product product, String field})> get _countTargets {
    final targets = <String, ({Product product, String field})>{};
    for (final product in widget.products) {
      for (final field in [
        'physical_quantity',
        'isolated_quantity',
        'damaged_quantity',
      ]) {
        targets['${product.code}:$field'] = (product: product, field: field);
      }
    }
    return targets;
  }

  bool get _hasUnreviewedSnapshot {
    final targets = _countTargets;
    for (final entry in _counts.entries) {
      if (entry.value.text.trim().isEmpty) continue;
      final target = targets[entry.key];
      final snapshot = _snapshots[entry.key];
      if (target == null ||
          snapshot == null ||
          snapshot.version != target.product.version ||
          snapshot.quantity != _getBaseQuantity(target.product, target.field)) {
        return true;
      }
    }
    return false;
  }

  bool get _hasUnavailableCounts => _counts.entries.any((entry) =>
      entry.value.text.trim().isNotEmpty &&
      !entry.key.endsWith(':physical_quantity'));

  List<String> get _missingCountTargets {
    final targets = _countTargets;
    return _counts.entries
        .where((entry) =>
            entry.value.text.trim().isNotEmpty &&
            !targets.containsKey(entry.key))
        .map((entry) => entry.key)
        .toList();
  }

  void _acceptCurrentSnapshots() {
    final targets = _countTargets;
    setState(() {
      for (final entry in _counts.entries) {
        final target = targets[entry.key];
        if (entry.value.text.trim().isNotEmpty && target != null) {
          _snapshots[entry.key] = (
            quantity: _getBaseQuantity(target.product, target.field),
            version: target.product.version,
          );
        }
      }
    });
    _persist();
  }

  static double? _parse(String text) => tryParseFormattedNumber(text);

  bool _isInvalidCount(String text) {
    if (text.trim().isEmpty) return false;
    final counted = _parse(text);
    return counted == null || !counted.isFinite || counted < 0;
  }

  int get _invalidCount {
    var count = 0;
    _counts.forEach((key, controller) {
      if (_isInvalidCount(controller.text)) {
        count++;
      }
    });
    return count;
  }

  double _getBaseQuantity(Product p, String field) {
    switch (field) {
      case 'isolated_quantity':
        return p.isolatedQuantity;
      case 'damaged_quantity':
        return p.damagedQuantity;
      default:
        return p.quantity;
    }
  }

  /// فرق الجرد لمادة معينة في الحقل المحدد، أو null إن لم تُدخل كمية صالحة.
  double? _diffFor(Product p, String field) {
    final controller = _counts['${p.code}:$field'];
    if (controller == null) return null;
    final counted = _parse(controller.text);
    if (counted == null || !counted.isFinite || counted < 0) return null;
    final diff = counted - _getBaseQuantity(p, field);
    return diff.isFinite ? diff : null;
  }

  List<({Product product, double counted, double diff, String targetField})>
      _countedItems() {
    final result = <({
      Product product,
      double counted,
      double diff,
      String targetField
    })>[];
    final fields = [
      'physical_quantity',
      'isolated_quantity',
      'damaged_quantity'
    ];

    for (final p in widget.products) {
      for (final field in fields) {
        final controller = _counts['${p.code}:$field'];
        if (controller == null) continue;
        final counted = _parse(controller.text);
        if (counted == null || !counted.isFinite || counted < 0) continue;
        final diff = counted - _getBaseQuantity(p, field);
        if (!diff.isFinite) continue;
        result.add(
            (product: p, counted: counted, diff: diff, targetField: field));
      }
    }
    return result;
  }

  List<({Product product, double counted, double diff, String targetField})>
      _pendingDiffs() =>
          _countedItems().where((item) => item.diff != 0).toList();

  Future<void> _applyToDraft() async {
    if (_savingSession) return;
    await _persistenceWrites;
    if (!mounted || _persistenceError != null || _savingSession) return;
    if (_pendingRequestId == null &&
        (_duplicateCodes.isNotEmpty ||
            _hasUnreviewedSnapshot ||
            _hasUnavailableCounts ||
            _requiresProductRefresh)) {
      return;
    }
    final invalid = _invalidCount;
    if (invalid > 0) {
      AppToast.show(
        context,
        'صحح $invalid سطر${invalid == 1 ? '' : 'اً'} غير صالح قبل تطبيق الجرد',
        isError: true,
      );
      return;
    }
    final reason = _reasonController.text.trim();
    if (reason.length < 2 || reason.length > 500) {
      AppToast.show(
        context,
        'سبب الجرد يجب أن يتراوح بين حرفين و500 حرف',
        isError: true,
      );
      return;
    }

    setState(() {
      _savingSession = true;
      _sessionError = null;
    });

    try {
      final countedItems = _pendingCounts ?? _countedItems();

      if (countedItems.isEmpty) {
        if (!mounted) return;
        AppToast.show(context, 'أدخل كمية مادة واحدة على الأقل', isError: true);
        setState(() => _savingSession = false);
        return;
      }

      if (countedItems.length > 200) {
        if (!mounted) return;
        AppToast.show(
          context,
          'يمكن حفظ 200 مادة كحد أقصى في جلسة الجرد الواحدة',
          isError: true,
        );
        setState(() => _savingSession = false);
        return;
      }

      if (_pendingRequestId == null &&
          (!widget.provider.canEditDraft ||
              countedItems.any((item) =>
                  item.diff != 0 &&
                  widget.provider.hasLine(item.product.code)))) {
        setState(() {
          _savingSession = false;
          _sessionError =
              'راجع سلة المخزون أولاً: توجد عملية جارية أو تعديلات على بعض المواد.';
        });
        return;
      }

      if (_pendingRequestId == null) {
        _pendingRequestId = ClientRequestId.create();
        _pendingNote = reason;
        _pendingCounts = countedItems;
        _pendingSessionItems = countedItems
            .map((item) => {
                  'code': item.product.code,
                  'base_quantity':
                      _getBaseQuantity(item.product, item.targetField),
                  'counted_quantity': item.counted,
                  'expected_version': item.product.version,
                  'target_field': item.targetField,
                })
            .toList(growable: false);
      }

      final response = widget.sessionCreator != null
          ? await widget.sessionCreator!(
              requestId: _pendingRequestId!,
              note: _pendingNote!,
              items: _pendingSessionItems!,
            )
          : await ApiService().admin.createStocktakeSession(
                requestId: _pendingRequestId!,
                note: _pendingNote!,
                items: _pendingSessionItems!,
              );
      final stocktakeId = response['stocktake_id']?.toString() ?? '';
      if (response['success'] != true || stocktakeId.isEmpty) {
        throw const FormatException('لم يؤكد الخادم حفظ جلسة الجرد');
      }

      final savedCounts = _pendingCounts!;
      final diffs = savedCounts.where((item) => item.diff != 0).toList();

      final conflictCount =
          int.tryParse(response['conflict_count']?.toString() ?? '');
      if (conflictCount == null || conflictCount < 0) {
        throw const FormatException('لم يؤكد الخادم حالة تعارض الجرد');
      }

      if (conflictCount > 0) {
        _clearPendingRequest();
        if (mounted) {
          setState(() {
            _savingSession = false;
            _requiresProductRefresh = true;
            _sessionError =
                'حُفظ سجل الجرد مع تعارض في $conflictCount مادة ولم تُضف الفروقات. '
                'ارجع وحدّث المخزون ثم راجع الأرصدة؛ ستبقى الأعداد محفوظة.';
          });
        }
        return;
      }

      if (!widget.provider.canEditDraft ||
          diffs.any((item) => widget.provider.hasLine(item.product.code))) {
        _clearPendingRequest();
        if (mounted) {
          setState(() {
            _savingSession = false;
            _sessionError =
                'حُفظ سجل الجرد لكن تغيّرت السلة؛ راجعها قبل إضافة الفروقات.';
          });
        }
        return;
      }

      if (conflictCount == 0) {
        for (final item in diffs) {
          final available =
              item.product.quantity - item.product.reservedQuantity;
          widget.provider.setLine(
            StockItem(
              product: item.product,
              status: available <= 0
                  ? StockStatus.out
                  : isLowStock(available, item.product.minimumStock)
                      ? StockStatus.low
                      : StockStatus.ok,
            ),
            operation: StockOperation.set,
            quantity: item.counted,
            reason: _pendingNote!,
            targetField: item.targetField,
          );
        }
      }

      if (!mounted) return;
      if (diffs.isEmpty) {
        AppToast.show(
          context,
          'حُفظ جرد ${savedCounts.length} مادة دون فروقات.',
        );
      }

      // Clear persistence upon successful submission
      await _persistenceWrites;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_persistenceKey);

      if (mounted) {
        Navigator.pop(context, diffs.length);
      }
    } on ApiException catch (error) {
      const editableValidationErrors = {
        'INVALID_STOCKTAKE_NOTE',
        'INVALID_STOCKTAKE_ITEMS',
        'INVALID_STOCKTAKE_ITEM',
      };
      if (editableValidationErrors.contains(error.code.toUpperCase())) {
        _clearPendingRequest();
      }
      if (mounted) {
        setState(() {
          _savingSession = false;
          _sessionError = error.toString();
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _savingSession = false;
          _sessionError = error.toString();
        });
      }
    }
  }

  void _clearPendingRequest() {
    _pendingRequestId = null;
    _pendingNote = null;
    _pendingSessionItems = null;
    _pendingCounts = null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pending = _pendingDiffs();
    final counted =
        _pendingRequestId == null ? _countedItems() : _pendingCounts!;
    final invalidCount = _invalidCount;
    final duplicateCodes = _duplicateCodes;
    final missingTargets = _missingCountTargets;
    final needsReview = _hasUnreviewedSnapshot;
    final unavailableCounts = _hasUnavailableCounts;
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
                  enabled: _initialized &&
                      !_restoreFailed &&
                      !_savingSession &&
                      _pendingRequestId == null,
                  onChanged: (_) => _persist(),
                  decoration: const InputDecoration(
                    labelText: 'سبب الجرد',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                ),
                const SizedBox(height: 12),
                SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                        value: 'physical_quantity', label: Text('فعلي')),
                    ButtonSegment(
                        value: 'isolated_quantity', label: Text('محجوز')),
                    ButtonSegment(
                        value: 'damaged_quantity', label: Text('تالف')),
                  ],
                  selected: {_targetField},
                  onSelectionChanged: _restoreFailed ||
                          _savingSession ||
                          _pendingRequestId != null
                      ? null
                      : (selection) {
                          setState(() => _targetField = selection.first);
                          _persist();
                        },
                ),
                const SizedBox(height: 8),
                Text(
                  'أدخل الكمية الفعلية للمواد التي عددتها فقط. '
                  'سيُحفظ سجل لكل مادة معدودة، بما فيها المواد المطابقة؛ '
                  'وتُضاف الفروقات إلى السلة للمراجعة. '
                  'الفاصلة للتجميع والنقطة أو ٫ للكسور.',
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
                      final diff = _diffFor(p, _targetField);
                      final controller = _controllerFor(p.code, _targetField);
                      final invalid = _isInvalidCount(controller.text);
                      final baseQty = _getBaseQuantity(p, _targetField);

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
                                      'الرمز: ${p.code} • في النظام: ${_fmt(baseQty)}',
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
                                    if (diff == 0 && controller.text.isNotEmpty)
                                      Text(
                                        'مطابق للرصيد',
                                        style: TextStyle(
                                          color: theme.colorScheme.primary,
                                          fontWeight: FontWeight.w600,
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
                                  enabled: _initialized &&
                                      !_restoreFailed &&
                                      duplicateCodes.isEmpty &&
                                      !_savingSession &&
                                      _pendingRequestId == null,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  textAlign: TextAlign.center,
                                  inputFormatters: const [
                                    _StocktakeNumberFormatter()
                                  ],
                                  onChanged: (_) {
                                    setState(() {
                                      final key = '${p.code}:$_targetField';
                                      if (controller.text.trim().isEmpty) {
                                        _snapshots.remove(key);
                                      } else {
                                        _snapshots.putIfAbsent(
                                          key,
                                          () => (
                                            quantity: baseQty,
                                            version: p.version,
                                          ),
                                        );
                                      }
                                    });
                                    _persist();
                                  },
                                  decoration: InputDecoration(
                                    labelText: 'العدد',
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
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (duplicateCodes.isNotEmpty)
                    Text(
                      'تعذر الجرد لوجود رموز مواد مكررة: ${duplicateCodes.join('، ')}. '
                      'صحح التكرار وحدّث المخزون.',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (unavailableCounts)
                    Text(
                      'جرد المعزول أو التالف غير متاح حاليًا من سلة المخزون؛ '
                      'احتُفظ بالمدخلات ويمكن مسحها يدويًا.',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (missingTargets.isNotEmpty)
                    Text(
                      'توجد أعداد محفوظة لمواد لم تعد في القائمة؛ لم تُحذف.',
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (missingTargets.isNotEmpty && _pendingRequestId == null)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          for (final key in missingTargets) {
                            _counts.remove(key)?.dispose();
                            _snapshots.remove(key);
                          }
                        });
                        _persist();
                      },
                      child: const Text('حذف أعداد المواد غير الموجودة'),
                    ),
                  if (needsReview &&
                      missingTargets.isEmpty &&
                      duplicateCodes.isEmpty &&
                      _pendingRequestId == null &&
                      !_requiresProductRefresh)
                    TextButton(
                      onPressed: _acceptCurrentSnapshots,
                      child: const Text('راجع الأرصدة المعروضة واعتمدها للجرد'),
                    ),
                  if (_sessionError != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        'تعذر حفظ جلسة الجرد: $_sessionError'
                        '${_pendingRequestId == null ? '' : '\nأعد المحاولة لإرسال الطلب نفسه.'}',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  if (_persistenceError != null)
                    Text(
                      _persistenceError!,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  if (invalidCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Text(
                        '$invalidCount سطر${invalidCount == 1 ? '' : 'اً'} غير صالح — صحح القيم قبل إضافة الفروقات',
                        textAlign: TextAlign.center,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                  FilledButton.icon(
                    onPressed: !_initialized ||
                            counted.isEmpty ||
                            invalidCount > 0 ||
                            _savingSession ||
                            _persistenceError != null ||
                            (_pendingRequestId == null &&
                                (duplicateCodes.isNotEmpty ||
                                    needsReview ||
                                    unavailableCounts ||
                                    _requiresProductRefresh))
                        ? null
                        : _applyToDraft,
                    icon: _savingSession
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.playlist_add_check),
                    label: Text(
                      _savingSession
                          ? 'جارٍ حفظ الجرد'
                          : _pendingRequestId != null
                              ? 'إعادة محاولة حفظ الجرد'
                              : pending.isEmpty
                                  ? 'حفظ جرد ${counted.length} مادة مطابقة'
                                  : 'حفظ الجرد وإضافة ${pending.length} فرق',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _fmt(double value) {
    if (value == value.truncateToDouble()) return value.toInt().toString();
    return value.toString();
  }
}
