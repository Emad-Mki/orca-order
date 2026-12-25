import 'product.dart';

double _toDouble(dynamic value, [double fallback = 0]) {
  if (value == null) return fallback;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().replaceAll(',', '.')) ?? fallback;
}

int _toInt(dynamic value, [int fallback = 0]) {
  if (value == null) return fallback;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString()) ?? fallback;
}

Map<String, dynamic> _asMap(dynamic value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  return <String, dynamic>{};
}

List<Map<String, dynamic>> _asMapList(dynamic value) {
  if (value is! List) return const [];
  return value
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
}

/// حالة المخزون كما يحسبها الخادم
enum StockStatus {
  out,
  low,
  ok;

  static StockStatus parse(dynamic value) {
    switch (value?.toString()) {
      case 'out':
        return StockStatus.out;
      case 'low':
        return StockStatus.low;
      default:
        return StockStatus.ok;
    }
  }
}

/// ملخص أعلى الشاشة
class StockSummary {
  final int totalProducts;
  final int outOfStock;
  final int lowStock;
  final int reservedProducts;

  const StockSummary({
    this.totalProducts = 0,
    this.outOfStock = 0,
    this.lowStock = 0,
    this.reservedProducts = 0,
  });

  static const empty = StockSummary();

  factory StockSummary.fromJson(Map<String, dynamic> json) {
    return StockSummary(
      totalProducts: _toInt(json['total_products']),
      outOfStock: _toInt(json['out_of_stock']),
      lowStock: _toInt(json['low_stock']),
      reservedProducts: _toInt(json['reserved_products']),
    );
  }
}

/// القاعدة نفسها المستخدمة في Code.gs (_isLowStock_):
/// إذا وُجد حد أدنى: المتاح <= الحد، وإلا: المتاح < 20.
bool isLowStock(double available, double minimum) {
  if (available <= 0) return false;
  if (minimum > 0) return available <= minimum;
  return available < 20;
}

/// مادة في صفحة المخزون = بيانات المنتج + حالة المخزون
class StockItem {
  final Product product;
  final StockStatus status;

  const StockItem({required this.product, required this.status});

  String get code => product.code;
  String get name => product.name;
  double get quantity => product.quantity;
  double get reserved => product.reservedQuantity;
  double get available => product.quantity - product.reservedQuantity;
  double get minimumStock => product.minimumStock;
  int get version => product.version;

  factory StockItem.fromJson(Map<String, dynamic> json) {
    return StockItem(
      product: Product.fromJson(json),
      status: StockStatus.parse(json['stock_status']),
    );
  }
}

/// صفحة من نتائج المخزون
class StockPage {
  final List<StockItem> items;
  final int total;
  final int page;
  final int pageSize;
  final bool hasMore;
  final StockSummary summary;

  const StockPage({
    required this.items,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.hasMore,
    required this.summary,
  });

  factory StockPage.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return StockPage(
      items: rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((e) => StockItem.fromJson(Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      total: _toInt(json['total']),
      page: _toInt(json['page'], 1),
      pageSize: _toInt(json['page_size'], 50),
      hasMore: json['has_more'] == true,
      summary: StockSummary.fromJson(_asMap(json['summary'])),
    );
  }
}

enum StockOperation {
  set,
  add,
  subtract;

  String get wire => name;

  String get labelAr {
    switch (this) {
      case StockOperation.set:
        return 'تعيين كمية';
      case StockOperation.add:
        return 'إضافة';
      case StockOperation.subtract:
        return 'خصم';
    }
  }

  static StockOperation parse(dynamic value) {
    switch (value?.toString()) {
      case 'add':
        return StockOperation.add;
      case 'subtract':
        return StockOperation.subtract;
      default:
        return StockOperation.set;
    }
  }

  static StockOperation parseDraft(dynamic value) {
    switch (value?.toString()) {
      case 'set':
        return StockOperation.set;
      case 'add':
        return StockOperation.add;
      case 'subtract':
        return StockOperation.subtract;
      default:
        throw FormatException('Unknown stock operation: $value');
    }
  }
}

/// سطر في سلة التعديلات المحلية (مسودة)
class StockDraftLine {
  final String code;
  final String name;
  final StockOperation operation;
  final double quantity;
  final String reason;
  final double baseQuantity;
  final int expectedVersion;
  final String targetField;

