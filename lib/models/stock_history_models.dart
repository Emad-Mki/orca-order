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

  factory StockHistoryPage.fromJson(Map<String, dynamic> json) {
    final rows = json['items'];
    return StockHistoryPage(
      code: json['code']?.toString() ?? '',
      items: rows is List
          ? rows
              .whereType<Map>()
              .map((e) => StockMovement.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      total: int.tryParse(json['total']?.toString() ?? '') ?? 0,
      page: int.tryParse(json['page']?.toString() ?? '') ?? 1,
      hasMore: json['has_more'] == true,
    );
  }
}

double? _numOf(dynamic value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().replaceAll(',', '.'));
}
