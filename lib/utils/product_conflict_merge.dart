class ProductConflictMergeResult {
  const ProductConflictMergeResult({
    required this.values,
    required this.changedKeys,
    required this.conflictingKeys,
  });

  final Map<String, dynamic> values;
  final Set<String> changedKeys;
  final Set<String> conflictingKeys;
}

bool sameProductConflictValue(dynamic left, dynamic right) {
  final a = left?.toString().trim() ?? '';
  final b = right?.toString().trim() ?? '';
  final numberA = double.tryParse(a);
  final numberB = double.tryParse(b);
  if (numberA != null && numberB != null) return numberA == numberB;
  return a == b;
}

ProductConflictMergeResult mergeProductConflict({
  required Map<String, dynamic> original,
  required Map<String, dynamic> current,
  required Map<String, dynamic> proposed,
  Map<String, bool> useProposedForConflict = const {},
}) {
  final keys = {...original.keys, ...current.keys, ...proposed.keys};
  final merged = <String, dynamic>{};
  final changed = <String>{};
  final conflicts = <String>{};
  for (final key in keys) {
    final localChanged =
        !sameProductConflictValue(original[key], proposed[key]);
    final serverChanged =
        !sameProductConflictValue(original[key], current[key]);
    if (serverChanged ||
        !sameProductConflictValue(current[key], proposed[key])) {
      changed.add(key);
    }
    if (!localChanged) {
      merged[key] = current[key];
    } else if (!serverChanged ||
        sameProductConflictValue(current[key], proposed[key])) {
      merged[key] = proposed[key];
    } else {
      conflicts.add(key);
      merged[key] =
          useProposedForConflict[key] == true ? proposed[key] : current[key];
    }
  }
  return ProductConflictMergeResult(
    values: merged,
    changedKeys: changed,
    conflictingKeys: conflicts,
  );
}
