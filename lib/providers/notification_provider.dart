import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/notification_model.dart';
import '../services/api_service.dart';
import '../services/notification_read_events.dart';
import '../repositories/notification_repository.dart';

class NotificationProvider extends ChangeNotifier {
  final NotificationRepository _repository;
  NotificationProvider(this._repository) {
    _readSubscription =
        NotificationReadEvents.stream.listen(_onNotificationRead);
  }

  List<NotificationModel> _notifications = [];
  bool _isLoading = false;
  bool _loadingForceRefresh = false;
  bool _fullRefreshRequested = false;
  bool _hasLoaded = false;
  String? _error;
  String? _loadedUserId;
  int _generation = 0;
  int? _serverUnreadCount;
  DateTime? _lastUnreadSyncAt;
  Future<void>? _unreadCountRequest;
  bool _unreadCountRefreshRequested = false;
  late final StreamSubscription<NotificationReadEvent> _readSubscription;

  List<NotificationModel> get notifications =>
      List.unmodifiable(_notifications);
  int get unreadCount =>
      _serverUnreadCount ?? _notifications.where((item) => !item.isRead).length;
  DateTime? get lastUnreadSyncAt => _lastUnreadSyncAt;
  bool get isLoading => _isLoading;
  String? get error => _error;

  Future<void> load({bool forceRefresh = false}) async {
    final userId = ApiService().currentUser?['user_id']?.toString();
    if (_loadedUserId != userId) {
      if (_isLoading) {
        _generation++;
        _isLoading = false;
        _loadingForceRefresh = false;
        _fullRefreshRequested = false;
      }
      _notifications = [];
      _serverUnreadCount = null;
      _lastUnreadSyncAt = null;
      _unreadCountRefreshRequested = false;
      _loadedUserId = userId;
      _hasLoaded = false;
    }

    if (_isLoading) {
      if (forceRefresh && !_loadingForceRefresh) {
        _fullRefreshRequested = true;
      }
      return;
    }

    final requestFullRefresh = forceRefresh || !_hasLoaded;
    final generation = _generation;
    _isLoading = true;
    _loadingForceRefresh = requestFullRefresh;
    _error = null;
    notifyListeners();

    try {
      final fetched =
          await _repository.getNotifications(forceRefresh: requestFullRefresh);
      if (generation != _generation) return;

      final currentById = {for (final item in _notifications) item.id: item};
      for (final item in fetched) {
        currentById[item.id] = item;
      }

      _notifications = currentById.values.toList()
        ..sort((a, b) => (b.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0))
            .compareTo(a.createdAt ?? DateTime.fromMillisecondsSinceEpoch(0)));
      _hasLoaded = true;
      await _syncUnreadCount(generation);
    } catch (error) {
      if (generation == _generation) _error = error.toString();
    } finally {
      if (generation == _generation) {
        _isLoading = false;
        _loadingForceRefresh = false;
        notifyListeners();
        if (_fullRefreshRequested) {
          _fullRefreshRequested = false;
          unawaited(load(forceRefresh: true));
        }
      }
    }
  }

  void reset() {
    _generation++;
    _notifications = [];
    _serverUnreadCount = null;
    _lastUnreadSyncAt = null;
    _unreadCountRefreshRequested = false;
    _error = null;
    _loadedUserId = null;
    _hasLoaded = false;
    _fullRefreshRequested = false;
    _loadingForceRefresh = false;
    _isLoading = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_readSubscription.cancel());
    super.dispose();
  }

  void _onNotificationRead(NotificationReadEvent event) {
    final currentUserId =
        ApiService().currentUser?['user_id']?.toString() ?? '';
    if (event.userId != currentUserId) return;
    _markReadLocally(event.notificationId);
    unawaited(_syncUnreadCount(_generation));
  }

  void _markReadLocally(String notificationId) {
    final index =
        _notifications.indexWhere((item) => item.id == notificationId);
    if (index < 0 || _notifications[index].isRead) return;
    _notifications[index] = _notifications[index].copyWith(
      isRead: true,
      readAt: DateTime.now(),
    );
    if (_serverUnreadCount != null && _serverUnreadCount! > 0) {
      _serverUnreadCount = _serverUnreadCount! - 1;
    }
    notifyListeners();
  }

  Future<bool> markRead(String notificationId) async {
    final index =
        _notifications.indexWhere((item) => item.id == notificationId);
    if (index < 0 || _notifications[index].isRead) return true;
    final generation = _generation;
    try {
      await _repository.markRead(notificationId);
      if (generation != _generation) return false;
      _markReadLocally(notificationId);
      await _syncUnreadCount(generation);
      return true;
    } catch (error) {
      if (generation != _generation) return false;
      _error = error.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> markAllRead() async {
    final generation = _generation;
    try {
      await _repository.markAllRead();
      if (generation != _generation) return false;
      final currentUserId =
          ApiService().currentUser?['user_id']?.toString() ?? '';
      _notifications = _notifications
          .map((item) => item.targetUserId != currentUserId
              ? item
              : item.copyWith(
                  isRead: true,
                  readAt: DateTime.now(),
                ))
          .toList();
      _serverUnreadCount = 0;
      _lastUnreadSyncAt = DateTime.now();
      notifyListeners();
      await _syncUnreadCount(generation);
      return true;
    } catch (error) {
      if (generation != _generation) return false;
      _error = error.toString();
      notifyListeners();
      return false;
    }
  }

  Future<bool> retry(String notificationId) async {
    final generation = _generation;
    try {
      await _repository.retry(notificationId);
      if (generation != _generation) return false;
      await load(forceRefresh: true);
      return generation == _generation;
    } catch (error) {
      if (generation != _generation) return false;
      _error = error.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> refreshUnreadCount() => _syncUnreadCount(_generation);

  Future<void> _syncUnreadCount(int generation) {
    final activeRequest = _unreadCountRequest;
    if (activeRequest != null) {
      _unreadCountRefreshRequested = true;
      return activeRequest;
    }
    final request = () async {
      try {
        final summary = await _repository.getUnreadCount();
        if (generation != _generation) return;
        _serverUnreadCount = summary.count;
        _lastUnreadSyncAt = summary.syncedAt;
        notifyListeners();
      } catch (error) {
        if (generation != _generation) return;
        _error = error.toString();
        notifyListeners();
      }
    }();
    _unreadCountRequest = request;
    return request.whenComplete(() {
      if (identical(_unreadCountRequest, request)) {
        _unreadCountRequest = null;
        if (_unreadCountRefreshRequested && generation == _generation) {
          _unreadCountRefreshRequested = false;
          unawaited(_syncUnreadCount(generation));
        }
      }
    });
  }
}
