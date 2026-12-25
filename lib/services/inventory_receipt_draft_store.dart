import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PendingInventoryReceipt {
  const PendingInventoryReceipt({
    required this.requestId,
    required this.code,
    required this.name,
    required this.unit,
    required this.quantity,
    required this.note,
    required this.status,
  });

  final String requestId;
  final String code;
  final String name;
  final String unit;
  final double quantity;
  final String note;
  final String status;

  Map<String, dynamic> toJson() => {
        'schema_version': 1,
        'request_id': requestId,
        'code': code,
        'name': name,
        'unit': unit,
        'quantity': quantity,
        'note': note,
        'status': status,
      };

  PendingInventoryReceipt copyWith({String? status}) => PendingInventoryReceipt(
        requestId: requestId,
        code: code,
        name: name,
        unit: unit,
        quantity: quantity,
        note: note,
        status: status ?? this.status,
      );

  static PendingInventoryReceipt fromJson(Map<String, dynamic> json) {
    final quantityValue = json['quantity'];
    final quantity = quantityValue is num
        ? quantityValue.toDouble()
        : double.tryParse('$quantityValue');
    final requestId = json['request_id']?.toString() ?? '';
    final code = json['code']?.toString() ?? '';
    final status = json['status']?.toString() ?? 'uncertain';
    if (json['schema_version'] != 1 ||
        requestId.length < 12 ||
        requestId.length > 100 ||
        code.isEmpty ||
        quantity == null ||
        !quantity.isFinite ||
        quantity <= 0 ||
        json['note'] is! String ||
        !{'sending', 'uncertain', 'reconciliation_required'}.contains(status)) {
      throw const FormatException('بيانات عملية الاستلام المعلقة غير صالحة');
    }
    return PendingInventoryReceipt(
      requestId: requestId,
      code: code,
      name: json['name']?.toString() ?? code,
      unit: json['unit']?.toString() ?? '',
      quantity: quantity,
      note: json['note'] as String,
      status: status,
    );
  }
}

class InventoryReceiptDraftStore {
  InventoryReceiptDraftStore({
    required Map<String, dynamic> session,
    required String environment,
  }) : _key = _makeKey(session, environment);

  final String _key;

  static String _makeKey(Map<String, dynamic> session, String environment) {
    final identity =
        session['user_id'] ?? session['customer_id'] ?? 'anonymous';
    final scope = jsonEncode([
      environment,
      identity,
      session['role'] ?? '',
      session['warehouse_id'] ?? session['branch_id'] ?? '',
    ]);
    return 'inventory_pending_goods_receipt_${sha256.convert(utf8.encode(scope))}';
  }

  Future<PendingInventoryReceipt?> read() async {
    final preferences = await SharedPreferences.getInstance();
    final raw = preferences.getString(_key);
    if (raw == null) return null;
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw const FormatException('بيانات العملية ليست كائنًا صالحًا');
    }
    return PendingInventoryReceipt.fromJson(
      Map<String, dynamic>.from(decoded),
    );
  }

  Future<void> write(PendingInventoryReceipt operation) async {
    final preferences = await SharedPreferences.getInstance();
    final encoded = jsonEncode(operation.toJson());
    final saved = await preferences.setString(_key, encoded);
    if (!saved || preferences.getString(_key) != encoded) {
      throw StateError('تعذر حفظ عملية الاستلام محليًا');
    }
  }

  Future<void> clear() async {
    final preferences = await SharedPreferences.getInstance();
    final removed = await preferences.remove(_key);
    if (!removed && preferences.containsKey(_key)) {
      throw StateError('تعذر مسح عملية الاستلام المحفوظة');
    }
  }
}
