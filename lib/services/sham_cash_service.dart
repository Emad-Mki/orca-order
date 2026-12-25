import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../app_config.dart';
import 'api_service.dart';

class ShamCashService {
  static const _storage = FlutterSecureStorage();
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static Future<void> _pending = Future<void>.value();

  static String cacheKey(String token) =>
      'sham_cash_${sha256.convert(utf8.encode('${AppConfig.environmentName}:$token'))}';

  static bool get canView => ApiService().token != null;

  static Future<void> clear(String token) =>
      _storage.delete(key: cacheKey(token));

  static Future<Map<String, dynamic>?> readCache() async {
    final token = ApiService().token;
    if (!canView || token == null) return null;
    String? value;
    try {
      value = await _storage.read(key: cacheKey(token));
    } catch (e) {
      debugPrint('Error reading Sham Cash cache from storage: $e');
      return null;
    }
    if (value == null) return null;
    try {
      final decoded = jsonDecode(value);
      if (decoded is! Map) {
        throw const FormatException('بيانات شام كاش المحلية غير صالحة');
      }
      final settings = Map<String, dynamic>.from(decoded);
      _validateAccount(settings);
      return settings;
    } catch (error) {
      debugPrint('Invalid or corrupted Sham Cash cache; removing: $error');
      try {
        await clear(token);
      } catch (_) {}
      return null;
    }
  }

  static void _validateAccount(Map<String, dynamic> settings) {
    final identifier = settings['identifier'];
    final name = settings['account_name'];
    if (identifier is! String ||
        !RegExp(r'^[A-Za-z0-9]{32}$').hasMatch(identifier) ||
        name is! String ||
        name.trim().isEmpty) {
      throw const FormatException('بيانات حساب شام كاش غير صالحة');
    }
  }

  static Future<Map<String, dynamic>?> refresh({
    Future<Map<String, dynamic>> Function(Map<String, dynamic>)? send,
  }) {
    final request = _pending.then((_) => _refresh(send));
    _pending =
        request.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return request;
  }

  static Future<Map<String, dynamic>?> _refresh(
    Future<Map<String, dynamic>> Function(Map<String, dynamic>)? send, {
    int retries = 1,
  }) async {
    final api = ApiService();
    final token = api.token;
    if (!canView || token == null) return null;
    final userId = api.currentUser?['user_id']?.toString();
    final customerId = api.currentUser?['customer_id']?.toString();
    final role = api.currentUser?['role']?.toString();
    bool active() =>
        canView &&
        api.token == token &&
        api.currentUser?['user_id']?.toString() == userId &&
        api.currentUser?['customer_id']?.toString() == customerId &&
        api.currentUser?['role']?.toString() == role;
    final post = send ??
        (body) => api.post(body, useCache: false, expectedSessionToken: token);
    Map<String, dynamic>? old;
    try {
      old = await readCache();
    } catch (error) {
      debugPrint('Sham Cash cache read failed: ${error.runtimeType}');
    }
    final Map<String, dynamic> response;
    try {
      response = await post({'action': 'sham_cash_get'});
    } on ApiException catch (error) {
      if (error.code == 'SHAM_CASH_FORBIDDEN') await clear(token);
      rethrow;
    }
    if (!active()) return null;
    if (response['available'] is! bool) {
      throw const FormatException('حالة شام كاش غير صالحة');
    }
    if (response['available'] == false) {
      await clear(token);
      return null;
    }
    final raw = response['settings'];
    if (raw is! Map) throw const FormatException('استجابة شام كاش غير صالحة');
    final settings = Map<String, dynamic>.from(raw);
    _validateAccount(settings);
    settings.remove('image_base64');
    final version = settings['image_version']?.toString() ?? '';
    settings['_image_status'] = 'unavailable';
    final imageExpected = settings['has_image'] != false && version.isNotEmpty;
    if (imageExpected &&
        old?['image_version'] == version &&
        old?['image_base64'] is String &&
        (old!['image_base64'] as String).isNotEmpty) {
      settings['image_base64'] = old['image_base64'];
      settings['_image_status'] = 'available';
    } else if (imageExpected) {
      var changed = false;
      try {
        final image = await post({
          'action': 'sham_cash_image',
          'image_version': version,
        });
        if (image['image_version'] == version &&
            image['image_base64'] is String &&
            (image['image_base64'] as String).isNotEmpty) {
          settings['image_base64'] = image['image_base64'];
          settings['_image_status'] = 'available';
        } else if (image['image_version'] != version &&
            retries > 0 &&
            active()) {
          changed = true;
        }
      } on ApiException catch (error) {
        if (error.code == 'SHAM_CASH_FORBIDDEN') await clear(token);
        if (error.code == 'SHAM_CASH_IMAGE_UNAVAILABLE') {
          if (retries > 0 && active()) {
            changed = true;
          }
          settings['_image_status'] = 'unavailable';
        } else if (!error.transportFailure &&
            !const {
              'SHAM_CASH_IMAGE_ERROR',
              'SHAM_CASH_IMAGE_INVALID',
            }.contains(error.code)) {
          rethrow;
        }
      }
      if (changed) return _refresh(send, retries: retries - 1);
    }
    if (!active()) return null;
    settings['_verified_at'] = DateTime.now().toUtc().toIso8601String();
    try {
      await _storage.write(key: cacheKey(token), value: jsonEncode(settings));
    } catch (e) {
      debugPrint('Warning: Failed to write Sham Cash settings to cache: $e');
    }
    if (!active()) {
      await clear(token);
      return null;
    }
    return settings;
  }
}
