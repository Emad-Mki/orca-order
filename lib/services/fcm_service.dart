import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_service.dart';
import 'deep_link_service.dart';
import 'local_notification_service.dart';
import '../utils/permissions.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  if (Firebase.apps.isEmpty) await Firebase.initializeApp();
  final notificationId =
      message.data['notification_id']?.toString() ?? 'unknown';
  debugPrint(
    '[FCM] background receive id=$notificationId '
    'has_notification=${message.notification != null}',
  );
}

class FcmDiagnostics {
  final bool supported;
  final bool firebaseReady;
  final AuthorizationStatus? authorization;
  final bool? systemNotificationsEnabled;
  final bool registered;
  final DateTime? lastServerConfirmedAt;
  final DateTime? lastAttemptAt;
  final String? lastResult;
  final List<String> channelWarnings;

  const FcmDiagnostics({
    required this.supported,
    required this.firebaseReady,
    required this.authorization,
    required this.systemNotificationsEnabled,
    required this.registered,
    required this.lastServerConfirmedAt,
    required this.lastAttemptAt,
    required this.lastResult,
    required this.channelWarnings,
  });

  String get permissionLabel => switch (authorization) {
        AuthorizationStatus.authorized => 'مسموح',
        AuthorizationStatus.provisional => 'مسموح مؤقتاً',
        AuthorizationStatus.denied => 'مرفوض',
        AuthorizationStatus.deniedPermanently => 'مرفوض',
        AuthorizationStatus.notDetermined => 'لم يُطلب بعد',
        null => 'غير متاح',
      };

  DateTime? get lastSyncAt => lastServerConfirmedAt;
}

class FcmService {
  FcmService._();
  static final FcmService instance = FcmService._();

  static const _deviceIdKey = 'orca_fcm_device_id';
  static const _lastTokenHashKey = 'orca_fcm_last_token_hash';
  static const _registeredTargetTypeKey = 'orca_fcm_registered_target_type';
  static const _registeredUserIdKey = 'orca_fcm_registered_user_id';
  static const _registeredKey = 'orca_fcm_registered';
  static const _permissionPromptedKey = 'orca_fcm_permission_prompted';
  static const _lastAttemptAtKey = 'orca_fcm_last_attempt_at';
  static const _lastServerConfirmedAtKey = 'orca_fcm_last_server_confirmed_at';
  static const _lastResultKey = 'orca_fcm_last_result';

  Map<String, dynamic>? _session;
  int _sessionGeneration = 0;
  String? _deviceId;
  Map<String, dynamic>? _pendingTap;
  bool _initialized = false;
  Future<void>? _initialization;
  Future<void> Function()? onForegroundMessage;
  String? _currentInstallationId;
  Completer<String>? _installationIdCompleter;
  final Map<String, Future<bool>> _registrationFutures = {};
  Future<void> _registrationQueue = Future<void>.value();
  Future<void> _topicOperation = Future<void>.value();

  bool get _supportsPushPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  bool get supportsPushPlatform => _supportsPushPlatform;
  String get _environmentId =>
      Firebase.apps.isEmpty ? 'unknown' : Firebase.app().options.appId;

  @visibleForTesting
  static bool shouldRequestPermission({
    required AuthorizationStatus status,
    required bool prompted,
    required bool isAndroid,
  }) =>
      !prompted &&
      (status == AuthorizationStatus.notDetermined ||
          (isAndroid && status == AuthorizationStatus.denied));

  @visibleForTesting
  static Map<String, String>? foregroundNotificationContent({
    required Map<String, dynamic>? session,
    required Map<String, dynamic> data,
    String? title,
    String? body,
  }) {
    if (session == null) return null;
    final userId =
        (session['user_id'] ?? session['id'])?.toString().trim() ?? '';
    final rawRole = session['role']?.toString().trim() ?? '';
    if (userId.isEmpty || rawRole.isEmpty) return null;
    final sessionRole = PermissionHelper.fromString(rawRole);
    if (sessionRole == AppRole.user) return null;

    final targetUser = data['target_user_id']?.toString().trim() ?? '';
    final targetRole = data['target_role']?.toString().trim() ?? '';
    if (targetUser.isNotEmpty && targetUser != userId) return null;
    if (targetRole.isNotEmpty) {
      final parsedTargetRole = PermissionHelper.fromString(targetRole);
      if (parsedTargetRole == AppRole.user || parsedTargetRole != sessionRole) {
        return null;
      }
    }

    final hasVerifiedTarget = targetUser.isNotEmpty || targetRole.isNotEmpty;
    return {
      'title': hasVerifiedTarget ? (title ?? '') : 'إشعار جديد',
      'body':
          hasVerifiedTarget ? (body ?? '') : 'لديك إشعار جديد في Orca Order.',
    };
  }

