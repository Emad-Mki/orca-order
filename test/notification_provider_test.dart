import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/notification_model.dart';
import 'package:orca_order/providers/notification_provider.dart';
import 'package:orca_order/repositories/notification_repository.dart';
import 'package:orca_order/services/notification_read_events.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('the first load requests the complete notification list', () async {
    final repository = _PendingNotifications();
    final provider = NotificationProvider(repository);

    final request = provider.load();
    await Future<void>.delayed(Duration.zero);

    expect(repository.requests.single.forceRefresh, isTrue);
    repository.requests.single.completer.complete([]);
    await request;
    provider.dispose();
  });

  test('a full refresh requested during incremental load runs afterward',
      () async {
    final repository = _PendingNotifications();
    final provider = NotificationProvider(repository);

    final initialRequest = provider.load();
    await Future<void>.delayed(Duration.zero);
    repository.requests[0].completer.complete([]);
    await initialRequest;

    final incrementalRequest = provider.load();
    await Future<void>.delayed(Duration.zero);
    expect(repository.requests[1].forceRefresh, isFalse);

    await provider.load(forceRefresh: true);
    repository.requests[1].completer.complete([]);
    await incrementalRequest;

    expect(repository.requests, hasLength(3));
    expect(repository.requests[2].forceRefresh, isTrue);
    repository.requests[2].completer.complete([]);
    await Future<void>.delayed(Duration.zero);
    provider.dispose();
  });

  test('deep-link read events update the provider unread count', () async {
    final repository = _ImmediateNotifications([
      NotificationModel.fromJson({
        'notification_id': 'notice-1',
        'is_read': false,
      }),
    ]);
    final provider = NotificationProvider(repository);

    await provider.load();
    expect(provider.unreadCount, 1);

    NotificationReadEvents.publish(
      notificationId: 'notice-1',
      userId: '',
    );

    expect(provider.unreadCount, 0);
    expect(provider.notifications.single.isRead, isTrue);
    provider.dispose();
  });

  test('server unread count includes notifications outside the loaded page',
      () async {
    final provider = NotificationProvider(
      _ServerCountNotifications(6),
    );

    await provider.load();

    expect(provider.notifications, isEmpty);
    expect(provider.unreadCount, 6);
    expect(provider.lastUnreadSyncAt, isNotNull);
    provider.dispose();
  });
}

class _PendingNotifications extends NotificationRepository {
  final requests =
      <({bool forceRefresh, Completer<List<NotificationModel>> completer})>[];

  @override
  Future<List<NotificationModel>> getNotifications({
    bool forceRefresh = false,
  }) {
    final completer = Completer<List<NotificationModel>>();
    requests.add((forceRefresh: forceRefresh, completer: completer));
    return completer.future;
  }

  @override
  Future<NotificationUnreadSummary> getUnreadCount() async =>
      NotificationUnreadSummary(count: 0, syncedAt: DateTime.now());
}

class _ImmediateNotifications extends NotificationRepository {
  _ImmediateNotifications(this.notifications);

  final List<NotificationModel> notifications;

  @override
  Future<List<NotificationModel>> getNotifications({
    bool forceRefresh = false,
  }) async =>
      notifications;

  @override
  Future<NotificationUnreadSummary> getUnreadCount() async =>
      NotificationUnreadSummary(
        count: notifications.where((item) => !item.isRead).length,
        syncedAt: DateTime.now(),
      );
}

class _ServerCountNotifications extends NotificationRepository {
  _ServerCountNotifications(this.count);

  final int count;

  @override
  Future<List<NotificationModel>> getNotifications({
    bool forceRefresh = false,
  }) async =>
      [];

  @override
  Future<NotificationUnreadSummary> getUnreadCount() async =>
      NotificationUnreadSummary(count: count, syncedAt: DateTime.now());
}
