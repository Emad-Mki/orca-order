import 'dart:convert';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:orca_order/services/sham_cash_service.dart';
import 'package:orca_order/screens/system_settings_screen.dart';
import 'package:orca_order/screens/sham_cash_settings_screen.dart';
import 'package:orca_order/widgets/sham_cash_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FailingShamCashWrites extends TestFlutterSecureStoragePlatform {
  _FailingShamCashWrites(super.data);

  @override
  Future<void> write({
    required String key,
    required String value,
    required Map<String, String> options,
  }) async {
    if (key.startsWith('sham_cash_')) throw StateError('storage unavailable');
    await super.write(key: key, value: value, options: options);
  }
}

class _FailingShamCashDeletes extends TestFlutterSecureStoragePlatform {
  _FailingShamCashDeletes(super.data);

  @override
  Future<void> delete({
    required String key,
    required Map<String, String> options,
  }) async {
    if (key.startsWith('sham_cash_')) throw StateError('storage unavailable');
    await super.delete(key: key, options: options);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const identifier = 'abcd1234567890123456789012345678';
  late FlutterSecureStoragePlatform original;
  late TestFlutterSecureStoragePlatform storage;

  setUp(() {
    original = FlutterSecureStoragePlatform.instance;
    storage = TestFlutterSecureStoragePlatform({});
    FlutterSecureStoragePlatform.instance = storage;
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await ApiService().setSession(null);
    FlutterSecureStoragePlatform.instance = original;
  });

  test('cache is session-scoped and removed on logout', () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    final key = ShamCashService.cacheKey('test-token');
    storage.data[key] =
        jsonEncode({'identifier': identifier, 'account_name': 'Account'});
    expect((await ShamCashService.readCache())?['identifier'], identifier);
    expect(ShamCashService.cacheKey('another-token'), isNot(key));
    await ApiService().setSession(null);
    expect(storage.data.containsKey(key), isFalse);
    expect(await ShamCashService.readCache(), isNull);
  });

  test('any signed-in role can view the Sham Cash account', () async {
    await ApiService().setSession('test-token', {
      'user_id': 'test-user',
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    final key = ShamCashService.cacheKey('test-token');
    storage.data[key] =
        jsonEncode({'identifier': identifier, 'account_name': 'Account'});
    await ApiService().setSession('test-token', {
      'user_id': 'test-user',
      'role': 'unknown',
      'customer_id': 'test-customer',
    });
    expect(ShamCashService.canView, isTrue);
    expect(storage.data.containsKey(key), isFalse);
  });

  test('refresh downloads images only when the image version changes',
      () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    var version = 'image-1';
    var imageRequests = 0;
    Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
      if (body['action'] == 'sham_cash_image') {
        imageRequests++;
        return {'image_version': version, 'image_base64': 'AQID'};
      }
      return {
        'available': true,
        'settings': {
          'identifier': identifier,
          'account_name': 'Test account',
          'image_version': version,
        },
      };
    }

    await ShamCashService.refresh(send: send);
    await ShamCashService.refresh(send: send);
    expect(imageRequests, 1);
    expect((await ShamCashService.readCache())?['image_base64'], 'AQID');
    version = 'image-2';
    await ShamCashService.refresh(send: send);
    expect(imageRequests, 2);
    expect((await ShamCashService.readCache())?['image_version'], 'image-2');
  });

