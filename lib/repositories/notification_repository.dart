import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/notification_model.dart';
import '../services/api_service.dart';

class NotificationUnreadSummary {
  const NotificationUnreadSummary({
    required this.count,
    required this.syncedAt,
  });

  final int count;
  final DateTime syncedAt;
}

class NotificationRepository {
  static const _notificationPageSize = 100;

  final ApiService _apiService;

  NotificationRepository({ApiService? apiService})
      : _apiService = apiService ?? ApiService();

  Future<List<NotificationModel>> getNotifications(
      {bool forceRefresh = false}) async {
    final preferences = await SharedPreferences.getInstance();
    final userId = _apiService.currentUser?['user_id']?.toString() ?? 'unknown';
    final lastReceivedKey = 'orca_notifications_last_received_at_$userId';

    String? lastReceived;
    if (!forceRefresh) {
      lastReceived = preferences.getString(lastReceivedKey);
    }

    final notifications = <NotificationModel>[];
    var page = 1;
    while (true) {
      final response = await _apiService.notifications.getNotifications(
        sinceTime: lastReceived,
        page: page,
        pageSize: _notificationPageSize,
      );

      final records = response['notifications'];
      if (records is! List) {
        throw const FormatException('استجابة الإشعارات غير صالحة');
      }

      notifications.addAll(records
          .whereType<Map>()
          .map((item) => NotificationModel.fromJson(
                Map<String, dynamic>.from(item),
              ))
          .where((item) => item.id.isNotEmpty));

      if (response['has_more'] != true || records.isEmpty) break;
      page++;
    }

    // تحديث طابع آخر استلام
    final latest = notifications
        .map((item) => item.createdAt)
        .whereType<DateTime>()
        .fold<DateTime?>(
            null,
            (latest, date) =>
                latest == null || date.isAfter(latest) ? date : latest);

    if (latest != null) {
      await preferences.setString(
        lastReceivedKey,
        latest.toUtc().toIso8601String(),
      );
    }

    return notifications;
  }

  Future<NotificationUnreadSummary> getUnreadCount() async {
    final response = await _apiService.post({
      'action': 'notification_unread_count',
    });
    final count = response['unread_count'];
    final syncedAt = DateTime.tryParse(response['synced_at']?.toString() ?? '');
    if (count is! num || count < 0 || !count.isFinite || syncedAt == null) {
      throw const FormatException(
          'استجابة عدد الإشعارات غير المقروءة غير صالحة');
    }
    return NotificationUnreadSummary(
      count: count.toInt(),
      syncedAt: syncedAt,
    );
  }

  Future<List<Map<String, dynamic>>> getPreferences() async {
    final response = await _apiService.post({
      'action': 'notification_preferences_get',
    });
    final categories = response['categories'];
    if (categories is! List) {
      throw const FormatException('استجابة تفضيلات الإشعارات غير صالحة');
    }
    return categories
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<List<Map<String, dynamic>>> savePreferences(
    Map<String, bool> preferences,
  ) async {
    final response = await _apiService.post({
      'action': 'notification_preferences_save',
      'preferences': preferences,
    });
    final categories = response['categories'];
    if (categories is! List) {
      throw const FormatException('استجابة تفضيلات الإشعارات غير صالحة');
    }
    return categories
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  Future<void> markRead(String notificationId) async {
    await _apiService.notifications.markRead(notificationId);
  }

  Future<void> markAllRead() async {
    await _apiService.notifications.markAllRead();
  }

  Future<void> retry(String notificationId) async {
    await _apiService.notifications.retry(notificationId);
  }
}
