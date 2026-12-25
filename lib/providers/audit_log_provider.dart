import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/audit_log_entry.dart';
import '../services/api_service.dart';
import '../services/audit_log_storage.dart';

typedef AuditLogPageLoader = Future<AuditLogPage> Function(int page);

/// مزود حالة صفحة سجل العمليات
///
/// وضعان:
/// - عام: كل السجل مع فلاتر وتحميل تدريجي وحفظ آخر الفلاتر.
/// - كيان: سجل تغييرات كيان واحد (طلب مثلاً) دون ترقيم.
class AuditLogProvider extends ChangeNotifier {
  static const int pageSize = 30;
  static const String _cacheKeyPrefix = AuditLogStorage.cachePrefix;
  static const String _filtersKeyPrefix = AuditLogStorage.filtersPrefix;
  static const int _cacheSchemaVersion = 2;
  static const Duration _cacheMaxAge = Duration(days: 7);

  final String? entity;
  final String? entityId;
  final bool persistFilters;
  final AuditLogPageLoader? pageLoader;

  AuditLogProvider({
    this.entity,
    this.entityId,
    this.persistFilters = true,
    this.pageLoader,
  }) {
    _ownerScopeIdentity = _scopeIdentity;
    AuditLogStorage.sessionChanges.addListener(_onSessionChanged);
  }

  void _onSessionChanged() {
    if (_isOwnerScopeCurrent) return;
    _requestId++;
    _loading = false;
    _loadingMore = false;
    _clearResults();
    _error = 'تغيّرت الجلسة، يرجى إعادة فتح سجل العمليات';
    notifyListeners();
  }

  @override
  void dispose() {
    AuditLogStorage.sessionChanges.removeListener(_onSessionChanged);
    _disposed = true;
    _requestId++;
    super.dispose();
  }

  bool get isEntityMode => entity != null && entityId != null;

  AuditFilters _filters = const AuditFilters();
  String _search = '';
  List<AuditLogEntry> _logs = const [];
  AuditLogSummary _summary = AuditLogSummary.empty;
  bool _summaryAvailable = false;
  int _page = 0;
  int _total = 0;
  bool _hasMore = false;
  bool _loading = false;
  bool _loadingMore = false;
  bool _isOffline = false;
  bool _initialized = false;
  bool _disposed = false;
  String? _error;
  DateTime? _cachedAt;
  String? _dataScopeIdentity;
  late final String? _ownerScopeIdentity;
  int _requestId = 0;

  bool get _isOwnerScopeCurrent => _ownerScopeIdentity == _scopeIdentity;
  bool get isSessionCurrent => _isOwnerScopeCurrent;
  AuditFilters get filters =>
      _isOwnerScopeCurrent ? _filters : const AuditFilters();
  String get search => _isOwnerScopeCurrent ? _search : '';
  List<AuditLogEntry> get logs =>
      _isDataScopeCurrent ? _logs : const <AuditLogEntry>[];
  AuditLogSummary get summary =>
      _isDataScopeCurrent ? _summary : AuditLogSummary.empty;
  int get total => _isDataScopeCurrent ? _total : 0;
  bool get hasMore => _isDataScopeCurrent && _hasMore;
  bool get isLoading => _loading;
  bool get isLoadingMore => _loadingMore;
  bool get isOffline => _isDataScopeCurrent && _isOffline;
  bool get hasSummary => _isDataScopeCurrent && _summaryAvailable;
  bool get isInitialized => _initialized;
  String? get error => _error;
  DateTime? get cachedAt => _isDataScopeCurrent ? _cachedAt : null;

  bool get _isDataScopeCurrent {
    if (_isOwnerScopeCurrent &&
        (_dataScopeIdentity == null || _dataScopeIdentity == _scopeIdentity)) {
      return true;
    }
    _clearResults();
    _error = 'تغيّرت الجلسة، يرجى تحديث سجل العمليات';
    return false;
  }

