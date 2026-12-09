import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audit_log_entry.dart';
import '../services/api_service.dart';

/// مزود حالة صفحة سجل العمليات
///
/// وضعان:
/// - عام: كل السجل مع فلاتر وتحميل تدريجي وحفظ آخر الفلاتر.
/// - كيان: سجل تغييرات كيان واحد (طلب مثلاً) دون ترقيم.
class AuditLogProvider extends ChangeNotifier {
  static const int pageSize = 30;
  static const String _filtersKey = 'audit_log_filters_v1';
  static const String _cacheKey = 'audit_log_cache_v1';

  final String? entity;
  final String? entityId;
  final bool persistFilters;

  AuditLogProvider({this.entity, this.entityId, this.persistFilters = true});

  bool get isEntityMode => entity != null && entityId != null;

  AuditFilters _filters = const AuditFilters();
  String _search = '';
  List<AuditLogEntry> _logs = const [];
  AuditLogSummary _summary = AuditLogSummary.empty;
  int _page = 0;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _isOffline = false;
  bool _initialized = false;
  String? _error;
  int _requestId = 0;

  AuditFilters get filters => _filters;
  String get search => _search;
  List<AuditLogEntry> get logs => _logs;
  AuditLogSummary get summary => _summary;
  int get total => _total;
  bool get hasMore => _hasMore;
  bool get isLoading => _loading;
  bool get isLoadingMore => _loadingMore;
  bool get isOffline => _isOffline;
  bool get isInitialized => _initialized;
  String? get error => _error;

  /// يحمّل الفلاتر المحفوظة ثم الصفحة الأولى
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    if (persistFilters && !isEntityMode) {
      await _loadSavedFilters();
    }
    await refresh();
  }

  Future<void> refresh() async {
    final requestId = ++_requestId;
    _loading = true;
    _error = null;
    notifyListeners();

    try {
      final page = isEntityMode ? await _fetchEntity() : await _fetchPage(1);
      if (requestId != _requestId) return;
      _logs = page.logs;
      _page = isEntityMode ? 1 : page.page;
      _total = page.total;
      _hasMore = page.hasMore;
      _summary = page.summary;
      _isOffline = false;
      if (!isEntityMode) await _saveCache(page.logs);
    } catch (error) {
      if (requestId != _requestId) return;
      final cached = isEntityMode ? null : await _loadCache();
      if (cached != null && cached.isNotEmpty) {
        _logs = cached;
        _isOffline = true;
        _hasMore = false;
        _error = null;
      } else {
        _logs = const [];
        _error = _messageOf(error);
      }
    } finally {
      if (requestId == _requestId) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadMore() async {
    if (isEntityMode || _loading || _loadingMore || !_hasMore || _isOffline) return;
    final requestId = _requestId;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _fetchPage(_page + 1);
      if (requestId != _requestId) return;
      _logs = [..._logs, ...page.logs];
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

  Future<void> applyFilters(AuditFilters filters) async {
    _filters = filters;
    notifyListeners();
    if (persistFilters && !isEntityMode) await _saveFilters();
    await refresh();
  }

  Future<void> setSearch(String value) async {
    final normalized = value.trim();
    if (normalized == _search) return;
    _search = normalized;
    await refresh();
  }

  Future<void> toggleSensitiveOnly() async {
    await applyFilters(_filters.copyWith(sensitiveOnly: !_filters.sensitiveOnly));
  }

  Future<void> resetFilters() async {
    await applyFilters(const AuditFilters());
  }

  Future<AuditLogPage> _fetchPage(int page) async {
    final range = _filters.dateRange;
    final response = await ApiService().admin.getAuditLogs(
          page: page,
          pageSize: pageSize,
          dateFrom: range.from,
          dateTo: range.to,
          userId: _filters.userId,
          role: _filters.role,
          module: _filters.module,
          actionType: _filters.actionType,
          status: _filters.status,
          search: _search,
          sensitiveOnly: _filters.sensitiveOnly,
        );
    return AuditLogPage.fromJson(response);
  }

  /// تصدير السجل بالفلاتر الحالية (الخادم يطبّق الصلاحيات والحد الأقصى)
  Future<({List<AuditLogEntry> logs, int total, bool truncated})> exportFiltered() async {
    final range = _filters.dateRange;
    final response = await ApiService().admin.exportAuditLogs(
          dateFrom: range.from,
          dateTo: range.to,
          userId: _filters.userId,
          role: _filters.role,
          module: _filters.module,
          actionType: _filters.actionType,
          status: _filters.status,
          search: _search,
          sensitiveOnly: _filters.sensitiveOnly,
        );
    final rawLogs = response['logs'];
    final logs = rawLogs is List
        ? rawLogs
            .whereType<Map>()
            .map((row) => AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
            .toList()
        : <AuditLogEntry>[];
    final total = response['total'];
    return (
      logs: logs,
      total: total is num ? total.toInt() : logs.length,
      truncated: response['truncated'] == true,
    );
  }

  Future<AuditLogPage> _fetchEntity() async {
    final response = await ApiService().admin.getEntityAuditHistory(
          entity: entity!,
          entityId: entityId!,
        );
    final logs = response['logs'];
    final rows = logs is List
        ? logs
            .whereType<Map>()
            .map((row) => AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
            .toList()
        : <AuditLogEntry>[];
    return AuditLogPage(
      logs: rows,
      page: 1,
      total: rows.length,
      hasMore: false,
      summary: AuditLogSummary.empty,
    );
  }

  Future<void> _loadSavedFilters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_filtersKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        _filters = AuditFilters.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {
      // تجاهل الفلاتر التالفة والبدء بالافتراضي
    }
  }

  Future<void> _saveFilters() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_filtersKey, jsonEncode(_filters.toJson()));
    } catch (_) {
      // الحفظ اختياري
    }
  }

  Future<void> _saveCache(List<AuditLogEntry> rows) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = rows.map((row) => row.toJson()).toList();
      await prefs.setString(_cacheKey, jsonEncode(payload));
    } catch (_) {
      // الكاش اختياري
    }
  }

  Future<List<AuditLogEntry>?> _loadCache() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return null;
      return decoded
          .whereType<Map>()
          .map((row) => AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
          .toList();
    } catch (_) {
      return null;
    }
  }

  String _messageOf(Object error) {
    if (error is ApiException) return error.message;
    return 'تعذّر تحميل سجل العمليات';
  }
}
