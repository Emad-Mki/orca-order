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
import 'package:orca_order/widgets/sham_cash_entry.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    storage.data[key] = jsonEncode({'identifier': identifier});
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
    storage.data[key] = jsonEncode({'identifier': identifier});
    await ApiService().setSession('test-token', {
      'user_id': 'test-user',
      'role': 'unknown',
      'customer_id': 'test-customer',
    });
    expect(ShamCashService.canView, isTrue);
    expect(storage.data.containsKey(key), isTrue);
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

  test('server denial removes previously cached data', () async {
    await ApiService().setSession('test-token', {
      'role': 'customer',
      'customer_id': 'test-customer',
    });
    storage.data[ShamCashService.cacheKey('test-token')] =
        jsonEncode({'identifier': identifier});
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
    final second = await ShamCashService.refresh(send: send);
    expect(second?['image_base64'], 'AQID');
    expect(imageRequests, 2);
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
    expect(find.text('تعذر تحميل صورة QR'), findsOneWidget);
    await tester.ensureVisible(find.text('نسخ المعرّف'));
    await tester.tap(find.text('نسخ المعرّف'));
    await tester.pump();
    expect(copied, identifier);
    expect(find.text('تم نسخ المعرّف'), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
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
