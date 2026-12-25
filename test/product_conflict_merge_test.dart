import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/product_conflict_merge.dart';

void main() {
  test('merges independent server and local field changes', () {
    final result = mergeProductConflict(
      original: {'name': 'Bolt', 'display_price': 10, 'notes': 'Old'},
      current: {'name': 'Bolt updated', 'display_price': 10, 'notes': 'Old'},
      proposed: {'name': 'Bolt', 'display_price': 12, 'notes': 'Old'},
    );

    expect(result.values, {
      'name': 'Bolt updated',
      'display_price': 12,
      'notes': 'Old',
    });
    expect(result.changedKeys, containsAll(['name', 'display_price']));
    expect(result.conflictingKeys, isEmpty);
  });

  test('keeps server value for overlapping edits unless admin selects local',
      () {
    final original = {'name': 'Bolt'};
    final current = {'name': 'Bolt current'};
    final proposed = {'name': 'Bolt proposed'};

    final conservative = mergeProductConflict(
      original: original,
      current: current,
      proposed: proposed,
    );
    expect(conservative.values['name'], 'Bolt current');
    expect(conservative.conflictingKeys, {'name'});

    final authorized = mergeProductConflict(
      original: original,
      current: current,
      proposed: proposed,
      useProposedForConflict: const {'name': true},
    );
    expect(authorized.values['name'], 'Bolt proposed');
  });

  test(
      'treats equivalent numeric encodings and matching concurrent edits alike',
      () {
    final result = mergeProductConflict(
      original: {'price': '10.0'},
      current: {'price': 12},
      proposed: {'price': '12.00'},
    );

    expect(result.values['price'], '12.00');
    expect(result.conflictingKeys, isEmpty);
  });
}
