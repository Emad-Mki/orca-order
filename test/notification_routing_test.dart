import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/notification_model.dart';
import 'package:orca_order/services/deep_link_service.dart';
import 'package:orca_order/services/fcm_service.dart';
import 'package:orca_order/services/local_notification_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('Android denied status is prompted once when not yet requested', () {
    expect(
      FcmService.shouldRequestPermission(
        status: AuthorizationStatus.denied,
        prompted: false,
        isAndroid: true,
      ),
      isTrue,
    );
    expect(
      FcmService.shouldRequestPermission(
        status: AuthorizationStatus.denied,
        prompted: true,
        isAndroid: true,
      ),
      isFalse,
    );
    expect(
      FcmService.shouldRequestPermission(
        status: AuthorizationStatus.denied,
        prompted: false,
        isAndroid: false,
      ),
      isFalse,
    );
  });

  test('empty entity ids do not turn a general notice into an order', () {
    final notification = NotificationModel.fromJson({
      'order_id': '',
      'invoice_id': '',
      'product_id': '',
      'screenRoute': '/notifications',
    });
    expect(notification.orderId, isNull);
    expect(notification.invoiceId, isNull);
    expect(notification.productId, isNull);
    expect(notification.deepLink, '/notifications');
  });

  test('role and recipient are checked against the active session', () {
    final notification = NotificationModel.fromJson({
      'target_role': 'customer',
      'target_user_id': 'customer-1',
    });
    expect(
      DeepLinkService.canOpenForSession(
        notification,
        {'role': 'زبون', 'user_id': 'customer-1'},
      ),
      isTrue,
    );
    expect(
      DeepLinkService.canOpenForSession(
        notification,
        {'role': 'customer', 'user_id': 'customer-2'},
      ),
      isFalse,
    );
    expect(
      DeepLinkService.canOpenForSession(
        notification,
        {'role': 'admin', 'user_id': 'customer-1'},
      ),
      isFalse,
    );
    expect(
      DeepLinkService.canOpenForSession(
        NotificationModel.fromJson({}),
        {'role': 'unrecognized', 'user_id': 'customer-1'},
      ),
      isFalse,
    );
  });

  test('foreground FCM content is hidden from another account', () {
    expect(
      FcmService.foregroundNotificationContent(
        session: {'role': 'customer', 'user_id': 'customer-b'},
        data: {
          'target_role': 'customer',
          'target_user_id': 'customer-a',
        },
        title: 'معلومات حساسة',
        body: 'تفاصيل تخص الحساب أ',
      ),
      isNull,
    );
    expect(
      FcmService.foregroundNotificationContent(
        session: {'role': 'customer', 'user_id': 'customer-b'},
        data: {'target_role': 'warehouse', 'target_user_id': 'customer-b'},
        title: 'معلومات حساسة',
        body: 'تفاصيل',
      ),
      isNull,
    );
  });

  test('untargeted foreground messages use generic non-sensitive content', () {
    expect(
      FcmService.foregroundNotificationContent(
        session: {'role': 'customer', 'user_id': 'customer-b'},
        data: {'order_id': 'order-a'},
        title: 'اسم العميل والمبلغ',
        body: 'تفاصيل الطلب الحساسة',
      ),
      {
        'title': 'إشعار جديد',
        'body': 'لديك إشعار جديد في Orca Order.',
      },
    );
    expect(
      FcmService.foregroundNotificationContent(
        session: null,
        data: const {},
      ),
      isNull,
    );
  });

  test('registration deduplication distinguishes session and target', () {
    String key({
      int generation = 1,
      String type = 'fid',
      String user = 'user-a',
    }) =>
        FcmService.registrationDeduplicationKey(
          environment: 'firebase-app',
          userId: user,
          sessionGeneration: generation,
          targetType: type,
          installationId: 'installation',
          force: false,
        );

    expect(key(), isNot(key(generation: 2)));
    expect(key(), isNot(key(type: 'token')));
    expect(key(), isNot(key(user: 'user-b')));
    expect(
      key(),
      isNot(
        FcmService.registrationDeduplicationKey(
          environment: 'other-firebase-app',
          userId: 'user-a',
          sessionGeneration: 1,
          targetType: 'fid',
          installationId: 'installation',
          force: false,
        ),
      ),
    );
    expect(
      key(),
      isNot(
        FcmService.registrationDeduplicationKey(
          environment: 'firebase-app',
          userId: 'user-a',
          sessionGeneration: 1,
          targetType: 'fid',
          installationId: 'installation',
          force: true,
        ),
      ),
    );
  });

  test('logout clears notification routes queued for the previous account',
      () async {
    DeepLinkService.navigationReady = false;
    await DeepLinkService.openNotification({
      'notification_id': 'old-account-notice',
      'title': 'Old account',
      'screenRoute': '/notifications',
    });
    expect(DeepLinkService.hasPendingNotification, isTrue);
    DeepLinkService.clearSession();
    expect(DeepLinkService.hasPendingNotification, isFalse);
    expect(DeepLinkService.navigationReady, isFalse);
  });

  test('invalid local notification payloads are ignored safely', () {
    expect(
      LocalNotificationService.decodePayload('{"screenRoute":"/orders"}'),
      {'screenRoute': '/orders'},
    );
    expect(LocalNotificationService.decodePayload('{invalid json'), isNull);
    expect(LocalNotificationService.decodePayload('["not", "an", "object"]'),
        isNull);
  });
}
