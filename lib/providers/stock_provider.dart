import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/stock_models.dart';
import '../services/api_service.dart';

typedef StockBatchSubmitter = Future<Map<String, dynamic>> Function({
  required String requestId,
  required List<Map<String, dynamic>> items,
  required String note,
  required bool allowNegative,
});

/// مزود حالة شاشة المخزون
///
/// - قائمة مرقمة (50 مادة لكل صفحة) مع بحث وفلاتر وترتيب.
/// - سلة تعديلات محلية (Draft) تُحفظ في الجهاز ولا تضيع عند إغلاق التطبيق.
/// - إرسال لقطة ثابتة من السلة وحمولتها بمعرّف ثابت لإعادة المحاولة بأمان.
/// - التحقق النهائي (التكرار، الإصدار، الصلاحيات) يتم في Code.gs.
class StockProvider extends ChangeNotifier {
  static const int pageSize = 50;
  static const String _draftKeyPrefix = 'stock_draft_v1_';
  static const String _pendingBatchKeyPrefix = 'stock_pending_batch_v1_';
  static const String _legacyDraftKey = 'stock_draft_v1';
  static const String _filterKey = 'stock_filter_v1';
  static const String _sortKey = 'stock_sort_v1';
  static const int _draftSchemaVersion = 2;

  StockProvider({
    required this.storageScope,
    this.batchSubmitter,
  });

  final String storageScope;
  final StockBatchSubmitter? batchSubmitter;

  String? get _draftKey {
    if (storageScope.trim().isEmpty) return null;
    final digest = sha256.convert(utf8.encode(storageScope));
    return '$_draftKeyPrefix$digest';
  }

  String? get _pendingBatchKey {
    if (storageScope.trim().isEmpty) return null;
    final digest = sha256.convert(utf8.encode(storageScope));
    return '$_pendingBatchKeyPrefix$digest';
  }

  static const Set<String> filters = {'all', 'out', 'low', 'reserved'};
  static const Set<String> sorts = {'name', 'code', 'quantity', 'updated'};

  String _filter = 'all';
  String _sort = 'name';
  String _query = '';

  List<StockItem> _items = const [];
  StockSummary _summary = StockSummary.empty;
  int _page = 0;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _initialized = false;
  String? _error;
  int _requestId = 0;

  final Map<String, StockDraftLine> _draft = {};
  String? _pendingRequestId;
  List<Map<String, dynamic>>? _pendingRequestItems;
  String? _pendingRequestNote;
  bool? _pendingAllowNegative;
  Map<String, StockDraftLine>? _pendingSubmittedLines;
  final List<String> _draftRestoreIssues = [];
  bool _pendingOperationInvalid = false;
  bool _submitting = false;
  bool _restoredDraft = false;
  StockBatchOutcome? _lastOutcome;

  String get filter => _filter;
  String get sort => _sort;
  String get query => _query;
  List<StockItem> get items => _items;
  StockSummary get summary => _summary;
  int get total => _total;
  bool get hasMore => _hasMore;
  bool get isLoading => _loading;
  bool get isLoadingMore => _loadingMore;
  bool get isInitialized => _initialized;
  bool get isSubmitting => _submitting;
  String? get error => _error;

  /// هل استُعيدت سلة تعديلات غير مرسلة عند فتح الشاشة (لعرض تنبيه)
  bool get restoredDraft => _restoredDraft;
  List<String> get draftRestoreIssues =>
      List<String>.unmodifiable(_draftRestoreIssues);
  StockBatchOutcome? get lastOutcome => _lastOutcome;

  List<StockDraftLine> get draftLines => _draft.values.toList(growable: false);
  int get draftCount => _draft.length;
  bool get hasDraft => _draft.isNotEmpty;
  bool get hasPendingBatch => _pendingRequestId != null;
  bool get canEditDraft =>
      !_submitting && _pendingRequestId == null && !_pendingOperationInvalid;

