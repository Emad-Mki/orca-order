import 'dart:async';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order.dart';
import 'package:orca_order/models/order_item.dart';
import 'package:orca_order/models/user.dart';
import 'package:orca_order/providers/auth_provider.dart';
import 'package:orca_order/providers/order_detail_provider.dart';
import 'package:orca_order/repositories/auth_repository.dart';
import 'package:orca_order/repositories/order_repository.dart';
import 'package:orca_order/screens/order_pricing_screen.dart';
import 'package:orca_order/services/database_service.dart';
import 'package:provider/provider.dart';

class _DelayedOrderRepository extends OrderRepository {
  final Completer<Order?> order = Completer<Order?>();

  @override
  Future<Order?> getCachedOrderDetails(String orderId) async => null;

  @override
  Future<Order?> getOrderDetails(String orderId) => order.future;
}

class _FailedPricingRepository extends OrderRepository {
  @override
  Future<Order?> getCachedOrderDetails(String orderId) async => null;

  @override
  Future<Order?> getOrderDetails(String orderId) async => Order(
        orderId: orderId,
        orderNumber: 'ORD-1',
        customerId: 'CUSTOMER-1',
        customerName: 'Customer',
        status: 'pending',
        currency: 'USD',
        items: [
          OrderItem(
            itemId: 'ITEM-1',
            code: 'P1',
            name: 'Product',
            unit: 'piece',
            quantityRequested: 2,
            quantityApproved: 2,
            quantityPrepared: 0,
            priceOffer: 10,
            defaultPrice: 10,
            finalPrice: 10,
            currency: 'USD',
            status: 'available',
            stockAvailable: 10,
          ),
        ],
      );

  @override
  Future<bool> saveOrderPricing({
    required String orderId,
    required List<Map<String, dynamic>> items,
    double? subtotal,
    double? total,
    String? discountInput,
    String? discountReason,
    String? notes,
    bool submitForCustomer = false,
    Map<String, dynamic>? extraParams,
  }) async =>
      false;
}

void main() {
  testWidgets('pricing submission stays disabled until order details load',
      (tester) async {
    final database = AppDatabase(NativeDatabase.memory());
    final repository = _DelayedOrderRepository();
    final provider = OrderDetailProvider(repository);
    addTearDown(database.close);
    addTearDown(provider.dispose);

    final order = Order(
      orderId: 'ORDER-1',
      orderNumber: 'ORD-1',
      customerId: 'CUSTOMER-1',
      customerName: 'Customer',
      status: 'pending',
      currency: 'USD',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          Provider<AppDatabase>.value(value: database),
          ChangeNotifierProvider<OrderDetailProvider>.value(value: provider),
        ],
        child: MaterialApp(home: OrderPricingScreen(order: order)),
      ),
    );
    await tester.pump();

    final submitButton = find.widgetWithText(
      ElevatedButton,
      'اعتماد وإرسال للزبون',
    );
    expect(submitButton, findsOneWidget);
    expect(tester.widget<ElevatedButton>(submitButton).onPressed, isNull);

    repository.order.complete(order.copyWith(items: []));
    await tester.pumpAndSettle();

    expect(tester.widget<ElevatedButton>(submitButton).onPressed, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a false repository save is not reflected as local success',
      (tester) async {
    final provider = OrderDetailProvider(_FailedPricingRepository());
    final authProvider = AuthProvider(AuthRepository())
      ..updateUser(User(
        id: 'STAFF-1',
        username: 'staff',
        name: 'Staff',
        role: 'accountant',
      ));
    addTearDown(provider.dispose);
    addTearDown(authProvider.dispose);
    await provider.fetchOrderDetails('ORDER-1');
    late BuildContext testContext;

    await tester.pumpWidget(
      ChangeNotifierProvider<AuthProvider>.value(
        value: authProvider,
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              testContext = context;
              return const SizedBox.shrink();
            },
          ),
        ),
      ),
    );

    final saved = await provider.savePricing(
      context: testContext,
      expectedOrderId: 'ORDER-1',
      items: provider.items,
      discountInput: '',
    );

    expect(saved, isFalse);
    expect(provider.items.single.finalPrice, 10);
    expect(provider.errorMessage, contains('رفض المستودع'));
    expect(provider.isLoading, isFalse);
  });
}
