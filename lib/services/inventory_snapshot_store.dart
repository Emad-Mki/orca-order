import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InventorySnapshot<T> {
  const InventorySnapshot({required this.data, required this.updatedAt});

  final T data;
  final DateTime updatedAt;
}

/// Small, account-scoped snapshots for inventory pages that lack a repository cache.
class InventorySnapshotStore {
  InventorySnapshotStore({
    required Map<String, dynamic> session,
    required String resource,
    String environment = 'production',
  }) : _key = _makeKey(session, resource, environment);

  static const maxAge = Duration(days: 30);
  static const int maxBytes = 768 * 1024;
  final String _key;

  static Future<void> purgeForSession(
    Map<String, dynamic> session, {
    String environment = 'production',
  }) async {
    final prefix = _accountPrefix(session, environment);
    final preferences = await SharedPreferences.getInstance();
    for (final key in preferences.getKeys()) {
      if (key.startsWith(prefix) ||
          key.startsWith(_legacySessionPrefix(session, environment))) {
        await preferences.remove(key);
      }
    }
  }

  static String _digest(List<Object?> values) =>
      sha256.convert(utf8.encode(jsonEncode(values))).toString();

  static String _accountPrefix(
    Map<String, dynamic> session,
    String environment,
  ) {
    final identity =
        session['user_id'] ?? session['customer_id'] ?? 'anonymous';
    return 'inventory_snapshot_v2_${_digest([environment, identity])}_';
  }

  static String _legacySessionPrefix(
    Map<String, dynamic> session,
    String environment,
  ) {
    final identity =
        session['user_id'] ?? session['customer_id'] ?? 'anonymous';
    final sanitizedEnvironment =
        environment.replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    final sanitizedIdentity =
        identity.toString().replaceAll(RegExp(r'[^A-Za-z0-9_.-]'), '_');
    return 'inventory_snapshot_v1_${sanitizedEnvironment}_${sanitizedIdentity}_';
  }

  static String _makeKey(
    Map<String, dynamic> session,
    String resource,
    String environment,
  ) {
    final accountPrefix = _accountPrefix(session, environment);
    final scopeDigest = _digest([
      session['role'] ?? 'anonymous',
      session['warehouse_id'] ?? session['branch_id'] ?? '',
      resource,
    ]);
    return '${accountPrefix}scope_$scopeDigest';
  }

  Future<InventorySnapshot<dynamic>?> read() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final raw = preferences.getString(_key);
      if (raw == null || utf8.encode(raw).length > maxBytes) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map ||
          decoded['data'] == null ||
          decoded['updated_at'] is! String) {
        await preferences.remove(_key);
        return null;
      }
      final timestamp = DateTime.tryParse(decoded['updated_at'] as String);
      if (timestamp == null ||
          DateTime.now().toUtc().difference(timestamp.toUtc()) > maxAge) {
        await preferences.remove(_key);
        return null;
      }
      return InventorySnapshot<dynamic>(
        data: decoded['data'],
        updatedAt: timestamp,
      );
    } catch (error) {
      debugPrint('Inventory snapshot read failed: ${error.runtimeType}');
      return null;
    }
  }

  Future<void> write(Object data, {DateTime? updatedAt}) async {
    final encoded = jsonEncode({
      'updated_at': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'data': data,
    });
    if (utf8.encode(encoded).length > maxBytes) {
      throw StateError('بيانات المخزون أكبر من حد التخزين المحلي');
    }
    final saved =
        await (await SharedPreferences.getInstance()).setString(_key, encoded);
    if (!saved) throw StateError('تعذر حفظ نسخة المخزون محليًا');
  }

  Future<void> invalidate() async {
    await (await SharedPreferences.getInstance()).remove(_key);
  }
}