  @visibleForTesting
  static String registrationDeduplicationKey({
    required String environment,
    required String userId,
    required int sessionGeneration,
    required String targetType,
    required String installationId,
    required bool force,
  }) =>
      jsonEncode([
        environment,
        userId,
        sessionGeneration,
        targetType,
        installationId,
        force,
      ]);

  String get _platformName =>
      defaultTargetPlatform == TargetPlatform.android ? 'android' : 'ios';

  void registerBackgroundHandler() {
    if (_supportsPushPlatform) {
      FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    }
  }

  Future<void> initialize() async {
    if (_initialized) return;
    final pendingInitialization = _initialization;
    if (pendingInitialization != null) {
      await pendingInitialization;
      return;
    }
    final initialization = _initialize();
    _initialization = initialization;
    try {
      await initialization;
    } finally {
      if (identical(_initialization, initialization)) {
        _initialization = null;
      }
    }
  }

  Future<void> _initialize() async {
    if (_initialized) return;
    await Firebase.initializeApp();
    await LocalNotificationService.instance.initialize();
    if (defaultTargetPlatform == TargetPlatform.iOS) {
      await FirebaseMessaging.instance
          .setForegroundNotificationPresentationOptions(
        alert: false,
        badge: false,
        sound: false,
      );
    }
    LocalNotificationService.instance.onTap = DeepLinkService.openNotification;
    FirebaseMessaging.onMessage.listen(
      _handleForegroundMessage,
      onError: (Object error) {
        debugPrint('[FCM] foreground receive failed: ${_safeErrorCode(error)}');
      },
    );
    FirebaseMessaging.onMessageOpenedApp.listen(
      (message) {
        _pendingTap = Map<String, dynamic>.from(message.data);
        unawaited(handlePendingTap());
      },
      onError: (Object error) {
        debugPrint('[FCM] notification open failed: ${_safeErrorCode(error)}');
      },
    );
    FirebaseMessaging.instance.onRegistered.listen((installationId) {
      _currentInstallationId = installationId;
      final completer = _installationIdCompleter;
      if (completer != null && !completer.isCompleted) {
        completer.complete(installationId);
      }
      unawaited(
        _registerTarget(installationId).then<void>(
          (_) {},
          onError: (Object error) {
            debugPrint(
              '[FCM] installation sync failed: ${_safeErrorCode(error)}',
            );
          },
        ),
      );
    }, onError: (Object error) {
      debugPrint(
          '[FCM] installation registration failed: ${_safeErrorCode(error)}');
    });
    final initial = await FirebaseMessaging.instance.getInitialMessage();
    if (initial != null) {
      _pendingTap = Map<String, dynamic>.from(initial.data);
    }
    _initialized = true;
  }

