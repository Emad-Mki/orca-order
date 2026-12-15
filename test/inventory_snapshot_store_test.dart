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