  /// يحمّل السلة والفلاتر المحفوظة ثم الصفحة الأولى
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _loadPersisted();
    await refresh();
  }

  /// يستعيد السلة المحفوظة فقط دون تحميل الصفحة (الشاشة تحمّل قائمتها بنفسها)
  Future<void> restoreDraft() async {
    if (_initialized) return;
    _initialized = true;
    await _loadPersisted();
    notifyListeners();
  }

  void acknowledgeRestoredDraft() {
    if (!_restoredDraft) return;
    _restoredDraft = false;
    notifyListeners();
  }

  Future<void> refresh() async {
    final requestId = ++_requestId;
    _loading = true;
    _error = null;
    notifyListeners();
    try {
      final page = await _fetchPage(1);
      if (requestId != _requestId) return;
      _items = page.items;
      _page = page.page;
      _total = page.total;
      _hasMore = page.hasMore;
      _summary = page.summary;
    } catch (error) {
      if (requestId != _requestId) return;
      _items = const [];
      _hasMore = false;
      _error = _messageOf(error);
    } finally {
      if (requestId == _requestId) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore() async {
    if (_loading || _loadingMore || !_hasMore) return;
    final requestId = _requestId;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _fetchPage(_page + 1);
      if (requestId != _requestId) return;
      _items = [..._items, ...page.items];
      _page = page.page;
      _total = page.total;
      _hasMore = page.hasMore;
    } catch (error) {
      if (requestId != _requestId) return;
      _error = _messageOf(error);
    } finally {
      _loadingMore = false;
      notifyListeners();
    }
  }

  Future<void> setFilter(String value) async {
    if (!filters.contains(value) || value == _filter) return;
    _filter = value;
    await _savePref(_filterKey, value);
    await refresh();
  }

  Future<void> setSort(String value) async {
    if (!sorts.contains(value) || value == _sort) return;
    _sort = value;
    await _savePref(_sortKey, value);
    await refresh();
  }

  Future<void> setQuery(String value) async {
    final normalized = value.trim();
    if (normalized == _query) return;
    _query = normalized;
    await refresh();
  }

  Future<StockPage> _fetchPage(int page) async {
    final response = await ApiService().admin.getStockPage(
          page: page,
          pageSize: pageSize,
          filter: _filter,
          sort: _sort,
          query: _query,
        );
    return StockPage.fromJson(response);
  }

  // ---------------------------------------------------------------------------
  // سلة التعديلات
  // ---------------------------------------------------------------------------

  StockDraftLine? lineFor(String code) => _draft[code];

  bool hasLine(String code) => _draft.containsKey(code);

  /// يضيف سطراً أو يستبدل سطر المادة إن وُجد (لا تكرار في السلة).
  /// يحتفظ بالكمية والإصدار الأصليين عند إعادة التعديل حتى يُكشف التعارض.
  void setLine(
    StockItem item, {
    required StockOperation operation,
    required double quantity,
    required String reason,
    String targetField = 'physical_quantity',
  }) {
    if (_submitting || _pendingRequestId != null || _pendingOperationInvalid) {
      return;
    }
    final existing = _draft[item.code];

    // Determine base quantity and version based on target field
    double baseQuantity;
    switch (targetField) {
      case 'isolated_quantity':
        baseQuantity = item.product.isolatedQuantity;
        break;
      case 'damaged_quantity':
        baseQuantity = item.product.damagedQuantity;
        break;
      default:
        baseQuantity = existing?.baseQuantity ?? item.quantity;
    }

    _draft[item.code] = StockDraftLine(
      code: item.code,
      name: item.name,
      operation: operation,
      quantity: quantity,
      reason: reason.trim(),
      baseQuantity: baseQuantity,
      expectedVersion: existing?.expectedVersion ?? item.version,
      targetField: targetField,
    );
    _lastOutcome = null;
    _clearPendingRequest();
    _persistDraft();
    notifyListeners();
  }

  void removeLine(String code) {
    if (_submitting || _pendingRequestId != null || _pendingOperationInvalid) {
      return;
    }
    if (_draft.remove(code) == null) return;
    _clearPendingRequest();
    _persistDraft();
    notifyListeners();
  }

  void clearDraft() {
    if (_submitting || _pendingRequestId != null || _pendingOperationInvalid) {
      return;
    }
    if (_draft.isEmpty) return;
    _draft.clear();
    _clearPendingRequest();
    _lastOutcome = null;
    _persistDraft();
    notifyListeners();
  }

  /// فحص سطور السلة محلياً قبل الإرسال (الخادم يتحقق مرة أخرى)
  String? validateDraft() {
    if (_draft.isEmpty) return 'السلة فارغة';
    return _validateLines(_draft.values);
  }

  String? _validateLines(Iterable<StockDraftLine> lines) {
    for (final line in lines) {
      if (line.targetField != 'physical_quantity') {
        return 'تعديل المعزول أو التالف غير متاح حاليًا من سلة المخزون للمادة ${line.code}';
      }
      if (!line.quantity.isFinite ||
          !line.baseQuantity.isFinite ||
          !line.resultingQuantity.isFinite ||
          line.expectedVersion < 0) {
        return 'الكمية غير صالحة للمادة ${line.code}';
      }
      if (line.reason.length < 2) {
        return 'أدخل سبب التعديل (حرفان على الأقل) للمادة ${line.code}';
      }
      if (line.quantity < 0) {
        return 'الكمية لا يمكن أن تكون سالبة للمادة ${line.code}';
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // الإرسال
  // ---------------------------------------------------------------------------

  /// يرسل السلة دفعة واحدة. يعيد null إذا كانت السلة فارغة أو الإرسال جارٍ.
  /// يرمي ApiException عند الفشل، وتبقى السلة كما هي للمحاولة لاحقاً.
  Future<StockBatchOutcome?> submitDraft({
    String note = '',
    bool allowNegative = false,
  }) async {
    if (_submitting || (_draft.isEmpty && _pendingRequestId == null)) {
      return null;
    }
    if (_pendingOperationInvalid ||
        (_pendingRequestId != null &&
            (_pendingRequestItems == null ||
                _pendingSubmittedLines == null ||
                _pendingRequestNote == null ||
                _pendingAllowNegative == null))) {
      throw ApiException(
        code: 'pending_batch_unavailable',
        message:
            'تعذر استعادة بيانات الدفعة السابقة بأمان. لم يتم إرسال أي تعديل جديد.',
      );
    }
    final problem = _pendingRequestId == null
        ? validateDraft()
        : _validateLines(_pendingSubmittedLines!.values);
    if (problem != null) {
      throw ApiException(code: 'validation_error', message: problem);
    }

    _submitting = true;
    _error = null;
    if (_pendingRequestId == null) {
      _pendingRequestId = _newRequestId();
      final submittedLines = Map<String, StockDraftLine>.unmodifiable(_draft);
      _pendingSubmittedLines = submittedLines;
      _pendingRequestItems = List<Map<String, dynamic>>.unmodifiable(
        submittedLines.values.map(
          (line) => Map<String, dynamic>.unmodifiable(line.toRequestItem()),
        ),
      );
      _pendingRequestNote = note.trim();
      _pendingAllowNegative = allowNegative;
    }
    final submittedLines = _pendingSubmittedLines!;
    final requestId = _pendingRequestId!;
    final requestItems = _pendingRequestItems!;
    final requestNote = _pendingRequestNote!;
    final requestAllowNegative = _pendingAllowNegative!;
    notifyListeners();

    try {
      await _persistPendingBatch();
      final response = batchSubmitter != null
          ? await batchSubmitter!(
              requestId: requestId,
              items: requestItems,
              note: requestNote,
              allowNegative: requestAllowNegative,
            )
          : await ApiService().admin.updateStockBatch(
                requestId: requestId,
                items: requestItems,
                conflictPolicy: 'abort',
                note: requestNote,
                allowNegative: requestAllowNegative,
              );
      final outcome = StockBatchOutcome.fromJson(response);
      _lastOutcome = outcome;
      _clearPendingRequest();
      await _removePendingBatch();
      _applyOutcome(outcome, submittedLines);
      await _persistDraft();
      if (outcome.status == 'applied' ||
          outcome.status == 'partially_applied' ||
          outcome.status == 'pending') {
        await refresh();
      }
      return outcome;
    } on ApiException catch (error) {
      // نبقي request_id عند فشل الشبكة أو الأخطاء القابلة لإعادة المحاولة
      if (!error.retryable && !error.transportFailure) {
        _clearPendingRequest();
        await _removePendingBatch();
        await _persistDraft();
      }
      rethrow;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  void _applyOutcome(
    StockBatchOutcome outcome,
    Map<String, StockDraftLine> submittedLines,
  ) {
    void removeSubmittedLine(String code) {
      final submitted = submittedLines[code];
      final current = _draft[code];
      if (submitted != null &&
          (identical(current, submitted) ||
              (current != null &&
                  jsonEncode(current.toJson()) ==
                      jsonEncode(submitted.toJson())))) {
        _draft.remove(code);
      }
    }

    switch (outcome.status) {
      case 'applied':
      case 'pending':
        for (final code in submittedLines.keys) {
          removeSubmittedLine(code);
        }
        break;
      case 'partially_applied':
        for (final line in outcome.applied) {
          removeSubmittedLine(line.code);
        }
        break;
      default:
        // conflict / rejected_validation / rejected: تبقى السلة كما هي
        break;
    }
  }

  /// لحل التعارض: إما الإبقاء على قيمة الخادم (حذف السطر) أو تطبيق تعديلي
  /// على القيمة الحالية للخادم. بعدها يُعاد الإرسال.
  void resolveConflicts({required bool keepServerValue}) {
    if (_submitting) return;
    final outcome = _lastOutcome;
    if (outcome == null || outcome.conflicts.isEmpty) return;
    for (final conflict in outcome.conflicts) {
      final line = _draft[conflict.code];
      if (line == null) continue;
      if (keepServerValue) {
        _draft.remove(conflict.code);
      } else {
        _draft[conflict.code] = StockDraftLine(
          code: line.code,
          name: line.name,
          operation: line.operation,
          quantity: line.quantity,
          reason: line.reason,
          baseQuantity: conflict.serverQuantity,
          expectedVersion: conflict.serverVersion,
          targetField: line.targetField,
        );
      }
    }
    _lastOutcome = null;
    _clearPendingRequest();
    _persistDraft();
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // التكرار والدفعات (المدير)
  // ---------------------------------------------------------------------------

  /// يبحث عن مواد مشابهة برمز أو اسم قبل الإضافة
  Future<List<Map<String, dynamic>>> checkDuplicateCandidate({
    String? code,
    String? name,
  }) async {
    final response = await ApiService().admin.checkStockDuplicateCandidate(
          code: code,
          name: name,
        );
    final rows = response['duplicates'];
    if (rows is! List) return const [];
    return rows
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList(growable: false);
  }

  Future<StockBatchPage> fetchBatches(
      {String status = 'all', int page = 1}) async {
    final response = await ApiService().admin.getStockBatches(
          status: status,
          page: page,
        );
    return StockBatchPage.fromJson(response);
  }

  Future<StockBatchOutcome> approveBatch(
    String batchId, {
    String decisionNote = '',
    bool allowNegative = false,
  }) async {
    final response = await ApiService().admin.approveStockBatch(
          batchId: batchId,
          decisionNote: decisionNote,
          allowNegative: allowNegative,
        );
    final outcome = StockBatchOutcome.fromJson(response);
    if (outcome.status == 'applied' || outcome.status == 'partially_applied') {
      await refresh();
    }
    return outcome;
  }

  Future<void> rejectBatch(String batchId, {String decisionNote = ''}) async {
    await ApiService().admin.rejectStockBatch(
          batchId: batchId,
          decisionNote: decisionNote,
        );
  }

  /// يتراجع عن الدفعة المطبّقة ثم يحدّث المخزون المعروض
  Future<void> undoBatch(String batchId) async {
    await ApiService().admin.undoStockBatch(batchId: batchId);
    await refresh();
  }

  // ---------------------------------------------------------------------------
  // الحفظ المحلي
  // ---------------------------------------------------------------------------

  static String _newRequestId() {
    final random = Random.secure().nextInt(1 << 32).toRadixString(16);
    return 'stk-${DateTime.now().microsecondsSinceEpoch}-$random';
  }

  Future<void> _loadPersisted() async {
    SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (_) {
      _draftRestoreIssues.add('تعذر فتح التخزين المحلي للمسودة.');
      return;
    }

    _filter = prefs.getString(_filterKey) ?? _filter;
    _sort = prefs.getString(_sortKey) ?? _sort;
    if (!filters.contains(_filter)) _filter = 'all';
    if (!sorts.contains(_sort)) _sort = 'name';
    await prefs.remove(_legacyDraftKey);

    final key = _draftKey;
    if (key == null) return;
    final raw = prefs.getString(key);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          _draftRestoreIssues.add('تعذر التحقق من ملكية المسودة المحفوظة.');
        } else if (decoded['owner'] != storageScope) {
          // Ignore drafts belonging to another account/storage scope.
        } else if (decoded['schema_version'] != null &&
            decoded['schema_version'] != 1 &&
            decoded['schema_version'] != _draftSchemaVersion) {
          _draftRestoreIssues.add('إصدار المسودة المحفوظة غير مدعوم.');
        } else if (decoded['lines'] is! List) {
          _draftRestoreIssues.add('تنسيق قائمة المسودة المحفوظة غير صالح.');
        } else {
          final lines = decoded['lines'] as List;
          for (var index = 0; index < lines.length; index++) {
            final row = lines[index];
            try {
              if (row is! Map) {
                throw const FormatException('السطر ليس كائنًا صالحًا');
              }
              final line =
                  StockDraftLine.fromJson(Map<String, dynamic>.from(row));
              _draft[line.code] = line;
            } catch (error) {
              final code =
                  row is Map ? row['code']?.toString().trim() ?? '' : '';
              _draftRestoreIssues.add(
                'تعذر استعادة السطر ${index + 1}${code.isEmpty ? '' : ' ($code)'}: ${error is FormatException ? error.message : 'بيانات غير صالحة'}.',
              );
            }
          }

          final legacyRequestId = decoded['request_id']?.toString();
          final legacyPending = decoded['pending_batch'];
          if (legacyRequestId != null && legacyRequestId.isNotEmpty) {
            try {
              if (legacyPending is! Map) {
                throw const FormatException('بيانات الدفعة غير موجودة');
              }
              _restorePendingBatch(
                Map<String, dynamic>.from(legacyPending),
                requestId: legacyRequestId,
                requireFingerprint: false,
              );
              await _persistPendingBatch();
            } catch (error) {
              _pendingOperationInvalid = true;
              _draftRestoreIssues.add(
                'تعذر استعادة عملية مخزون معلّقة بأمان: ${error is FormatException ? error.message : 'فشل حفظ العملية'}.',
              );
            }
          }
        }
      } catch (_) {
        _draftRestoreIssues.add('ملف المسودة المحفوظة تالف ولا يمكن قراءته.');
      }
    }

    if (_pendingRequestId == null && !_pendingOperationInvalid) {
      final pendingRaw = prefs.getString(_pendingBatchKey!);
      if (pendingRaw != null && pendingRaw.isNotEmpty) {
        try {
          final pending = jsonDecode(pendingRaw);
          if (pending is! Map ||
              pending['schema_version'] != 1 ||
              pending['owner'] != storageScope) {
            throw const FormatException('بيانات العملية غير مطابقة');
          }
          _restorePendingBatch(
            Map<String, dynamic>.from(pending),
            requestId: pending['request_id']?.toString() ?? '',
            requireFingerprint: true,
          );
        } catch (error) {
          _pendingOperationInvalid = true;
          _draftRestoreIssues.add(
            'تعذر التحقق من عملية مخزون محفوظة: ${error is FormatException ? error.message : 'بيانات غير صالحة'}.',
          );
        }
      }
    }
    _restoredDraft = _draft.isNotEmpty || _draftRestoreIssues.isNotEmpty;
  }

  void _restorePendingBatch(
    Map<String, dynamic> pending, {
    required String requestId,
    required bool requireFingerprint,
  }) {
    if (requestId.trim().isEmpty ||
        pending['items'] is! List ||
        (requireFingerprint && pending['lines'] is! List) ||
        pending['note'] is! String ||
        pending['allow_negative'] is! bool) {
      throw const FormatException('حقول العملية الأساسية ناقصة');
    }
    final items = <Map<String, dynamic>>[];
    for (final rawItem in pending['items'] as List) {
      if (rawItem is! Map) {
        throw const FormatException('عنصر الدفعة غير صالح');
      }
      final item = Map<String, dynamic>.from(rawItem);
      final code = item['code']?.toString().trim() ?? '';
      final operation = StockOperation.parseDraft(item['operation']);
      final quantityValue = item['quantity'];
      final quantity = quantityValue is num
          ? quantityValue.toDouble()
          : double.tryParse('$quantityValue');
      final expectedVersion = item['expected_version'];
      final baseValue = item['base_quantity'];
      final baseQuantity = baseValue is num
          ? baseValue.toDouble()
          : baseValue == null
              ? null
              : double.tryParse('$baseValue');
      final reason = item['reason']?.toString() ?? '';
      final targetField =
          item['target_field']?.toString() ?? 'physical_quantity';
      if (code.isEmpty ||
          quantity == null ||
          !quantity.isFinite ||
          (baseValue != null &&
              (baseQuantity == null || !baseQuantity.isFinite)) ||
          expectedVersion is! int ||
          expectedVersion < 0 ||
          reason.trim().isEmpty) {
        throw const FormatException('عنصر الدفعة يحتوي بيانات غير صالحة');
      }
      items.add({
        'code': code,
        'operation': operation.wire,
        'quantity': quantity,
        if (baseValue != null) 'base_quantity': baseQuantity,
        'expected_version': expectedVersion,
        'reason': reason,
        'target_field': targetField,
      });
    }
    if (items.isEmpty) throw const FormatException('الدفعة فارغة');

    final submittedLines = <String, StockDraftLine>{};
    final rawLines = pending['lines'];
    if (rawLines is List) {
      for (final rawLine in rawLines) {
        if (rawLine is! Map) {
          throw const FormatException('سطر العملية غير صالح');
        }
        final line =
            StockDraftLine.fromJson(Map<String, dynamic>.from(rawLine));
        submittedLines[line.code] = line;
      }
    } else if (!requireFingerprint) {
      for (final item in items) {
        final line = _draft[item['code']];
        if (line == null || !_lineMatchesItem(line, item)) {
          throw const FormatException('سطور المسودة لا تطابق الحمولة القديمة');
        }
        submittedLines[line.code] = line;
      }
    } else {
      throw const FormatException('سطور العملية غير موجودة');
    }
    if (submittedLines.length != items.length ||
        items.any((item) {
          final line = submittedLines[item['code']];
          return line == null || !_lineMatchesItem(line, item);
        })) {
      throw const FormatException('سطور العملية لا تطابق الحمولة');
    }

    final note = pending['note'] as String;
    final allowNegative = pending['allow_negative'] as bool;
    final fingerprint =
        _pendingFingerprint(requestId, items, note, allowNegative);
    if (requireFingerprint && pending['fingerprint'] != fingerprint) {
      throw const FormatException('بصمة العملية لا تطابق حمولتها');
    }
    _pendingRequestId = requestId;
    _pendingRequestItems = List<Map<String, dynamic>>.unmodifiable(
      items.map(Map<String, dynamic>.unmodifiable),
    );
    _pendingRequestNote = note;
    _pendingAllowNegative = allowNegative;
    _pendingSubmittedLines = Map<String, StockDraftLine>.unmodifiable(
      submittedLines,
    );
    for (final entry in submittedLines.entries) {
      _draft.putIfAbsent(entry.key, () => entry.value);
    }
  }

  bool _lineMatchesItem(
    StockDraftLine line,
    Map<String, dynamic> item,
  ) {
    final requestItem = line.toRequestItem();
    return requestItem['code'] == item['code'] &&
        requestItem['operation'] == item['operation'] &&
        (requestItem['quantity'] as num).toDouble() ==
            (item['quantity'] as num).toDouble() &&
        requestItem['expected_version'] == item['expected_version'] &&
        requestItem['reason'] == item['reason'] &&
        requestItem['target_field'] == item['target_field'] &&
        (!item.containsKey('base_quantity') ||
            line.baseQuantity == (item['base_quantity'] as num).toDouble());
  }

  String _pendingFingerprint(
    String requestId,
    List<Map<String, dynamic>> items,
    String note,
    bool allowNegative,
  ) {
    final canonicalItems = items
        .map((item) => [
              item['code'],
              item['operation'],
              // نستخدم formatNumber لتجنب اختلاف .0 بين المنصات
              (item['quantity'] as num)
                  .toString()
                  .replaceFirst(RegExp(r'\.0$'), ''),
              item['expected_version'],
              item['reason'],
              item['target_field'] ?? 'physical_quantity',
              if (item.containsKey('base_quantity'))
                (item['base_quantity'] as num)
                    .toString()
                    .replaceFirst(RegExp(r'\.0$'), ''),
            ])
        .toList(growable: false);
    return sha256
        .convert(utf8.encode(jsonEncode([
          requestId,
          canonicalItems,
          note,
          allowNegative,
        ])))
        .toString();
  }

  Future<void> _persistDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = _draftKey;
      if (key == null) return;
      if (_draft.isEmpty) {
        await prefs.remove(key);
        return;
      }
      await prefs.setString(
        key,
        jsonEncode({
          'schema_version': _draftSchemaVersion,
          'owner': storageScope,
          'lines': _draft.values.map((line) => line.toJson()).toList(),
        }),
      );
    } catch (error) {
      debugPrint('Stock draft persistence failed: ${error.runtimeType}');
      // الحفظ المحلي اختياري
    }
  }

  Future<void> _persistPendingBatch() async {
    final key = _pendingBatchKey;
    final requestId = _pendingRequestId;
    final items = _pendingRequestItems;
    final lines = _pendingSubmittedLines;
    final note = _pendingRequestNote;
    final allowNegative = _pendingAllowNegative;
    if (key == null ||
        requestId == null ||
        items == null ||
        lines == null ||
        note == null ||
        allowNegative == null) {
      throw StateError('Stock pending batch is incomplete');
    }
    final fingerprint =
        _pendingFingerprint(requestId, items, note, allowNegative);
    final encoded = jsonEncode({
      'schema_version': 1,
      'owner': storageScope,
      'request_id': requestId,
      'items': items,
      'lines': lines.values.map((line) => line.toJson()).toList(),
      'note': note,
      'allow_negative': allowNegative,
      'fingerprint': fingerprint,
    });
    final prefs = await SharedPreferences.getInstance();
    final saved = await prefs.setString(key, encoded);
    if (!saved || prefs.getString(key) != encoded) {
      throw StateError('Unable to persist the stock pending batch');
    }
  }

  Future<void> _removePendingBatch() async {
    try {
      final key = _pendingBatchKey;
      if (key == null) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(key);
    } catch (error) {
      debugPrint('Pending stock batch cleanup failed: ${error.runtimeType}');
    }
  }

  void _clearPendingRequest() {
    _pendingRequestId = null;
    _pendingRequestItems = null;
    _pendingRequestNote = null;
    _pendingAllowNegative = null;
    _pendingSubmittedLines = null;
  }

  Future<void> _savePref(String key, String value) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(key, value);
    } catch (_) {
      // الحفظ اختياري
    }
  }

  String _messageOf(Object error) {
    if (error is ApiException) return error.message;
    return 'تعذر الاتصال بالخادم، حاول مرة أخرى';
  }
}