  /// يحمّل الفلاتر المحفوظة ثم الصفحة الأولى
  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _removeLegacyCache();
    if (_disposed) return;
    if (persistFilters && !isEntityMode) {
      await _loadSavedFilters();
    }
    if (_disposed) return;
    await refresh();
  }

  Future<void> refresh() async {
    if (_disposed) return;
    final requestId = ++_requestId;
    if (!_isOwnerScopeCurrent) {
      _clearResults();
      _error = 'تغيّرت الجلسة، يرجى إعادة فتح سجل العمليات';
      _loading = false;
      _loadingMore = false;
      notifyListeners();
      return;
    }
    final requestScopeIdentity = _scopeIdentity;
    final requestCacheKey =
        isEntityMode ? null : _cacheKeyFor(requestScopeIdentity);
    _loading = true;
    _loadingMore = false;
    _error = null;
    _isOffline = false;
    notifyListeners();

    try {
      final page = isEntityMode ? await _fetchEntity() : await _fetchPage(1);
      if (requestId != _requestId) return;
      if (requestScopeIdentity != _scopeIdentity) {
        _clearResults();
        _error = 'تغيّرت الجلسة، يرجى تحديث سجل العمليات';
        return;
      }
      _logs = page.logs;
      _dataScopeIdentity = requestScopeIdentity;
      _page = isEntityMode ? 1 : page.page;
      _total = page.total;
      _hasMore = page.hasMore;
      _summary = page.summary;
      _summaryAvailable = page.summaryAvailable;
      _cachedAt = DateTime.now();
      _isOffline = false;
      if (!isEntityMode) {
        await _saveCache(
          page,
          cacheKey: requestCacheKey,
          scopeIdentity: requestScopeIdentity,
          filters: _filters,
          search: _search,
          loadedAt: _cachedAt!,
          requestId: requestId,
        );
      }
    } catch (error) {
      if (requestId != _requestId) return;
      if (_isAuthorizationFailure(error)) {
        _clearResults();
        _error = _messageOf(error);
        await _removeCache(requestCacheKey);
        return;
      }
      if (requestScopeIdentity != _scopeIdentity) {
        _clearResults();
        _error = 'تغيّرت الجلسة، يرجى تحديث سجل العمليات';
        return;
      }
      final cached = !isEntityMode && _isTransportFailure(error)
          ? await _loadCache(
              cacheKey: requestCacheKey,
              filters: _filters,
              search: _search,
            )
          : null;
      if (requestId != _requestId) return;
      if (requestScopeIdentity != _scopeIdentity) {
        _clearResults();
        _error = 'تغيّرت الجلسة، يرجى تحديث سجل العمليات';
        return;
      }
      if (cached != null) {
        _logs = cached.logs;
        _dataScopeIdentity = requestScopeIdentity;
        _total = cached.total;
        _summary = cached.summary;
        _summaryAvailable = cached.summaryAvailable;
        _cachedAt = cached.loadedAt;
        _isOffline = true;
        _hasMore = false;
        _error = null;
      } else {
        _clearResults();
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
    if (_disposed || !_isOwnerScopeCurrent ||
        isEntityMode || _loading || _loadingMore || !_hasMore || _isOffline) {
      return;
    }
    final requestId = _requestId;
    final requestCacheKey = _cacheKey;
    final requestScopeIdentity = _scopeIdentity;
    _loadingMore = true;
    notifyListeners();
    try {
      final page = await _fetchPage(_page + 1);
      if (requestId != _requestId ||
          requestCacheKey != _cacheKey ||
          requestScopeIdentity != _scopeIdentity) {
        return;
      }
      _logs = [..._logs, ...page.logs];
      _page = page.page;
      _total = page.total;
      _hasMore = page.hasMore;
      _error = null;
    } catch (error) {
      if (requestId != _requestId) return;
      if (_isAuthorizationFailure(error)) {
        _clearResults();
        _error = _messageOf(error);
        await _removeCache(requestCacheKey);
        return;
      }
      if (requestCacheKey != _cacheKey ||
          requestScopeIdentity != _scopeIdentity) {
        _clearResults();
        _error = 'تغيّرت الجلسة، يرجى تحديث سجل العمليات';
        return;
      }
      _error = _messageOf(error);
    } finally {
      if (requestId == _requestId) {
        _loadingMore = false;
        notifyListeners();
      }
    }
  }

  Future<void> applyFilters(AuditFilters filters) async {
    if (_disposed) return;
    if (!_isOwnerScopeCurrent) {
      await refresh();
      return;
    }
    _requestId++;
    _loading = false;
    _loadingMore = false;
    _filters = filters;
    notifyListeners();
    if (persistFilters && !isEntityMode) await _saveFilters();
    await refresh();
  }

  Future<void> setSearch(String value) async {
    if (_disposed) return;
    if (!_isOwnerScopeCurrent) {
      await refresh();
      return;
    }
    final normalized = value.trim();
    if (normalized == _search) return;
    _search = normalized;
    await refresh();
  }

  Future<void> toggleSensitiveOnly() async {
    await applyFilters(
        _filters.copyWith(sensitiveOnly: !_filters.sensitiveOnly));
  }

  Future<void> resetFilters() async {
    await applyFilters(const AuditFilters());
  }

  Future<AuditLogPage> _fetchPage(int page) async {
    final loader = pageLoader;
    if (loader != null) return loader(page);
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
  Future<({List<AuditLogEntry> logs, int total, bool truncated})>
      exportFiltered() async {
    if (!_isOwnerScopeCurrent) {
      throw const ApiException(
        code: 'SESSION_CHANGED',
        message: 'تغيّرت الجلسة، يرجى إعادة فتح سجل العمليات',
      );
    }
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
            .map(
                (row) => AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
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
            .map(
                (row) => AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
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
    final identity = _scopeIdentity;
    if (!_isOwnerScopeCurrent) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final key = identity == null ? null : '$_filtersKeyPrefix$identity';
      if (key == null) return;
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is Map && identity == _scopeIdentity && _isOwnerScopeCurrent) {
        _filters = AuditFilters.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (error) {
      debugPrint('Audit filter loading failed: $error');
    }
  }

  Future<void> _saveFilters() async {
    final identity = _scopeIdentity;
    final value = jsonEncode(_filters.toJson());
    if (identity == null || !_isOwnerScopeCurrent) return;
    try {
      await AuditLogStorage.synchronize(() async {
        final prefs = await SharedPreferences.getInstance();
        if (identity != _scopeIdentity) return;
        if (!await prefs.setString('$_filtersKeyPrefix$identity', value)) {
          throw StateError('تعذر حفظ فلاتر سجل التدقيق');
        }
      });
    } catch (error) {
      debugPrint('Audit filter storage failed: $error');
    }
  }

  Future<void> _removeLegacyCache() async {
    try {
      await AuditLogStorage.purgeSession(null);
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now();
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_cacheKeyPrefix)) continue;
        try {
          final raw = prefs.getString(key);
          if (raw == null) {
            await prefs.remove(key);
            continue;
          }
          final decoded = jsonDecode(raw);
          final payload = decoded is Map
              ? Map<String, dynamic>.from(decoded)
              : <String, dynamic>{};
          final loadedAt =
              DateTime.tryParse(payload['loaded_at']?.toString() ?? '');
          if (payload['schema_version'] != _cacheSchemaVersion ||
              loadedAt == null ||
              now.difference(loadedAt) > _cacheMaxAge ||
              loadedAt.isAfter(now.add(const Duration(minutes: 5)))) {
            await prefs.remove(key);
          }
        } catch (_) {
          await prefs.remove(key);
        }
      }
    } catch (error) {
      debugPrint('Audit cache cleanup failed: $error');
    }
  }

  Future<void> _saveCache(
    AuditLogPage page, {
    required String? cacheKey,
    required String? scopeIdentity,
    required AuditFilters filters,
    required String search,
    required DateTime loadedAt,
    required int requestId,
  }) async {
    if (cacheKey == null || scopeIdentity == null) return;
    try {
      await AuditLogStorage.synchronize(() async {
        final prefs = await SharedPreferences.getInstance();
        if (requestId != _requestId ||
            cacheKey != _cacheKey ||
            scopeIdentity != _scopeIdentity) {
          return;
        }
        final dateRange = filters.dateRange;
        final saved = await prefs.setString(
          cacheKey,
          jsonEncode({
            'schema_version': _cacheSchemaVersion,
            'scope_identity': scopeIdentity,
            'filters': filters.toJson(),
            'date_range': {'from': dateRange.from, 'to': dateRange.to},
            'search': search,
            'loaded_at': loadedAt.toIso8601String(),
            'total': page.total,
            'summary': page.summaryAvailable
                ? {
                    'today_count': page.summary.todayCount,
                    'today_failed': page.summary.todayFailed,
                    'top_users': const [],
                  }
                : null,
            'logs': page.logs.map(_cacheEntryJson).toList(),
          }),
        );
        if (!saved) throw StateError('تعذر حفظ سجل التدقيق المحلي');
      });
    } catch (error) {
      debugPrint('Audit cache storage failed: $error');
    }
  }

  Future<
      ({
        List<AuditLogEntry> logs,
        int total,
        AuditLogSummary summary,
        bool summaryAvailable,
        DateTime loadedAt,
      })?> _loadCache({
    required String? cacheKey,
    required AuditFilters filters,
    required String search,
  }) async {
    if (cacheKey == null) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(cacheKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final payload = Map<String, dynamic>.from(decoded);
      final loadedAt =
          DateTime.tryParse(payload['loaded_at']?.toString() ?? '');
      if (payload['schema_version'] != _cacheSchemaVersion ||
          payload['scope_identity'] != _scopeIdentity ||
          loadedAt == null ||
          DateTime.now().difference(loadedAt) > _cacheMaxAge ||
          loadedAt.isAfter(DateTime.now().add(const Duration(minutes: 5)))) {
        await prefs.remove(cacheKey);
        return null;
      }
      final savedFilters = payload['filters'];
      final savedDateRange = payload['date_range'];
      final currentDateRange = filters.dateRange;
      if (savedFilters is! Map ||
          jsonEncode(Map<String, dynamic>.from(savedFilters)) !=
              jsonEncode(filters.toJson()) ||
          savedDateRange is! Map ||
          jsonEncode(Map<String, dynamic>.from(savedDateRange)) !=
              jsonEncode(
                {'from': currentDateRange.from, 'to': currentDateRange.to},
              ) ||
          payload['search'] != search) {
        return null;
      }
      final rawLogs = payload['logs'];
      if (rawLogs is! List) return null;
      final rawSummary = payload['summary'];
      final total = payload['total'];
      if (total is! int || total < 0) {
        return null;
      }
      final validSummary = rawSummary is Map &&
          rawSummary['today_count'] is int &&
          (rawSummary['today_count'] as int) >= 0 &&
          rawSummary['today_failed'] is int &&
          (rawSummary['today_failed'] as int) >= 0;
      return (
        logs: rawLogs.map((row) {
          if (row is! Map) {
            throw const FormatException('سجل تدقيق محفوظ غير صالح');
          }
          return AuditLogEntry.fromJson(Map<String, dynamic>.from(row));
        }).toList(),
        total: total.toInt(),
        summary: AuditLogSummary.fromJson(
          validSummary ? Map<String, dynamic>.from(rawSummary) : null,
        ),
        summaryAvailable: validSummary,
        loadedAt: loadedAt,
      );
    } catch (_) {
      return null;
    }
  }

  String? get _cacheKey {
    return _cacheKeyFor(_scopeIdentity);
  }

  String? _cacheKeyFor(String? identity) =>
      identity == null ? null : '$_cacheKeyPrefix$identity';

  String? get _scopeIdentity {
    final api = ApiService();
    return AuditLogStorage.scopeIdentity(api.currentUser, api.token);
  }

  bool _isTransportFailure(Object error) =>
      error is ApiException && error.transportFailure;

  bool _isAuthorizationFailure(Object error) {
    if (error is! ApiException) return false;
    return const {
      'AUTH_REQUIRED',
      'SESSION_EXPIRED',
      'SESSION_REPLACED',
      'SESSION_REVOKED',
      'ACCOUNT_INACTIVE',
      'ROLE_NOT_ALLOWED',
      'FORBIDDEN',
      'ACCESS_DENIED',
      'PERMISSION_DENIED',
      'HTTP_401',
      'HTTP_403',
    }.contains(error.code.toUpperCase());
  }

  void _clearResults() {
    _logs = const [];
    _total = 0;
    _hasMore = false;
    _summary = AuditLogSummary.empty;
    _summaryAvailable = false;
    _cachedAt = null;
    _isOffline = false;
    _dataScopeIdentity = null;
  }

  Future<void> _removeCache(String? cacheKey) async {
    if (cacheKey == null) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(cacheKey);
    } catch (_) {
      // Cache removal is best-effort; authorization failures never display it.
    }
  }

  Map<String, dynamic> _cacheEntryJson(AuditLogEntry entry) {
    final json = entry.toJson();
    return {
      for (final field in const [
        'log_id',
        'timestamp',
        'timestamp_display',
        'role',
        'action',
        'module',
        'status',
        'is_sensitive',
      ])
        field: json[field],
    };
  }

  String _messageOf(Object error) {
    if (error is ApiException) return error.message;
    return 'تعذّر تحميل سجل العمليات';
  }
}
