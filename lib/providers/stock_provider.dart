import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/stock_models.dart';
import '../services/api_service.dart';

/// مزود حالة شاشة المخزون
///
/// - قائمة مرقمة (50 مادة لكل صفحة) مع بحث وفلاتر وترتيب.
/// - سلة تعديلات محلية (Draft) تُحفظ في الجهاز ولا تضيع عند إغلاق التطبيق.
/// - إرسال السلة دفعة واحدة مع request_id ثابت حتى لا تُنفّذ الدفعة مرتين.
/// - التحقق النهائي (التكرار، الإصدار، الصلاحيات) يتم في Code.gs.
class StockProvider extends ChangeNotifier {
  static const int pageSize = 50;
  static const String _draftKey = 'stock_draft_v1';
  static const String _filterKey = 'stock_filter_v1';
  static const String _sortKey = 'stock_sort_v1';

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
  StockBatchOutcome? get lastOutcome => _lastOutcome;

  List<StockDraftLine> get draftLines => _draft.values.toList(growable: false);
  int get draftCount => _draft.length;
  bool get hasDraft => _draft.isNotEmpty;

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
  }) {
    final existing = _draft[item.code];
    _draft[item.code] = StockDraftLine(
      code: item.code,
      name: item.name,
      operation: operation,
      quantity: quantity,
      reason: reason.trim(),
      baseQuantity: existing?.baseQuantity ?? item.quantity,
      expectedVersion: existing?.expectedVersion ?? item.version,
    );
    _lastOutcome = null;
    _pendingRequestId = null;
    _persistDraft();
    notifyListeners();
  }

  void removeLine(String code) {
    if (_draft.remove(code) == null) return;
    _pendingRequestId = null;
    _persistDraft();
    notifyListeners();
  }

  void clearDraft() {
    if (_draft.isEmpty) return;
    _draft.clear();
    _pendingRequestId = null;
    _lastOutcome = null;
    _persistDraft();
    notifyListeners();
  }

  /// فحص سطور السلة محلياً قبل الإرسال (الخادم يتحقق مرة أخرى)
  String? validateDraft() {
    if (_draft.isEmpty) return 'السلة فارغة';
    for (final line in _draft.values) {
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
    if (_submitting || _draft.isEmpty) return null;
    final problem = validateDraft();
    if (problem != null) {
      throw ApiException(code: 'validation_error', message: problem);
    }

    _submitting = true;
    _error = null;
    notifyListeners();

    final submittedCodes = _draft.keys.toList(growable: false);
    _pendingRequestId ??= _newRequestId();
    await _persistDraft();

    try {
      final response = await ApiService().admin.updateStockBatch(
            requestId: _pendingRequestId!,
            items: _draft.values.map((line) => line.toRequestItem()).toList(),
            conflictPolicy: 'abort',
            note: note.trim(),
            allowNegative: allowNegative,
          );
      final outcome = StockBatchOutcome.fromJson(response);
      _lastOutcome = outcome;
      _pendingRequestId = null;
      _applyOutcome(outcome, submittedCodes);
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
        _pendingRequestId = null;
        await _persistDraft();
      }
      rethrow;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  void _applyOutcome(StockBatchOutcome outcome, List<String> submittedCodes) {
    switch (outcome.status) {
      case 'applied':
      case 'pending':
        for (final code in submittedCodes) {
          _draft.remove(code);
        }
        break;
      case 'partially_applied':
        for (final line in outcome.applied) {
          _draft.remove(line.code);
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
        );
      }
    }
    _lastOutcome = null;
    _pendingRequestId = null;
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

  Future<StockBatchPage> fetchBatches({String status = 'all', int page = 1}) async {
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
    try {
      final prefs = await SharedPreferences.getInstance();
      _filter = prefs.getString(_filterKey) ?? _filter;
      _sort = prefs.getString(_sortKey) ?? _sort;
      if (!filters.contains(_filter)) _filter = 'all';
      if (!sorts.contains(_sort)) _sort = 'name';

      final raw = prefs.getString(_draftKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final lines = decoded['lines'];
      if (lines is! List) return;
      for (final row in lines.whereType<Map>()) {
        final line = StockDraftLine.fromJson(Map<String, dynamic>.from(row));
        if (line.code.isNotEmpty) _draft[line.code] = line;
      }
      final requestId = decoded['request_id']?.toString();
      _pendingRequestId = (requestId == null || requestId.isEmpty) ? null : requestId;
      _restoredDraft = _draft.isNotEmpty;
    } catch (_) {
      // سلة تالفة: نبدأ بسلة فارغة
      _draft.clear();
      _pendingRequestId = null;
    }
  }

  Future<void> _persistDraft() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_draft.isEmpty) {
        await prefs.remove(_draftKey);
        return;
      }
      await prefs.setString(
        _draftKey,
        jsonEncode({
          'request_id': _pendingRequestId,
          'lines': _draft.values.map((line) => line.toJson()).toList(),
        }),
      );
    } catch (_) {
      // الحفظ المحلي اختياري
    }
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
