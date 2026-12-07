import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app_config.dart';

class ProductFavoritesStore {
  ProductFavoritesStore(Map<String, dynamic>? session)
      : _scope = _makeScope(session);

  final String? _scope;
  static final ValueNotifier<int> changes = ValueNotifier<int>(0);
  static final Map<String, Future<void>> _pending = {};

  static String? _makeScope(Map<String, dynamic>? session) {
    final id = (session?['user_id'] ?? session?['id'])?.toString().trim() ?? '';
    if (id.isEmpty) return null;
    return base64Url
        .encode(utf8.encode(jsonEncode([AppConfig.environmentName, id])));
  }

  bool get available => _scope != null;
  String get _key {
    if (_scope == null) throw StateError('الحساب غير متاح لحفظ المفضلة');
    return 'product_favorites_v1_$_scope';
  }

  Future<Set<String>> load() async {
    final key = _key;
    await (_pending[key] ?? Future<void>.value());
    final values = (await SharedPreferences.getInstance()).getStringList(key);
    return values?.toSet() ?? <String>{};
  }

  Future<void> setFavorite(String code, bool favorite) async {
    final value = code.trim();
    if (value.isEmpty) throw ArgumentError('رمز المنتج غير صالح');
    final key = _key;
    final operation = (_pending[key] ?? Future<void>.value()).then((_) async {
      final prefs = await SharedPreferences.getInstance();
      final values = prefs.getStringList(key)?.toSet() ?? <String>{};
      if (favorite) {
        values.add(value);
      } else {
        values.remove(value);
      }
      if (!await prefs.setStringList(key, values.toList()..sort())) {
        throw StateError('تعذر حفظ المفضلة');
      }
      changes.value++;
    });
    final settled =
        operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _pending[key] = settled;
    try {
      await operation;
    } finally {
      if (identical(_pending[key], settled)) _pending.remove(key);
    }
  }
}