  Future<bool> requestPermission() async {
    final settings = await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      debugPrint('FCM notification permission was denied by the user.');
      return false;
    }
    return settings.authorizationStatus == AuthorizationStatus.authorized ||
        settings.authorizationStatus == AuthorizationStatus.provisional;
  }

  Future<void> bindUser(Map<String, dynamic> session) async {
    final generation = ++_sessionGeneration;
    _session = Map<String, dynamic>.from(session);
    final boundSession = _session!;
    LocalNotificationService.instance.invalidatePendingShows();
    if (!_supportsPushPlatform) return;
    await initialize();
    if (!_isCurrentSession(boundSession, generation)) return;
    var settings = await FirebaseMessaging.instance.getNotificationSettings();
    final preferences = await SharedPreferences.getInstance();
    if (!_isCurrentSession(boundSession, generation)) return;
    if (shouldRequestPermission(
      status: settings.authorizationStatus,
      prompted: preferences.getBool(_permissionPromptedKey) ?? false,
      isAndroid: defaultTargetPlatform == TargetPlatform.android,
    )) {
      await requestPermission();
      if (!_isCurrentSession(boundSession, generation)) return;
      await preferences.setBool(_permissionPromptedKey, true);
      settings = await FirebaseMessaging.instance.getNotificationSettings();
    }
    await _clearLegacyRoleTopic();
    if (!_isCurrentSession(boundSession, generation)) return;
    if (!_isPermissionGranted(settings.authorizationStatus)) {
      await _deactivateCurrentDevice();
      return;
    }
    await _registerCurrentInstallation(expectedGeneration: generation);
  }

  Future<void> refreshRegistration() async {
    if (!_supportsPushPlatform || _session == null) return;
    final session = _session!;
    final generation = _sessionGeneration;
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    if (!_isCurrentSession(session, generation)) return;
    if (!_isPermissionGranted(settings.authorizationStatus)) {
      await _clearLegacyRoleTopic();
      await _deactivateCurrentDevice();
      return;
    }
    await _registerCurrentInstallation(expectedGeneration: generation);
  }

  Future<FcmDiagnostics> getDiagnostics() async {
    final preferences = await SharedPreferences.getInstance();
    final firebaseReady = Firebase.apps.isNotEmpty;
    AuthorizationStatus? authorization;
    bool? systemNotificationsEnabled;
    var channelWarnings = const <String>[];
    if (_supportsPushPlatform && firebaseReady) {
      try {
        final settings =
            await FirebaseMessaging.instance.getNotificationSettings();
        authorization = settings.authorizationStatus;
        if (defaultTargetPlatform == TargetPlatform.android) {
          systemNotificationsEnabled =
              await LocalNotificationService.instance.areNotificationsEnabled();
          channelWarnings =
              await LocalNotificationService.instance.getChannelWarnings();
        }
      } catch (error) {
        debugPrint('[FCM] diagnostics failed: ${_safeErrorCode(error)}');
      }
    }
    final userId =
        (_session?['user_id'] ?? _session?['id'])?.toString().trim() ?? '';
    return FcmDiagnostics(
      supported: _supportsPushPlatform,
      firebaseReady: firebaseReady,
      authorization: authorization,
      systemNotificationsEnabled: systemNotificationsEnabled,
      registered: preferences.getBool(_registeredKey) ?? false,
      lastServerConfirmedAt: DateTime.tryParse(
        userId.isEmpty
            ? ''
            : preferences.getString(_serverConfirmedAtKeyFor(userId)) ?? '',
      ),
      lastAttemptAt:
          DateTime.tryParse(preferences.getString(_lastAttemptAtKey) ?? ''),
      lastResult: preferences.getString(_lastResultKey),
      channelWarnings: channelWarnings,
    );
  }

  Future<void> syncRegistration() async {
    if (!_supportsPushPlatform || _session == null) {
      throw StateError('سجّل الدخول على جهاز Android أو iOS أولاً');
    }
    final session = _session!;
    final generation = _sessionGeneration;
    await initialize();
    if (!_isCurrentSession(session, generation)) {
      throw StateError('تغير الحساب أثناء مزامنة تسجيل الجهاز');
    }
    final settings = await FirebaseMessaging.instance.getNotificationSettings();
    if (!_isCurrentSession(session, generation)) {
      throw StateError('تغير الحساب أثناء مزامنة تسجيل الجهاز');
    }
    if (!_isPermissionGranted(settings.authorizationStatus)) {
      throw StateError('إذن الإشعارات غير مسموح؛ فعّله من إعدادات التطبيق');
    }
    if (!await _registerCurrentInstallation(
      force: true,
      expectedGeneration: generation,
    )) {
      throw StateError(
          'لم يتوفر رمز FCM صالح؛ تحقق من اتصال الجهاز بخدمات Google');
    }
  }

  Future<void> openNotificationSettings() =>
      LocalNotificationService.instance.openAppNotificationSettings();

  Future<bool?> notificationsEnabled() async {
    if (!_supportsPushPlatform) return null;
    try {
      await initialize();
      final settings =
          await FirebaseMessaging.instance.getNotificationSettings();
      if (!_isPermissionGranted(settings.authorizationStatus)) return false;
      if (defaultTargetPlatform == TargetPlatform.android) {
        return await LocalNotificationService.instance
            .areNotificationsEnabled();
      }
      return true;
    } catch (error) {
      debugPrint(
          '[FCM] permission status unavailable: ${_safeErrorCode(error)}');
      return null;
    }
  }

  Future<void> _deactivateCurrentDevice() async {
    final session = _session;
    final generation = _sessionGeneration;
    if (session == null) return;
    try {
      _deviceId ??= await _getDeviceId();
      if (!_isCurrentSession(session, generation)) return;
      await ApiService().post({
        'action': 'user_device_deactivate',
        'device_id': _deviceId,
      });
      if (!_isCurrentSession(session, generation)) return;
      final preferences = await SharedPreferences.getInstance();
      if (!_isCurrentSession(session, generation)) return;
      await preferences.setBool(_registeredKey, false);
      if (!_isCurrentSession(session, generation)) return;
      await preferences.remove(_registeredUserIdKey);
      if (!_isCurrentSession(session, generation)) return;
      await preferences.remove(_lastTokenHashKey);
      if (!_isCurrentSession(session, generation)) return;
      await preferences.remove(_registeredTargetTypeKey);
      await _saveSyncResult('disabled', generation: generation);
    } catch (error) {
      if (!_isCurrentSession(session, generation)) return;
      await _saveSyncResult('deactivation_failed', generation: generation);
      debugPrint('[FCM] device deactivation failed: ${_safeErrorCode(error)}');
    }
  }

  Future<void> unbindUser() async {
    final session = _session;
    final generation = ++_sessionGeneration;
    _session = null;
    _pendingTap = null;
    LocalNotificationService.instance.clearPendingTap();
    DeepLinkService.clearSession();
    try {
      await LocalNotificationService.instance.clearForLogout();
    } catch (error) {
      debugPrint(
          '[FCM] local notification cleanup failed: ${_safeErrorCode(error)}');
    }
    try {
      if (session != null && generation == _sessionGeneration) {
        _deviceId ??= await _getDeviceId();
        if (generation == _sessionGeneration && _session == null) {
          await ApiService().post({
            'action': 'user_device_deactivate',
            'device_id': _deviceId,
          });
        }
      }
    } finally {
      if (generation == _sessionGeneration) {
        final preferences = await SharedPreferences.getInstance();
        if (generation == _sessionGeneration) {
          await preferences.setBool(_registeredKey, false);
          if (generation == _sessionGeneration) {
            await preferences.remove(_registeredUserIdKey);
            if (generation == _sessionGeneration) {
              await preferences.remove(_lastTokenHashKey);
              if (generation == _sessionGeneration) {
                await preferences.remove(_registeredTargetTypeKey);
              }
            }
          }
        }
        if (generation == _sessionGeneration &&
            _supportsPushPlatform &&
            _initialized) {
          await _clearLegacyRoleTopic();
        }
      }
    }
  }

  void clearUserSession() {
    _sessionGeneration++;
    _session = null;
    _pendingTap = null;
    LocalNotificationService.instance.clearPendingTap();
    DeepLinkService.clearSession();
    unawaited(LocalNotificationService.instance.clearForLogout().catchError(
      (Object error) {
        debugPrint(
            '[FCM] local notification cleanup failed: ${_safeErrorCode(error)}');
      },
    ));
    if (_supportsPushPlatform && _initialized) {
      unawaited(_clearLegacyRoleTopic().catchError((Object error) {
        debugPrint('[FCM] topic cleanup failed: ${_safeErrorCode(error)}');
      }));
    }
  }

  Future<void> _clearLegacyRoleTopic() {
    final operation = _topicOperation.then((_) async {
      final preferences = await SharedPreferences.getInstance();
      final oldTopic = preferences.getString('orca_fcm_role_topic');
      if (oldTopic != null) {
        await FirebaseMessaging.instance.unsubscribeFromTopic(oldTopic);
        await preferences.remove('orca_fcm_role_topic');
      }
    });
    _topicOperation = operation.catchError((Object error) {
      debugPrint('[FCM] role topic sync failed: ${_safeErrorCode(error)}');
    });
    return operation;
  }

  Future<String> getDeviceId() => _getDeviceId();

  Future<void> handlePendingTap() async {
    await LocalNotificationService.instance.handlePendingTap();
    final data = _pendingTap;
    if (data == null) return;
    _pendingTap = null;
    await DeepLinkService.openNotification(data);
  }

  Future<bool> _registerTarget(
    String installationId, {
    String targetType = 'fid',
    bool force = false,
  }) async {
    final session = _session;
    if (session == null) return false;
    final generation = _sessionGeneration;
    final userId = (session['user_id'] ?? session['id'])?.toString() ?? '';
    final key = registrationDeduplicationKey(
      environment: _environmentId,
      userId: userId,
      sessionGeneration: generation,
      targetType: targetType,
      installationId: installationId,
      force: force,
    );
    final pendingRegistration = _registrationFutures[key];
    if (pendingRegistration != null) return pendingRegistration;

    final Future<bool> registration = _registrationQueue.then<bool>(
      (_) => _registerTargetImpl(
        installationId,
        targetType,
        session,
        generation,
        force: force,
      ),
    );
    _registrationFutures[key] = registration;
    _registrationQueue = registration.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    try {
      return await registration;
    } finally {
      if (identical(_registrationFutures[key], registration)) {
        _registrationFutures.remove(key);
      }
    }
  }

  Future<bool> _registerTargetImpl(
    String installationId,
    String targetType,
    Map<String, dynamic> session,
    int generation, {
    bool force = false,
  }) async {
    if (!_isCurrentSession(session, generation) || installationId.isEmpty) {
      return false;
    }
    try {
      _deviceId ??= await _getDeviceId();
      if (!_isCurrentSession(session, generation)) return false;
      final preferences = await SharedPreferences.getInstance();
      if (!_isCurrentSession(session, generation)) return false;
      final userId = (session['user_id'] ?? session['id'])?.toString() ?? '';
      final targetHash =
          sha256.convert(utf8.encode('$targetType:$installationId')).toString();
      if (!force &&
          userId.isNotEmpty &&
          preferences.getString(_registeredUserIdKey) == userId &&
          preferences.getString(_lastTokenHashKey) == targetHash &&
          preferences.getString(_registeredTargetTypeKey) == targetType &&
          (preferences.getBool(_registeredKey) ?? false)) {
        return true;
      }
      final info = await PackageInfo.fromPlatform();
      if (!_isCurrentSession(session, generation)) return false;
      await ApiService().post({
        'action': 'user_device_upsert',
        'device_id': _deviceId,
        'fcm_token': installationId,
        'fcm_target_type': targetType,
        'platform': _platformName,
        'app_version': info.version,
      });
      if (!_isCurrentSession(session, generation)) return false;
      await _saveServerConfirmation(generation, userId);
      if (!_isCurrentSession(session, generation)) return false;
      await preferences.setString(_lastTokenHashKey, targetHash);
      if (!_isCurrentSession(session, generation)) return false;
      await preferences.setString(_registeredTargetTypeKey, targetType);
      if (!_isCurrentSession(session, generation)) return false;
      await preferences.setString(_registeredUserIdKey, userId);
      if (!_isCurrentSession(session, generation)) return false;
      await preferences.setBool(_registeredKey, true);
      if (!_isCurrentSession(session, generation)) return false;
      await _saveSyncResult('registered', generation: generation);
      debugPrint('[FCM] device registration succeeded');
      return true;
    } catch (error) {
      if (!_isCurrentSession(session, generation)) return false;
      final preferences = await SharedPreferences.getInstance();
      if (!_isCurrentSession(session, generation)) return false;
      await preferences.setBool(_registeredKey, false);
      await _saveSyncResult(
        _safeErrorCode(error),
        generation: generation,
      );
      debugPrint('[FCM] device registration failed: ${_safeErrorCode(error)}');
      return false;
    }
  }

  Future<bool> _registerCurrentInstallation({
    bool force = false,
    int? expectedGeneration,
  }) async {
    final session = _session;
    final generation = expectedGeneration ?? _sessionGeneration;
    if (session == null || !_isCurrentSession(session, generation)) {
      return false;
    }
    try {
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        var apnsToken = await FirebaseMessaging.instance.getAPNSToken();
        for (var attempt = 0;
            (apnsToken == null || apnsToken.isEmpty) &&
                attempt < 5 &&
                _isCurrentSession(session, generation);
            attempt++) {
          await Future<void>.delayed(const Duration(seconds: 1));
          if (!_isCurrentSession(session, generation)) return false;
          apnsToken = await FirebaseMessaging.instance.getAPNSToken();
        }
        if (!_isCurrentSession(session, generation)) return false;
        if (apnsToken == null || apnsToken.isEmpty) {
          await _saveSyncResult('apns_token_pending', generation: generation);
          debugPrint('[FCM] APNs token pending');
          return false;
        }
      }
      final registration = Completer<String>();
      _installationIdCompleter = registration;
      var registered = false;
      try {
        await FirebaseMessaging.instance.register();
        if (!_isCurrentSession(session, generation)) return false;
        final installationId = _currentInstallationId ??
            await registration.future.timeout(const Duration(seconds: 12));
        if (!_isCurrentSession(session, generation)) return false;
        _currentInstallationId = installationId;
        registered = await _registerTarget(
          installationId,
          force: force,
        );
      } catch (error) {
        debugPrint(
          '[FCM] installation ID unavailable; trying FCM token: '
          '${_safeErrorCode(error)}',
        );
      } finally {
        if (identical(_installationIdCompleter, registration)) {
          _installationIdCompleter = null;
        }
      }
      if (registered) return true;
      if (!_isCurrentSession(session, generation)) return false;

      // Older Firebase configurations or devices may not deliver onRegistered.
      // Keep notifications working through the standard registration-token path.
      // Fallback for devices where the preferred FID registration event is absent.
      // ignore: deprecated_member_use
      final token = await FirebaseMessaging.instance.getToken();
      if (!_isCurrentSession(session, generation)) return false;
      if (token == null || token.isEmpty) {
        await _saveSyncResult(
          'fcm_token_unavailable',
          generation: generation,
        );
        return false;
      }
      return await _registerTarget(
        token,
        targetType: 'token',
        force: force,
      );
    } catch (error) {
      if (!_isCurrentSession(session, generation)) return false;
      await _saveSyncResult(
        _safeErrorCode(error),
        generation: generation,
      );
      debugPrint(
        '[FCM] installation ID retrieval failed: ${_safeErrorCode(error)}',
      );
      return false;
    }
  }

  Future<String> _getDeviceId() async {
    final preferences = await SharedPreferences.getInstance();
    final existing = preferences.getString(_deviceIdKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final random = Random.secure();
    final id = List<int>.generate(32, (_) => random.nextInt(16))
        .map((digit) => digit.toRadixString(16))
        .join();
    await preferences.setString(_deviceIdKey, id);
    return id;
  }

  Future<void> _handleForegroundMessage(RemoteMessage message) async {
    final session = _session;
    final generation = _sessionGeneration;
    if (session == null) return;
    final data = Map<String, dynamic>.from(message.data);
    final notification = message.notification;
    final content = foregroundNotificationContent(
      session: session,
      data: data,
      title: notification?.title ?? data['title']?.toString(),
      body: notification?.body ?? data['body']?.toString(),
    );
    if (content == null || !_isCurrentSession(session, generation)) return;
    final id = (data['notification_id'] ??
            message.messageId ??
            DateTime.now().microsecondsSinceEpoch)
        .toString();
    final hasVerifiedTarget =
        (data['target_user_id']?.toString().trim() ?? '').isNotEmpty ||
            (data['target_role']?.toString().trim() ?? '').isNotEmpty;
    final payload = hasVerifiedTarget
        ? data
        : <String, dynamic>{
            'notification_id': id,
            'type': 'general.notice',
            'deep_link': '/notifications',
            'title': content['title'],
            'body': content['body'],
          };
    final title = content['title'] ?? '';
    final body = content['body'] ?? '';
    if (id.isNotEmpty && (title.isNotEmpty || body.isNotEmpty)) {
      try {
        await LocalNotificationService.instance.show(
          notificationId: id,
          title: title,
          body: body,
          channelId: hasVerifiedTarget
              ? data['channel_id']?.toString() ?? 'general'
              : 'general',
          payload: payload,
        );
      } catch (error) {
        debugPrint('[FCM] foreground display failed: ${_safeErrorCode(error)}');
      }
    }
    if (!_isCurrentSession(session, generation)) return;
    debugPrint('[FCM] foreground receive id=${id.isEmpty ? 'unknown' : id}');
    await onForegroundMessage?.call();
  }

  bool _isCurrentSession(Map<String, dynamic> session, int generation) =>
      _sessionGeneration == generation && identical(_session, session);

  bool _isPermissionGranted(AuthorizationStatus status) =>
      status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;

  Future<void> _saveSyncResult(
    String result, {
    int? generation,
  }) async {
    final preferences = await SharedPreferences.getInstance();
    if (generation != null && generation != _sessionGeneration) return;
    await preferences.setString(_lastResultKey, result);
    await preferences.setString(
      _lastAttemptAtKey,
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  String _serverConfirmedAtKeyFor(String userId) =>
      '$_lastServerConfirmedAtKey-${sha256.convert(utf8.encode('$_environmentId:$userId'))}';

  Future<void> _saveServerConfirmation(int generation, String userId) async {
    if (userId.trim().isEmpty) return;
    final preferences = await SharedPreferences.getInstance();
    if (generation != _sessionGeneration) return;
    await preferences.setString(
      _serverConfirmedAtKeyFor(userId),
      DateTime.now().toUtc().toIso8601String(),
    );
  }

  String _safeErrorCode(Object error) {
    final match =
        RegExp(r'\b[A-Z][A-Z0-9_]{2,}\b').firstMatch(error.toString());
    return match?.group(0) ?? 'UNKNOWN';
  }
}
