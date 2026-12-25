import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/order_unit_options.dart';

void main() {
  test('builds only configured units and updates their conversion factors', () {
    final options = buildOrderUnitOptions(
      selectedUnit: 'box',
      selectedFactor: 12,
      unit1: 'piece',
      unit2: 'box',
      factor2: 12,
      unit3: 'case',
      factor3: 144,
    );

    expect(
      options.map((option) => (option.unit, option.factor)).toList(),
      [('piece', 1.0), ('box', 12.0), ('case', 144.0)],
    );
  });

  test('ignores invalid conversion factors and retains a valid historical unit',
      () {
    final options = buildOrderUnitOptions(
      selectedUnit: 'legacy pack',
      selectedFactor: 6,
      unit1: 'piece',
      unit2: 'box',
      factor2: double.infinity,
      unit3: 'case',
      factor3: -2,
    );

    expect(
      options.map((option) => (option.unit, option.factor)).toList(),
      [('piece', 1.0), ('legacy pack', 6.0)],
    );
  });

  test('preserves selected-unit factor when base-unit metadata is absent', () {
    final options = buildOrderUnitOptions(
      selectedUnit: 'box',
      selectedFactor: 12,
      unit2: 'case',
      factor2: 24,
    );

    expect(
      options.map((option) => (option.unit, option.factor)).toList(),
      [('box', 12.0), ('case', 24.0)],
    );
  });
}
