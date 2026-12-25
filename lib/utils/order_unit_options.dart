class OrderUnitOption {
  final String unit;
  final double factor;

  const OrderUnitOption({required this.unit, required this.factor});
}

List<OrderUnitOption> buildOrderUnitOptions({
  required String selectedUnit,
  required double? selectedFactor,
  String? unit1,
  String? unit2,
  double? factor2,
  String? unit3,
  double? factor3,
}) {
  final factorsByUnit = <String, double>{};

  void add(String? unit, double? factor) {
    final normalizedUnit = unit?.trim() ?? '';
    if (normalizedUnit.isNotEmpty &&
        factor != null &&
        factor.isFinite &&
        factor > 0) {
      factorsByUnit.putIfAbsent(normalizedUnit, () => factor);
    }
  }

  final hasBaseUnit = unit1?.trim().isNotEmpty == true;
  final baseUnit = hasBaseUnit ? unit1!.trim() : selectedUnit.trim();
  add(baseUnit, hasBaseUnit ? 1 : selectedFactor);
  add(unit2, factor2);
  add(unit3, factor3);

  final normalizedSelectedUnit = selectedUnit.trim();
  if (normalizedSelectedUnit.isNotEmpty &&
      !factorsByUnit.containsKey(normalizedSelectedUnit)) {
    add(normalizedSelectedUnit, selectedFactor);
  }

  return factorsByUnit.entries
      .map((entry) => OrderUnitOption(unit: entry.key, factor: entry.value))
      .toList(growable: false);
}
