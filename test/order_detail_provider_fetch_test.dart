import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order.dart';
import 'package:orca_order/providers/order_detail_provider.dart';
import 'package:orca_order/repositories/order_repository.dart';

class _DeferredOrderRepository extends OrderRepository {
  final List<Completer<Order?>> requests = [];

  @override
  Future<Order?> getCachedOrderDetails(String orderId) async => null;

  @override
  Future<Order?> getOrderDetails(String orderId) {
    final request = Completer<Order?>();
    requests.add(request);
    return request.future;
  }
}

Order _order(String id) => Order(
      orderId: id,
      orderNumber: id,
      customerId: 'customer-1',
      customerName: 'Customer',
      status: 'pending',
      currency: 'USD',
    );

void main() {
  test('loading another order clears the previous order and null stays empty',
      () async {
    final repository = _DeferredOrderRepository();
    final provider = OrderDetailProvider(repository);

    final firstLoad = provider.fetchOrderDetails('order-a');
    await Future<void>.delayed(Duration.zero);
    repository.requests[0].complete(_order('order-a'));
    await firstLoad;
    expect(provider.currentOrder?.orderId, 'order-a');

    final secondLoad = provider.fetchOrderDetails('order-b');
    expect(provider.currentOrder, isNull);
    await Future<void>.delayed(Duration.zero);
    repository.requests[1].complete(null);
    await secondLoad;

    expect(provider.currentOrder, isNull);
    expect(provider.items, isEmpty);
    expect(provider.isLoading, isFalse);
    provider.dispose();
  });

  test('reset invalidates in-flight request and allows a fresh same-id load',
      () async {
    final repository = _DeferredOrderRepository();
    final provider = OrderDetailProvider(repository);

    final oldLoad = provider.fetchOrderDetails('order-a');
    await Future<void>.delayed(Duration.zero);
    provider.reset();
    final newLoad = provider.fetchOrderDetails('order-a');
    await Future<void>.delayed(Duration.zero);
    expect(repository.requests, hasLength(2));

    repository.requests[0].complete(_order('order-a'));
    await oldLoad;
    expect(provider.currentOrder, isNull);
    expect(provider.isLoading, isTrue);

    repository.requests[1].complete(_order('order-a'));
    await newLoad;
    expect(provider.currentOrder?.orderId, 'order-a');
    expect(provider.isLoading, isFalse);
    provider.dispose();
  });
}
