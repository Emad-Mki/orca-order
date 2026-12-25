import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order_draft.dart';
import 'package:orca_order/models/customer.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/repositories/local_repository.dart';
import 'package:orca_order/services/database_service.dart';

void main() {
  late AppDatabase database;
  late LocalRepository repository;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
    repository = LocalRepository(database);
  });

  tearDown(() async {
    await database.close();
  });

  test('saving refreshed products removes stale cache entries', () async {
    await repository.saveProducts([
      _product('old', price: 2),
      _product('updated', price: 3),
    ]);

    await repository.saveProducts([
      _product('updated', price: 4),
    ]);

    final products = await repository.getProducts();
    expect(products.map((product) => product.code), ['updated']);
    expect(products.single.price, 4);
  });

  test('saving refreshed customers replaces stale snapshot rows', () async {
    await repository.saveCustomers([
      Customer(id: 'old', name: 'Old'),
      Customer(id: 'current', name: 'Current'),
    ]);

    await repository.saveCustomers([
      Customer(id: 'current', name: 'Updated'),
    ]);

    final customers = await repository.getCustomers();
    expect(customers.map((customer) => customer.id), ['current']);
    expect(customers.single.name, 'Updated');
  });

  test('clearing product cache preserves account drafts', () async {
    await repository.saveProducts([_product('cached', price: 2)]);
    await repository.saveDraft(OrderDraft(
      customerId: 'customer-1',
      customerName: 'Customer',
      updatedAt: DateTime(2026),
      items: const [],
    ));
    await repository.clearProductCache();
    expect(await repository.getProducts(), isEmpty);
    expect(await repository.getAllDrafts(), hasLength(1));
  });

  test('saving a draft persists product snapshots in the draft items table',
      () async {
    final product = _product('snapshot-item', price: 7);
    await repository.saveDraft(OrderDraft(
      customerId: 'customer-1',
      customerName: 'Customer',
      updatedAt: DateTime(2026),
      items: [
        DraftItem(
          productCode: product.code,
          productName: product.name,
          unit: product.unit,
          quantity: 2,
          price: product.price,
          originalProduct: product,
        ),
      ],
    ));

    final drafts = await repository.getAllDrafts();
    expect(drafts.single.items.single.originalProduct?.code, product.code);
  });

  test('a corrupt draft does not hide valid drafts or delete saved data',
      () async {
    final goodId = await repository.saveDraft(OrderDraft(
      customerId: 'customer-1',
      customerName: 'Good',
      updatedAt: DateTime(2026),
      items: const [],
    ));
    final badId = await repository.saveDraft(OrderDraft(
      customerId: 'customer-2',
      customerName: 'Damaged',
      updatedAt: DateTime(2026),
      items: [
        DraftItem(
          productCode: 'P-1',
          productName: 'Item',
          unit: 'piece',
          quantity: 1,
          price: 2,
          originalProduct: _product('P-1', price: 2),
        ),
      ],
    ));
    await database.customStatement(
      "UPDATE order_draft_items SET product_data_json = '{invalid' WHERE draft_id = ?",
      [badId],
    );

    final drafts = await repository.getAllDrafts();
    expect(drafts.map((draft) => draft.id), [goodId]);
    expect(repository.lastDraftLoadWarning, contains('$badId'));
    expect(
      await (database.select(database.orderDrafts)
            ..where((row) => row.id.equals(badId)))
          .getSingleOrNull(),
      isNotNull,
    );
  });

  test('upgrades legacy draft items missing product_data_json', () async {
    await database.close();
    database = AppDatabase(
      NativeDatabase.memory(
        setup: (database) {
          database.execute('''
            CREATE TABLE order_drafts (
              id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
              environment TEXT NOT NULL,
              account_id TEXT NOT NULL,
              customer_id TEXT NOT NULL,
              customer_name TEXT NOT NULL,
              created_at INTEGER NOT NULL DEFAULT 0,
              updated_at INTEGER NOT NULL DEFAULT 0,
              note TEXT,
              status TEXT NOT NULL DEFAULT 'draft'
            )
          ''');
          database.execute('''
            CREATE TABLE order_draft_items (
              id INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT,
              draft_id INTEGER NOT NULL REFERENCES order_drafts(id) ON DELETE CASCADE,
              product_code TEXT NOT NULL,
              product_name TEXT NOT NULL,
              unit TEXT NOT NULL,
              quantity_micros INTEGER NOT NULL,
              price_micros INTEGER NOT NULL,
              note TEXT
            )
          ''');
          database.execute('PRAGMA user_version = 3');
        },
      ),
    );

    repository = LocalRepository(database);
    final product = _product('migrated-item', price: 5);
    await repository.saveDraft(OrderDraft(
      customerId: 'customer-1',
      customerName: 'Customer',
      updatedAt: DateTime(2026),
      items: [
        DraftItem(
          productCode: product.code,
          productName: product.name,
          unit: product.unit,
          quantity: 1,
          price: product.price,
          originalProduct: product,
        ),
      ],
    ));

    final drafts = await repository.getAllDrafts();
    expect(drafts.single.items.single.originalProduct?.code, product.code);
  });

  test('version 5 draft migration preserves rows and foreign keys', () async {
    await database.close();
    database = AppDatabase(NativeDatabase.memory(setup: (sql) {
      sql.execute('''
        CREATE TABLE order_drafts (
          id INTEGER PRIMARY KEY AUTOINCREMENT, environment TEXT NOT NULL,
          account_id TEXT NOT NULL, customer_id TEXT NOT NULL,
          customer_name TEXT NOT NULL, created_at INTEGER NOT NULL DEFAULT 0,
          updated_at INTEGER NOT NULL DEFAULT 0, note TEXT,
          status TEXT NOT NULL DEFAULT 'draft', currency TEXT NOT NULL DEFAULT 'USD',
          custom_title TEXT
        )
      ''');
      sql.execute('''
        CREATE TABLE order_draft_items (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          draft_id INTEGER NOT NULL REFERENCES order_drafts(id) ON DELETE CASCADE,
          product_code TEXT NOT NULL, product_name TEXT NOT NULL, unit TEXT NOT NULL,
          quantity_micros INTEGER NOT NULL, price_micros INTEGER NOT NULL,
          note TEXT, product_data_json TEXT
        )
      ''');
      sql.execute(
          "INSERT INTO order_drafts (id,environment,account_id,customer_id,customer_name) VALUES (7,'production','user','c','Customer')");
      sql.execute(
          "INSERT INTO order_draft_items (draft_id,product_code,product_name,unit,quantity_micros,price_micros) VALUES (7,'A','Item','piece',2000000,3000000)");
      sql.execute('PRAGMA user_version = 5');
    }));
    final rows = await database.select(database.orderDrafts).get();
    final items = await database.select(database.orderDraftItems).get();
    expect(rows.single.id, 7);
    expect(rows.single.clientRequestId, isNull);
    expect(items.single.draftId, 7);
    final fk = await database.customSelect('PRAGMA foreign_keys').getSingle();
    expect(fk.data.values.single, 1);
    expect(
        await database.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
  });
}

Product _product(String code, {required double price}) => Product(
      code: code,
      name: code,
      category: 'Category',
      origin: '',
      unit: 'piece',
      price: price,
    );
