import 'dart:async';
import 'dart:convert';

import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/audit_log_entry.dart';
import 'package:orca_order/providers/audit_log_provider.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

AuditLogPage _page(int page, {required bool hasMore}) => AuditLogPage(
      logs: [
        AuditLogEntry(
          logId: 'log-$page',
          timestamp: '2026-12-21T10:00:00Z',
          timestampDisplay: 'اليوم',
          userId: 'user-1',
          userName: 'المستخدم',
          role: 'admin',
          action: 'UPDATE',
          module: 'orders',
          entity: 'order',
          entityId: 'order-$page',
          entityLabel: 'طلب',
          description: 'تفاصيل حساسة',
          oldValue: 'قيمة قديمة',
          newValue: 'قيمة جديدة',
          status: 'success',
          notes: 'ملاحظة خاصة',
          appVersion: '1',
          isSensitive: true,
        ),
      ],
      page: page,
      total: 2,
      hasMore: hasMore,
      summary: const AuditLogSummary(
        todayCount: 9,
        todayFailed: 2,
        topUsers: [AuditTopUser(user: 'الأكثر نشاطًا', count: 4)],
      ),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FlutterSecureStoragePlatform originalStorage;

  setUp(() async {
    originalStorage = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance =
        TestFlutterSecureStoragePlatform({});
    SharedPreferences.setMockInitialValues({});
    await ApiService().setSession('audit-token', {
      'user_id': 'audit-user',
      'role': 'admin',
    });
  });

  tearDown(() async {
    await ApiService().setSession(null);
    FlutterSecureStoragePlatform.instance = originalStorage;
  });

  test('authorization failure clears loaded audit rows and is not offline',
      () async {
    var deny = false;
    final provider = AuditLogProvider(
      pageLoader: (page) async {
        if (deny) {
          throw const ApiException(
            code: 'HTTP_403',
            message: 'رفض الوصول',
          );
        }
        return _page(page, hasMore: true);
      },
    );
    addTearDown(provider.dispose);

    await provider.refresh();
    expect(provider.logs, hasLength(1));
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = prefs
        .getKeys()
        .singleWhere((key) => key.startsWith('audit_log_cache_v1_'));
    final cache = jsonDecode(prefs.getString(cacheKey)!) as Map;
    final cachedRow = (cache['logs'] as List).single as Map;
    expect(cache['schema_version'], 2);
    expect(cache['scope_identity'], isNot('audit-token'));
    expect(cachedRow.containsKey('old_value'), isFalse);
    expect(cachedRow.containsKey('new_value'), isFalse);
    expect(cachedRow.containsKey('notes'), isFalse);
    expect(cachedRow.containsKey('description'), isFalse);
    expect(cachedRow.containsKey('user_name'), isFalse);
    expect(cachedRow.containsKey('entity_id'), isFalse);

    deny = true;
    await provider.refresh();

    expect(provider.logs, isEmpty);
    expect(provider.isOffline, isFalse);
    expect(provider.error, 'رفض الوصول');
    expect(prefs.containsKey(cacheKey), isFalse);
  });

  test('session changes immediately hide loaded audit results', () async {
    final provider = AuditLogProvider(
      pageLoader: (page) async => _page(page, hasMore: false),
    );
    addTearDown(provider.dispose);

    await provider.refresh();
    expect(provider.logs, hasLength(1));

    await ApiService().setSession('other-token', {
      'user_id': 'other-user',
      'role': 'manager',
    });

    expect(provider.logs, isEmpty);
    expect(provider.error, contains('تغيّرت الجلسة'));
  });

  test('logout removes scoped cache and filters, including legacy keys',
      () async {
    final provider = AuditLogProvider(
      pageLoader: (page) async => _page(page, hasMore: false),
    );
    addTearDown(provider.dispose);
    await provider.applyFilters(const AuditFilters(sensitiveOnly: true));
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('audit_log_cache_v1', 'legacy');
    await prefs.setString('audit_log_filters_v1', 'legacy');
    expect(prefs.getKeys().where((key) => key.startsWith('audit_log_')),
        hasLength(4));

    await ApiService().setSession(null);
    expect(
      prefs.getKeys().where((key) => key.startsWith('audit_log_')),
      isEmpty,
    );
  });

  test('role change removes old scope; profile change retains it', () async {
    final provider = AuditLogProvider(
      pageLoader: (page) async => _page(page, hasMore: false),
    );
    addTearDown(provider.dispose);
    await provider.refresh();
    final prefs = await SharedPreferences.getInstance();
    final cacheKey = prefs
        .getKeys()
        .singleWhere((key) => key.startsWith('audit_log_cache_v1_'));
    await ApiService().setSession('audit-token', {
      'user_id': 'audit-user',
      'role': 'admin',
      'phone': '123',
    });
    expect(prefs.containsKey(cacheKey), isTrue);
    await ApiService().setSession('audit-token', {
      'user_id': 'audit-user',
      'role': 'accountant',
    });
    expect(prefs.containsKey(cacheKey), isFalse);
    expect(provider.logs, isEmpty);
  });

  test('an old provider cannot apply its filters to a different account',
      () async {
    var requests = 0;
    final provider = AuditLogProvider(
      pageLoader: (page) async {
        requests++;
        return _page(page, hasMore: false);
      },
    );
    addTearDown(provider.dispose);
    await provider.applyFilters(const AuditFilters(sensitiveOnly: true));
    await ApiService().setSession('other-token', {
      'user_id': 'other-user',
      'role': 'admin',
    });
    expect(provider.filters.sensitiveOnly, isFalse);
    await provider.refresh();
    expect(requests, 1);
    expect(provider.error, contains('تغيّرت الجلسة'));
  });

  test('offline cache preserves counts and timestamp, not top-user identity',
      () async {
    var offline = false;
    final provider = AuditLogProvider(
      pageLoader: (page) async {
        if (offline) {
          throw const ApiException(
            code: 'NETWORK_ERROR',
            message: 'أنت غير متصل',
            transportFailure: true,
          );
        }
        return _page(page, hasMore: false);
      },
    );
    addTearDown(provider.dispose);
    await provider.refresh();
    final cachedAt = provider.cachedAt;
    offline = true;
    await provider.refresh();
    expect(provider.isOffline, isTrue);
    expect(provider.hasSummary, isTrue);
    expect(provider.summary.todayCount, 9);
    expect(provider.summary.todayFailed, 2);
    expect(provider.summary.topUsers, isEmpty);
    expect(provider.cachedAt, cachedAt);
  });

  test('missing summary is not reported as zero online or offline', () async {
    var offline = false;
    final provider = AuditLogProvider(
      pageLoader: (_) async {
        if (offline) {
          throw const ApiException(
            code: 'NETWORK_ERROR',
            message: 'أنت غير متصل',
            transportFailure: true,
          );
        }
        return AuditLogPage.fromJson({
          'logs': <dynamic>[],
          'page': 1,
          'total': 0,
          'has_more': false,
        });
      },
    );
    addTearDown(provider.dispose);
    await provider.refresh();
    expect(provider.hasSummary, isFalse);
    offline = true;
    await provider.refresh();
    expect(provider.isOffline, isTrue);
    expect(provider.hasSummary, isFalse);
  });

  test('a response arriving after logout cannot recreate the old cache',
      () async {
    final pending = Completer<AuditLogPage>();
    final provider = AuditLogProvider(pageLoader: (_) => pending.future);
    addTearDown(provider.dispose);
    final refresh = provider.refresh();
    await ApiService().setSession(null);
    pending.complete(_page(1, hasMore: false));
    await refresh;
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys().where((key) => key.startsWith('audit_log_cache')),
        isEmpty);
    expect(provider.logs, isEmpty);
  });

  test('an old response cannot be cached under newly selected filters',
      () async {
    final oldPage = Completer<AuditLogPage>();
    var calls = 0;
    final provider = AuditLogProvider(
      pageLoader: (_) {
        calls++;
        return calls == 1
            ? oldPage.future
            : Future.value(_page(2, hasMore: false));
      },
    );
    addTearDown(provider.dispose);
    final previous = provider.refresh();
    await provider.applyFilters(const AuditFilters(sensitiveOnly: true));
    oldPage.complete(_page(1, hasMore: false));
    await previous;
    expect(provider.logs.single.logId, 'log-2');
    final prefs = await SharedPreferences.getInstance();
    final key = prefs
        .getKeys()
        .singleWhere((key) => key.startsWith('audit_log_cache_v1_'));
    final cached = jsonDecode(prefs.getString(key)!) as Map;
    expect(cached['filters']['sensitive_only'], isTrue);
    expect((cached['logs'] as List).single['log_id'], 'log-2');
  });

  test('reset restores and persists default filters', () async {
    final provider = AuditLogProvider(
      pageLoader: (page) async => _page(page, hasMore: false),
    );
    addTearDown(provider.dispose);
    await provider.applyFilters(const AuditFilters(sensitiveOnly: true));
    await provider.resetFilters();
    final prefs = await SharedPreferences.getInstance();
    final key = prefs
        .getKeys()
        .singleWhere((key) => key.startsWith('audit_log_filters_v1_'));
    expect(provider.filters.sensitiveOnly, isFalse);
    expect(jsonDecode(prefs.getString(key)!)['sensitive_only'], isFalse);
  });

  test('offline cache is not shown for different search filters', () async {
    var failTransport = false;
    final provider = AuditLogProvider(
      pageLoader: (page) async {
        if (failTransport) {
          throw const ApiException(
            code: 'NETWORK_ERROR',
            message: 'أنت غير متصل',
            transportFailure: true,
          );
        }
        return _page(page, hasMore: false);
      },
    );
    addTearDown(provider.dispose);

    await provider.refresh();
    expect(provider.logs, hasLength(1));

    failTransport = true;
    await provider.setSearch('different query');

    expect(provider.logs, isEmpty);
    expect(provider.isOffline, isFalse);
    expect(provider.error, 'أنت غير متصل');
  });

  test('failed next page keeps current rows and can be retried', () async {
    var failNextPage = true;
    final provider = AuditLogProvider(
      pageLoader: (page) async {
        if (page == 2 && failNextPage) {
          throw const ApiException(
            code: 'HTTP_500',
            message: 'تعذر تحميل الصفحة',
          );
        }
        return _page(page, hasMore: page == 1);
      },
    );
    addTearDown(provider.dispose);

    await provider.refresh();
    await provider.loadMore();
    expect(provider.logs, hasLength(1));
    expect(provider.hasMore, isTrue);
    expect(provider.error, 'تعذر تحميل الصفحة');

    failNextPage = false;
    await provider.loadMore();
    expect(provider.logs, hasLength(2));
    expect(provider.error, isNull);
  });
}
