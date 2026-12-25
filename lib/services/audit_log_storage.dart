import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_config.dart';

class AuditLogStorage {
  static const cachePrefix = 'audit_log_cache_v1_';
  static const filtersPrefix = 'audit_log_filters_v1_';
  static const legacyCacheKey = 'audit_log_cache_v1';
  static const legacyFiltersKey = 'audit_log_filters_v1';

  static Future<void> _pending = Future.value();
  static final ValueNotifier<int> sessionChanges = ValueNotifier<int>(0);

  static String? scopeIdentity(Map<String, dynamic>? user, String? token) {
    final userId = (user?['user_id'] ??
            user?['customer_id'] ??
            user?['id'] ??
            user?['username'])
        ?.toString()
        .trim();
    if (userId == null || userId.isEmpty || token == null || token.isEmpty) {
      return null;
    }
    return sha256
        .convert(utf8.encode(jsonEncode([
          AppConfig.environmentName,
          AppConfig.apiUrl,
          userId,
          user?['role']?.toString() ?? '',
          token,
        ])))
        .toString();
  }

  static Future<T> synchronize<T>(Future<T> Function() operation) {
    final result = _pending.then((_) => operation());
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }

  static Future<void> purgeSession(String? identity) => synchronize(() async {
        final prefs = await SharedPreferences.getInstance();
        final keys = <String>[
          legacyCacheKey,
          legacyFiltersKey,
          if (identity != null) ...[
            '$cachePrefix$identity',
            '$filtersPrefix$identity',
          ],
        ];
        for (final key in keys) {
          if (prefs.containsKey(key) && !await prefs.remove(key)) {
            throw StateError('تعذر حذف بيانات سجل التدقيق المحلية');
          }
        }
      });
}