  test('corrupt local cache is removed and does not block server refresh',
      () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });

    final key = ShamCashService.cacheKey('test-token');
    storage.data[key] = '{not-json';
    var requests = 0;

    final settings = await ShamCashService.refresh(send: (body) async {
      requests++;
      expect(body['action'], 'sham_cash_get');
      return {
        'available': true,
        'settings': {
          'identifier': identifier,
          'account_name': 'Recovered',
          'image_version': '',
        },
      };
    });

    expect(requests, 1);
    expect(settings?['account_name'], 'Recovered');
    expect(storage.data.containsKey(key), isTrue);
    expect((await ShamCashService.readCache())?['account_name'], 'Recovered');
    storage.data[key] = jsonEncode({'identifier': 'invalid'});
    expect(await ShamCashService.readCache(), isNull);
    expect(storage.data.containsKey(key), isFalse);
  });

  test('returns fresh settings when writing the cache fails', () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    FlutterSecureStoragePlatform.instance =
        _FailingShamCashWrites(storage.data);
    final settings = await ShamCashService.refresh(
        send: (_) async => {
              'available': true,
              'settings': {
                'identifier': identifier,
                'account_name': 'Fresh',
                'image_version': '',
              },
            });
    expect(settings?['account_name'], 'Fresh');
    expect(settings?['_verified_at'], isNotNull);
  });

  test('server denial removes previously cached data', () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    storage.data[ShamCashService.cacheKey('test-token')] =
        jsonEncode({'identifier': identifier, 'account_name': 'Account'});
    await expectLater(
      ShamCashService.refresh(
          send: (_) async => throw const ApiException(
                code: 'SHAM_CASH_FORBIDDEN',
                message: 'not authorized',
              )),
      throwsA(isA<ApiException>()),
    );
    expect(await ShamCashService.readCache(), isNull);
  });

  test('image failure preserves account information and retries later',
      () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    var imageRequests = 0;
    Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
      if (body['action'] == 'sham_cash_image') {
        imageRequests++;
        if (imageRequests == 1) {
          throw const ApiException(
            code: 'SHAM_CASH_IMAGE_ERROR',
            message: 'image unavailable',
          );
        }
        return {'image_version': 'one', 'image_base64': 'AQID'};
      }
      return {
        'available': true,
        'settings': {
          'identifier': identifier,
          'account_name': 'Test account',
          'image_version': 'one',
        },
      };
    }

    final first = await ShamCashService.refresh(send: send);
    expect(first?['identifier'], identifier);
    expect(first?['image_base64'], isNull);
    expect(first?['_image_status'], 'unavailable');
    expect(DateTime.tryParse(first?['_verified_at'] as String), isNotNull);
    final second = await ShamCashService.refresh(send: send);
    expect(second?['image_base64'], 'AQID');
    expect(imageRequests, 2);
  });

  test('mismatched image version remains explicitly unavailable', () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });

    var metadataRequests = 0;
    final result = await ShamCashService.refresh(send: (body) async {
      if (body['action'] == 'sham_cash_get') {
        metadataRequests++;
        return {
          'available': true,
          'settings': {
            'identifier': identifier,
            'account_name': 'Account',
            'image_version': 'one',
            'image_base64': 'unexpected',
          },
        };
      }
      return {'image_version': 'different', 'image_base64': 'AQID'};
    });
    expect(metadataRequests, 2);
    expect(result?['image_base64'], isNull);
    expect(result?['_image_status'], 'unavailable');
  });

  test('does not reuse a cached QR when the server removed the image',
      () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    storage.data[ShamCashService.cacheKey('test-token')] = jsonEncode({
      'identifier': identifier,
      'account_name': 'Account',
      'image_version': 'one',
      'image_base64': 'AQID',
    });
    final result = await ShamCashService.refresh(send: (body) async {
      expect(body['action'], 'sham_cash_get');
      return {
        'available': true,
        'settings': {
          'identifier': identifier,
          'account_name': 'Account',
          'image_version': 'one',
          'has_image': false,
        },
      };
    });
    expect(result?['image_base64'], isNull);
    expect(result?['_image_status'], 'unavailable');
  });

  test('validates QR image dimensions and aspect ratio', () {
    expect(shamCashImageDimensionsError(256, 256), isNull);
    expect(shamCashImageDimensionsError(1600, 1440), isNull);
    expect(shamCashImageDimensionsError(1601, 1600), isNotNull);
    expect(shamCashImageDimensionsError(255, 255), isNotNull);
    expect(shamCashImageDimensionsError(1600, 1439), isNotNull);
  });

  test('refresh retries metadata when the image changed concurrently',
      () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    var reads = 0;
    Future<Map<String, dynamic>> send(Map<String, dynamic> body) async {
      if (body['action'] == 'sham_cash_get') {
        reads++;
        return {
          'available': true,
          'settings': {
            'identifier': identifier,
            'account_name': 'Test account',
            'image_version': reads == 1 ? 'old' : 'new',
          },
        };
      }
      if (body['image_version'] == 'old') {
        throw const ApiException(
          code: 'SHAM_CASH_IMAGE_UNAVAILABLE',
          message: 'changed',
        );
      }
      return {'image_version': 'new', 'image_base64': 'AQID'};
    }

    final result = await ShamCashService.refresh(send: send);
    expect(result?['image_version'], 'new');
    expect(result?['image_base64'], 'AQID');
    expect(reads, 2);
  });

  test('in-flight refresh cannot restore cache after role loss', () async {
    await ApiService().setSession('test-token', {
      'user_id': 'test-user',
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    final response = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    final request = ShamCashService.refresh(send: (_) {
      started.complete();
      return response.future;
    });
    await started.future;
    await ApiService().setSession('test-token', {
      'user_id': 'test-user',
      'role': 'unknown',
      'customer_id': 'test-customer',
    });
    response.complete({
      'available': true,
      'settings': {'identifier': identifier, 'image_version': ''},
    });
    expect(await request, isNull);
    expect(storage.data.containsKey(ShamCashService.cacheKey('test-token')),
        isFalse);
  });

  testWidgets('identifier is grouped visually but copied unchanged',
      (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null));
    tester.view.physicalSize = const Size(320, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: const Directionality(
            textDirection: TextDirection.rtl,
            child: ShamCashSheet(settings: {
              'account_name': 'حساب تجريبي',
              'identifier': identifier,
            }),
          ),
        ),
      ),
    ));
    expect(
        find.text('abcd 1234 5678 9012 3456 7890 1234 5678'), findsOneWidget);
    expect(find.text('الصورة غير متاحة'), findsOneWidget);
    await tester.ensureVisible(find.text('نسخ المعرّف'));
    await tester.tap(find.text('نسخ المعرّف'));
    await tester.pump();
    expect(copied, identifier);
    expect(find.text('تم نسخ المعرّف'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('keeps cached payment details visible with offline warning',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'role': 'customer',
          'customer_id': 'test-customer',
        }));
    final settings = {
      'identifier': identifier,
      'account_name': 'Cached account',
      '_verified_at': '2026-12-25T10:00:00Z',
    };
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShamCashEntry(
          menu: true,
          cacheLoader: () async => settings,
          refreshLoader: () async => throw const ApiException(
            code: 'NETWORK_ERROR',
            message: 'offline',
            transportFailure: true,
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شام كاش').first);
    await tester.pumpAndSettle();
    expect(find.text('Cached account'), findsOneWidget);
    expect(find.textContaining('قد تكون قديمة'), findsOneWidget);
    expect(find.textContaining('2026-12-25T10:00:00Z'), findsOneWidget);
    expect(find.textContaining('تعذر الاتصال'), findsOneWidget);
    expect(find.text('الصورة غير متاحة'), findsOneWidget);
    expect(find.textContaining('غير مرتبطة بطلب أو مبلغ'), findsOneWidget);
  });

  testWidgets(
      'distinguishes disabled, denied and server failure without hiding entry',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'role': 'customer',
          'customer_id': 'test-customer',
        }));
    Future<void> check(
      Future<Map<String, dynamic>?> Function() refresh,
      String message,
    ) async {
      await tester.pumpWidget(MaterialApp(
        key: UniqueKey(),
        home: Scaffold(
          body: ShamCashEntry(
            menu: true,
            cacheLoader: () async => null,
            refreshLoader: refresh,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text(message), findsOneWidget);
      await tester.tap(find.text('شام كاش'));
      await tester.pumpAndSettle();
      expect(find.text(message), findsWidgets);
    }

    await check(() async => null, 'خدمة شام كاش معطّلة حاليًا');
    await check(
      () async => throw const ApiException(
        code: 'SHAM_CASH_FORBIDDEN',
        message: 'denied',
      ),
      'ليست لديك صلاحية عرض شام كاش',
    );
    await check(
      () async => throw const ApiException(
        code: 'SERVER_ERROR',
        message: 'error',
      ),
      'تعذر تحميل شام كاش من الخادم: error',
    );
  });

  testWidgets('older load cannot replace a newer Sham Cash result',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'role': 'customer',
          'customer_id': 'test-customer',
        }));
    final first = Completer<Map<String, dynamic>?>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShamCashEntry(
          menu: true,
          cacheLoader: () async => null,
          refreshLoader: () {
            calls++;
            return calls == 1
                ? first.future
                : Future.value({
                    'identifier': identifier,
                    'account_name': 'Newest',
                    '_verified_at': 'now',
                  });
          },
        ),
      ),
    ));
    await tester.pump();
    ShamCashService.changes.value++;
    await tester.pumpAndSettle();
    first.complete({
      'identifier': identifier,
      'account_name': 'Outdated',
      '_verified_at': 'old',
    });
    await tester.pumpAndSettle();
    await tester.tap(find.text('شام كاش').first);
    await tester.pumpAndSettle();
    expect(find.text('Newest'), findsOneWidget);
    expect(find.text('Outdated'), findsNothing);
  });

  testWidgets('clears previously displayed data when authorization is denied',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'role': 'customer',
          'customer_id': 'test-customer',
        }));
    final pending = Completer<Map<String, dynamic>?>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShamCashEntry(
          menu: true,
          cacheLoader: () async => {
            'identifier': identifier,
            'account_name': 'Cached account',
          },
          refreshLoader: () {
            calls++;
            return calls == 1
                ? pending.future
                : Future.error(const ApiException(
                    code: 'SHAM_CASH_FORBIDDEN', message: 'denied'));
          },
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text('شام كاش'));
    await tester.pumpAndSettle();
    expect(find.text('ليست لديك صلاحية عرض شام كاش'), findsWidgets);
    expect(find.text('Cached account'), findsNothing);
    pending.complete({
      'identifier': identifier,
      'account_name': 'Old result',
    });
    await tester.pumpAndSettle();
    expect(find.text('Old result'), findsNothing);
  });

  testWidgets('removes payment details when the originating widget is removed',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'role': 'customer',
          'customer_id': 'test-customer',
        }));
    var visible = true;
    late StateSetter update;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(builder: (context, setState) {
          update = setState;
          return visible
              ? ShamCashEntry(
                  menu: true,
                  cacheLoader: () async => null,
                  refreshLoader: () async => {
                    'identifier': identifier,
                    'account_name': 'Account to hide',
                  },
                )
              : const SizedBox();
        }),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شام كاش'));
    await tester.pumpAndSettle();
    expect(find.text('Account to hide'), findsOneWidget);
    update(() => visible = false);
    await tester.pumpAndSettle();
    expect(find.text('Account to hide'), findsNothing);
    expect(find.text('صفحة شام كاش مغلقة'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'hides old account on session change even if cache deletion fails',
      (tester) async {
    await tester.runAsync(() => ApiService().setSession('test-token', {
          'user_id': 'first',
          'role': 'customer',
        }));
    final pending = Completer<Map<String, dynamic>?>();
    var requests = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ShamCashEntry(
          menu: true,
          cacheLoader: () async => {
            'identifier': identifier,
            'account_name': 'Old account',
          },
          refreshLoader: () {
            requests++;
            return requests <= 2
                ? Future.value({
                    'identifier': identifier,
                    'account_name': 'Old account',
                  })
                : pending.future;
          },
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('شام كاش'));
    await tester.pumpAndSettle();
    expect(find.text('Old account'), findsOneWidget);
    FlutterSecureStoragePlatform.instance =
        _FailingShamCashDeletes(storage.data);
    await tester.runAsync(() async {
      await expectLater(
        ApiService().setSession('test-token', {
          'user_id': 'second',
          'role': 'customer',
        }),
        throwsA(isA<ApiException>()),
      );
    });
    await tester.pump();
    expect(find.text('Old account'), findsNothing);
    pending.complete(null);
    await tester.pumpAndSettle();
    FlutterSecureStoragePlatform.instance = storage;
  });

  testWidgets('system settings shows configuration only to the general admin',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: SystemSettingsScreen(session: {'role': 'admin'}),
    ));
    expect(find.text('شام كاش'), findsOneWidget);
    await tester.pumpWidget(const MaterialApp(
      home: SystemSettingsScreen(session: {'role': 'manager'}),
    ));
    expect(find.text('شام كاش'), findsNothing);
  });
}
