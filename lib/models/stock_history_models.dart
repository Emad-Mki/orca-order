/// حركة مخزون واحدة لمادة (من سجل stock_history)
class StockMovement {
  final String movementId;
  final String type;
  final double delta;
  final String referenceId;
  final String note;
  final String createdBy;
  final DateTime? createdAt;
  final double? previousQuantity;
  final double? nextQuantity;

  const StockMovement({
    required this.movementId,
    required this.type,
    required this.delta,
    required this.referenceId,
    required this.note,
    required this.createdBy,
    this.createdAt,
    this.previousQuantity,
    this.nextQuantity,
  });

  bool get isIncrease => delta > 0;

  factory StockMovement.fromJson(Map<String, dynamic> json) {
    return StockMovement(
      movementId: json['movement_id']?.toString() ?? '',
      type: json['type']?.toString() ?? '',
      delta: _numOf(json['delta']) ?? 0,
      referenceId: json['reference_id']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      createdBy: json['created_by']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      previousQuantity: _numOf(json['previous_quantity']),
      nextQuantity: _numOf(json['next_quantity']),
    );
  }
}

/// صفحة من سجل حركات مادة
class StockHistoryPage {
  final String code;
  final List<StockMovement> items;
  final int total;
  final int page;
  final bool hasMore;

  const StockHistoryPage({
    required this.code,
    required this.items,
    required this.total,
    required this.page,
    required this.hasMore,
  });

  factory StockHistoryPage.fromJson(
    Map<String, dynamic> json, {
    required String expectedCode,
  }) {
    final code = json['code']?.toString().trim() ?? '';
    if (code.isEmpty || code != expectedCode.trim()) {
      throw const FormatException('رمز المادة في استجابة السجل غير مطابق');
    }

    final page = _intOf(json['page']);
    if (page == null || page < 1) {
      throw const FormatException('رقم الصفحة في استجابة السجل غير صالح');
    }

    final rows = json['items'];
    if (rows is! List) {
      throw const FormatException('قائمة حركات المخزون غير صالحة');
    }
    final items = <StockMovement>[];
    for (final row in rows) {
      if (row is! Map) {
        throw const FormatException('إحدى حركات المخزون غير صالحة');
      }
      final movementJson = Map<String, dynamic>.from(row);
      final movementId = movementJson['movement_id']?.toString().trim() ?? '';
      final delta = _numOf(movementJson['delta']);
      if (movementId.isEmpty || delta == null || !delta.isFinite) {
        throw const FormatException(
          'معرّف الحركة أو فرق الكمية في استجابة المخزون غير صالح',
        );
      }
      items.add(StockMovement.fromJson(movementJson));
    }

    return StockHistoryPage(
      code: code,
      items: items,
      total: int.tryParse(json['total']?.toString() ?? '') ?? 0,
      page: page,
      hasMore: json['has_more'] == true,
    );
  }
}

int? _intOf(dynamic value) {
  if (value is int) return value;
  if (value is num && value.isFinite && value == value.roundToDouble()) {
    return value.toInt();
  }
  return int.tryParse(value?.toString() ?? '');
}

double? _numOf(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().replaceAll(',', '.'));
}
