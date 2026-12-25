import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/audit_log_entry.dart';
import 'package:orca_order/providers/audit_log_provider.dart';
import 'package:orca_order/screens/audit_log_screen.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late FlutterSecureStoragePlatform originalStorage;
  late AuditLogProvider auditProvider;
  late bool offline;
  late bool summaryMissing;

  setUp(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      (_) async => null,
    );
    originalStorage = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance =
        TestFlutterSecureStoragePlatform({});
    SharedPreferences.setMockInitialValues({});
    await ApiService().setSession('token', {
      'user_id': 'account',
      'role': 'admin',
    });
    offline = false;
    summaryMissing = false;
    auditProvider = AuditLogProvider(
      pageLoader: (_) async {
        if (offline) {
          throw const ApiException(
            code: 'NETWORK_ERROR',
            message: 'أنت غير متصل',
            transportFailure: true,
          );
        }
        if (summaryMissing) {
          return AuditLogPage.fromJson({
            'logs': <dynamic>[],
            'page': 1,
            'total': 0,
            'has_more': false,
          });
        }
        return const AuditLogPage(
          logs: [],
          page: 1,
          total: 0,
          hasMore: false,
          summary: AuditLogSummary(
            todayCount: 9,
            todayFailed: 2,
            topUsers: [AuditTopUser(user: 'الأكثر نشاطًا', count: 4)],
          ),
        );
      },
    );
    await auditProvider.refresh();
  });

  tearDown(() async {
    auditProvider.dispose();
    await ApiService().setSession(null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
      null,
    );
    FlutterSecureStoragePlatform.instance = originalStorage;
  });

  testWidgets('offline summary is labeled and unavailable top user is clear',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuditLogScreen(
        session: const {'role': 'admin'},
        provider: auditProvider,
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('الأكثر نشاطًا'), findsOneWidget);

    offline = true;
    await tester.runAsync(auditProvider.refresh);
    await tester.pumpAndSettle();
    expect(find.textContaining('ملخص محفوظ وقت آخر تحديث'), findsOneWidget);
    expect(find.text('9'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('غير متاح'), findsOneWidget);
    expect(find.text('الأكثر نشاطًا'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('integrity check uses the explicit admin permission',
      (tester) async {
    Future<void> showRole(String role) async {
      await tester.pumpWidget(MaterialApp(
        key: ValueKey(role),
        home: AuditLogScreen(
          session: {'role': role},
          provider: auditProvider,
        ),
      ));
      await tester.pumpAndSettle();
    }

    await showRole('المدير العام');
    expect(find.byTooltip('فحص سلامة السجل'), findsOneWidget);
    await showRole('accountant');
    expect(find.byTooltip('فحص سلامة السجل'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('missing offline summary is not described as saved',
      (tester) async {
    summaryMissing = true;
    await tester.runAsync(() async {
      await auditProvider.refresh();
      offline = true;
      await auditProvider.refresh();
    });
    await tester.pumpWidget(MaterialApp(
      home: AuditLogScreen(
        session: const {'role': 'admin'},
        provider: auditProvider,
      ),
    ));
    await tester.pump();
    expect(find.text('الملخص غير متاح في النسخة المحفوظة'), findsOneWidget);
    expect(find.text('غير متاح'), findsNWidgets(3));
    expect(find.textContaining('ملخص محفوظ وقت آخر تحديث'), findsNothing);
  });

  testWidgets('account switch immediately hides the old audit screen',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuditLogScreen(
        session: const {'role': 'admin'},
        provider: auditProvider,
      ),
    ));
    await tester.pump();
    expect(find.text('9'), findsOneWidget);
    await tester.runAsync(() => ApiService().setSession('new-token', {
          'user_id': 'another-account',
          'role': 'accountant',
        }));
    await tester.pump();
    expect(find.text('9'), findsNothing);
    expect(find.text('تغيّرت الجلسة، يرجى إعادة فتح سجل العمليات'),
        findsOneWidget);
    expect(find.byTooltip('فحص سلامة السجل'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
