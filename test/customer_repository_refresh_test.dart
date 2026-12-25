import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/customer.dart';
import 'package:orca_order/repositories/customer_repository.dart';
import 'package:orca_order/repositories/local_repository.dart';
import 'package:orca_order/services/database_service.dart';

void main() {
  late AppDatabase database;

  setUp(() {
    database = AppDatabase(NativeDatabase.memory());
  });

  tearDown(() async {
    await database.close();
  });

  test('cache miss still allows a server refresh with no cached rows',
      () async {
    var fetched = false;
    final repository = CustomerRepository(
      db: database,
      fetchCustomers: () async {
        fetched = true;
        return {
          'customers': [
            {'customer_id': 'server', 'full_name': 'Server customer'},
          ],
        };
      },
    );

    final result = await repository.getCustomers(forceRefresh: true);

    expect(fetched, isTrue);
    expect(result.single.id, 'server');
    expect(repository.lastDataSource, CustomerDataSource.server);
  });

  test('failed server refresh reports its cached fallback explicitly',
      () async {
    final local = LocalRepository(database);
    await local.saveCustomers([Customer(id: 'cached', name: 'Cached')]);
    final repository = CustomerRepository(
      db: database,
      fetchCustomers: () async => throw StateError('offline'),
    );

    await expectLater(
      repository.getCustomers(forceRefresh: true),
      throwsA(
        isA<CustomerRefreshException>().having(
          (error) => error.cachedCustomers.single.id,
          'cached customer id',
          'cached',
        ),
      ),
    );
    expect(repository.lastRefreshError, contains('offline'));
  });

  test('failed server refresh without cache is not reported as empty success',
      () async {
    final repository = CustomerRepository(
      db: database,
      fetchCustomers: () async => throw StateError('offline'),
    );

    await expectLater(
      repository.getCustomers(),
      throwsA(isA<CustomerRefreshException>()),
    );
  });

  test('malformed server customer response is rejected', () async {
    final repository = CustomerRepository(
      db: database,
      fetchCustomers: () async => {'customers': 'not-a-list'},
    );

    await expectLater(
      repository.getCustomers(forceRefresh: true),
      throwsA(isA<CustomerRefreshException>()),
    );
    expect(repository.lastRefreshError, contains('استجابة قائمة العملاء'));
  });
}