  const StockDraftLine({
    required this.code,
    required this.name,
    required this.operation,
    required this.quantity,
    required this.reason,
    required this.baseQuantity,
    required this.expectedVersion,
    this.targetField = 'physical_quantity',
  });

  /// الكمية الناتجة عن هذا السطر على الواجهة (تقديرية، الخادم هو المرجع)
  double get resultingQuantity {
    switch (operation) {
      case StockOperation.set:
        return quantity;
      case StockOperation.add:
        return baseQuantity + quantity;
      case StockOperation.subtract:
        return baseQuantity - quantity;
    }
  }

  double get delta => resultingQuantity - baseQuantity;

  StockDraftLine copyWith({
    StockOperation? operation,
    double? quantity,
    String? reason,
    String? targetField,
  }) {
    return StockDraftLine(
      code: code,
      name: name,
      operation: operation ?? this.operation,
      quantity: quantity ?? this.quantity,
      reason: reason ?? this.reason,
      baseQuantity: baseQuantity,
      expectedVersion: expectedVersion,
      targetField: targetField ?? this.targetField,
    );
  }

  /// الصيغة المرسلة للخادم داخل items
  Map<String, dynamic> toRequestItem() => {
        'code': code,
        'operation': operation.wire,
        'quantity': quantity,
        'base_quantity': baseQuantity,
        'expected_version': expectedVersion,
        'reason': reason,
        'target_field': targetField,
      };

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'operation': operation.wire,
        'quantity': quantity,
        'reason': reason,
        'base_quantity': baseQuantity,
        'expected_version': expectedVersion,
        'target_field': targetField,
      };

  factory StockDraftLine.fromJson(Map<String, dynamic> json) {
    String requiredText(String key) {
      final value = json[key]?.toString().trim() ?? '';
      if (value.isEmpty) throw FormatException('Missing stock draft $key');
      return value;
    }

    double requiredFiniteNumber(String key) {
      final value = json[key];
      final parsed =
          value is num ? value.toDouble() : double.tryParse('$value');
      if (parsed == null || !parsed.isFinite) {
        throw FormatException('Invalid stock draft $key');
      }
      return parsed;
    }

    final version = json['expected_version'];
    if (version is! int || version < 0) {
      throw const FormatException('Invalid stock draft expected_version');
    }

    return StockDraftLine(
      code: requiredText('code'),
      name: requiredText('name'),
      operation: StockOperation.parseDraft(json['operation']),
      quantity: requiredFiniteNumber('quantity'),
      reason: requiredText('reason'),
      baseQuantity: requiredFiniteNumber('base_quantity'),
      expectedVersion: version,
      targetField: json['target_field']?.toString() ?? 'physical_quantity',
    );
  }
}

/// خطأ تحقق لعنصر في الدفعة
class StockBatchError {
  final int index;
  final String code;
  final String? name;
  final String message;

  const StockBatchError({
    required this.index,
    required this.code,
    this.name,
    required this.message,
  });

  factory StockBatchError.fromJson(Map<String, dynamic> json) {
    return StockBatchError(
      index: _toInt(json['index']),
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString(),
      message: json['message']?.toString() ?? '',
    );
  }
}

/// تعارض إصدار: تغيّرت المادة على الخادم بعد بدء التعديل
class StockBatchConflict {
  final int index;
  final String code;
  final String name;
  final int expectedVersion;
  final int serverVersion;
  final double serverQuantity;

  const StockBatchConflict({
    required this.index,
    required this.code,
    required this.name,
    required this.expectedVersion,
    required this.serverVersion,
    required this.serverQuantity,
  });

  factory StockBatchConflict.fromJson(Map<String, dynamic> json) {
    return StockBatchConflict(
      index: _toInt(json['index']),
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      expectedVersion: _toInt(json['expected_version']),
      serverVersion: _toInt(json['server_version']),
      serverQuantity: _toDouble(json['server_quantity']),
    );
  }
}

/// مادة طُبّقت فعلاً على الخادم
class StockAppliedLine {
  final int index;
  final String code;
  final String name;
  final StockOperation operation;
  final double quantity;
  final double previousQuantity;
  final double nextQuantity;
  final double delta;

