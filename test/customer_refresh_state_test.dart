import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/customer.dart';
import 'package:orca_order/providers/customer_provider.dart';
import 'package:orca_order/repositories/customer_repository.dart';

class _FakeCustomerRepository extends CustomerRepository {
  bool? lastForceRefresh;
  bool paymentRecorded = false;
  bool failRefresh = false;

  @override
  Future<List<Customer>> getCustomers({bool forceRefresh = false}) async {
    lastForceRefresh = forceRefresh;
    if (forceRefresh) {
      if (failRefresh) {
        throw CustomerRefreshException(
          cachedCustomers: [
            Customer(id: 'customer-1', name: 'Cached', balance: 100),
          ],
          cause: Exception('offline'),
        );
      }
      return [Customer(id: 'customer-1', name: 'Updated', balance: 75)];
    }
    return [Customer(id: 'customer-1', name: 'Cached', balance: 100)];
  }

  @override
  Future<void> recordPayment(String customerId, double amount,
      {required String clientRequestId, String? notes}) async {
    paymentRecorded = true;
  }
}

void main() {
  test('recording a payment forces fresh customer data', () async {
    final repository = _FakeCustomerRepository();
    final provider = CustomerProvider(repository);

    await provider.fetchCustomers();
    expect(provider.customers.single.balance, 100);

    final success = await provider.recordPayment(
      'customer-1',
      25,
      clientRequestId: 'customer-payment-0001',
    );

    expect(success, isTrue);
    expect(repository.paymentRecorded, isTrue);
    expect(repository.lastForceRefresh, isTrue);
    expect(provider.selectedCustomer?.balance, 75);
    expect(provider.customers.single.balance, 75);
    provider.dispose();
  });

  test('failed forced refresh preserves cached data and exposes a warning',
      () async {
    final repository = _FakeCustomerRepository()..failRefresh = true;
    final provider = CustomerProvider(repository);

    await provider.fetchCustomers();
    await provider.fetchCustomers(forceRefresh: true);

    expect(provider.customers.single.name, 'Cached');
    expect(provider.errorMessage, contains('نسخة محفوظة'));
    provider.dispose();
  });
}
