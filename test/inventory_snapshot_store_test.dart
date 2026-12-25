import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:orca_order/services/inventory_snapshot_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('snapshots are scoped to identity, role, location, and resource',
      () async {
    final first = InventorySnapshotStore(
      session: {
        'user_id': 'user-a',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements',
    );
    final otherAccount = InventorySnapshotStore(
      session: {
        'user_id': 'user-b',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements',
    );
    await first.write([
      {'code': 'P-1'},
    ]);

    expect((await first.read())?.data, [
      {'code': 'P-1'},
    ]);
    expect(await otherAccount.read(), isNull);
  });

  test('structured scopes do not collide after sanitization would collide',
      () async {
    final slashScope = InventorySnapshotStore(
      session: {
        'user_id': 'user/a',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements/a',
    );
    final underscoreScope = InventorySnapshotStore(
      session: {
        'user_id': 'user_a',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements_a',
    );
    final slashResource = InventorySnapshotStore(
      session: {
        'user_id': 'resource-user',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements/a',
    );
    final underscoreResource = InventorySnapshotStore(
      session: {
        'user_id': 'resource-user',
        'role': 'warehouse',
        'warehouse_id': 'north',
      },
      resource: 'movements_a',
    );

    await slashScope.write({'marker': 'slash'});
    await underscoreScope.write({'marker': 'underscore'});
    await slashResource.write({'marker': 'slash resource'});
    await underscoreResource.write({'marker': 'underscore resource'});

    expect((await slashScope.read())?.data, {'marker': 'slash'});
    expect((await underscoreScope.read())?.data, {'marker': 'underscore'});
    expect((await slashResource.read())?.data, {'marker': 'slash resource'});
    expect((await underscoreResource.read())?.data,
        {'marker': 'underscore resource'});
    await InventorySnapshotStore.purgeForSession({'user_id': 'user/a'});
    expect(await slashScope.read(), isNull);
    expect((await underscoreScope.read())?.data, {'marker': 'underscore'});
  });

  test('expired snapshots are removed and session purge clears scoped data',
      () async {
    final store = InventorySnapshotStore(
      session: {'user_id': 'user-a', 'role': 'warehouse'},
      resource: 'movements',
    );
    await store.write(
      {'items': []},
      updatedAt: DateTime.now().subtract(const Duration(days: 31)),
    );
    expect(await store.read(), isNull);

    await store.write({'items': []});
    await InventorySnapshotStore.purgeForSession(
      {'user_id': 'user-a'},
    );
    expect(await store.read(), isNull);
  });
}