  const StockAppliedLine({
    required this.index,
    required this.code,
    required this.name,
    required this.operation,
    required this.quantity,
    required this.previousQuantity,
    required this.nextQuantity,
    required this.delta,
  });

  factory StockAppliedLine.fromJson(Map<String, dynamic> json) {
    return StockAppliedLine(
      index: _toInt(json['index']),
      code: json['code']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      operation: StockOperation.parse(json['operation']),
      quantity: _toDouble(json['quantity']),
      previousQuantity: _toDouble(json['previous_quantity']),
      nextQuantity: _toDouble(json['next_quantity']),
      delta: _toDouble(json['delta']),
    );
  }
}

/// نتيجة إرسال أو اعتماد دفعة
class StockBatchOutcome {
  final bool success;
  final String status;
  final String batchId;
  final List<StockBatchError> errors;
  final List<StockBatchConflict> conflicts;
  final List<StockAppliedLine> applied;
  final bool duplicate;

  const StockBatchOutcome({
    required this.success,
    required this.status,
    required this.batchId,
    required this.errors,
    required this.conflicts,
    required this.applied,
    this.duplicate = false,
  });

  bool get isPending => status == 'pending';
  bool get hasConflicts => conflicts.isNotEmpty;

  factory StockBatchOutcome.fromJson(Map<String, dynamic> json) {
    return StockBatchOutcome(
      success: json['success'] == true,
      status: json['status']?.toString() ?? '',
      batchId: json['batch_id']?.toString() ?? '',
      errors: _asMapList(json['errors']).map(StockBatchError.fromJson).toList(),
      conflicts: _asMapList(json['conflicts'])
          .map(StockBatchConflict.fromJson)
          .toList(),
      applied:
          _asMapList(json['applied']).map(StockAppliedLine.fromJson).toList(),
      duplicate: json['duplicate'] == true,
    );
  }
}

/// سجل دفعة في قائمة الدفعات
class StockBatchRecord {
  final String batchId;
  final String requestId;
  final String status;
  final String requestedBy;
  final String requestedByName;
  final String requestedRole;
  final String note;
  final int itemCount;
  final String conflictPolicy;
  final List<Map<String, dynamic>> items;
  final DateTime? createdAt;
  final String decidedBy;
  final DateTime? decidedAt;
  final String decisionNote;

  const StockBatchRecord({
    required this.batchId,
    required this.requestId,
    required this.status,
    required this.requestedBy,
    required this.requestedByName,
    required this.requestedRole,
    required this.note,
    required this.itemCount,
    required this.conflictPolicy,
    required this.items,
    this.createdAt,
    this.decidedBy = '',
    this.decidedAt,
    this.decisionNote = '',
  });

  bool get isPending => status == 'pending';

  factory StockBatchRecord.fromJson(Map<String, dynamic> json) {
    return StockBatchRecord(
      batchId: json['batch_id']?.toString() ?? '',
      requestId: json['request_id']?.toString() ?? '',
      status: json['status']?.toString() ?? '',
      requestedBy: json['requested_by']?.toString() ?? '',
      requestedByName: json['requested_by_name']?.toString() ?? '',
      requestedRole: json['requested_role']?.toString() ?? '',
      note: json['note']?.toString() ?? '',
      itemCount: _toInt(json['item_count']),
      conflictPolicy: json['conflict_policy']?.toString() ?? 'abort',
      items: _asMapList(json['items']),
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
      decidedBy: json['decided_by']?.toString() ?? '',
      decidedAt: DateTime.tryParse(json['decided_at']?.toString() ?? ''),
      decisionNote: json['decision_note']?.toString() ?? '',
    );
  }
}

/// صفحة من قائمة الدفعات
class StockBatchPage {
  final List<StockBatchRecord> items;
  final int total;
  final int page;
  final bool hasMore;

  const StockBatchPage({
    required this.items,
    required this.total,
    required this.page,
    required this.hasMore,
  });

  factory StockBatchPage.fromJson(Map<String, dynamic> json) {
    return StockBatchPage(
      items: _asMapList(json['items']).map(StockBatchRecord.fromJson).toList(),
      total: _toInt(json['total']),
      page: _toInt(json['page'], 1),
      hasMore: json['has_more'] == true,
    );
  }
}
