import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:orca_order/services/inventory_receipt_draft_store.dart';
import 'package:orca_order/screens/inventory_receipts_screen.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  InventoryReceiptDraftStore store({
    String user = 'warehouse-1',
    String role = 'warehouse',
  }) =>
      InventoryReceiptDraftStore(
        session: {'user_id': user, 'role': role, 'warehouse_id': 'north'},
        environment: 'test',
      );

  test('persists and restores the exact pending receipt payload', () async {
    final pending = PendingInventoryReceipt(
      requestId: 'request-receipt-1',
      code: 'P-1',
      name: 'Product',
      unit: 'box',
      quantity: 2.5,
      note: 'Invoice 1',
      status: 'uncertain',
    );

    await store().write(pending);

    expect(await store(user: 'warehouse-2').read(), isNull);
    final restored = await store(user: 'warehouse-1').read();
    expect(restored?.requestId, pending.requestId);
    expect(restored?.code, pending.code);
    expect(restored?.name, pending.name);
    expect(restored?.unit, pending.unit);
    expect(restored?.quantity, pending.quantity);
    expect(restored?.note, pending.note);
    expect(restored?.status, pending.status);

    await store().clear();
    expect(await store().read(), isNull);
  });

  test('rejects malformed or non-finite pending operation data', () async {
    final preferences = await SharedPreferences.getInstance();
    final draftStore = store();
    final pending = PendingInventoryReceipt(
      requestId: 'request-receipt-1',
      code: 'P-1',
      name: 'Product',
      unit: 'box',
      quantity: 2.5,
      note: 'Invoice 1',
      status: 'uncertain',
    );
    await draftStore.write(pending);
    final key = preferences.getKeys().single;
    await preferences.setString(
      key,
      jsonEncode({...pending.toJson(), 'quantity': 'Infinity'}),
    );

    await expectLater(draftStore.read(), throwsFormatException);
  });

  test('goods receipt retry preserves the saved request id', () {
    final pending = PendingInventoryReceipt(
      requestId: 'request-receipt-retry',
      code: 'P-1',
      name: 'Product',
      unit: 'box',
      quantity: 2,
      note: '',
      status: 'uncertain',
    );

    expect(
      inventoryGoodsReceiptRequestId(pending),
      'request-receipt-retry',
    );
  });

  test('persists a receipt that requires reconciliation', () async {
    final pending = PendingInventoryReceipt(
      requestId: 'request-receipt-reconcile',
      code: 'P-1',
      name: 'Product',
      unit: 'box',
      quantity: 2,
      note: '',
      status: 'reconciliation_required',
    );
    await store().write(pending);
    final restored = await store().read();
    expect(restored?.status, 'reconciliation_required');
    expect(restored?.requestId, pending.requestId);
  });
}
