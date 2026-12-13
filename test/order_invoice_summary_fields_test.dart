import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order.dart';

void main() {
  test('customer invoice summary values survive parsing and serialization', () {
    final order = Order.fromJson({
      'order_id': 'order-1',
      'customer_id': 'customer-1',
      'customer_name': 'Customer',
      'status': 'priced',
      'currency': 'SYP',
      'currency_decimals': 0,
      'invoice_subtotal': 1250,
      'invoice_discount': 150,
      'invoice_net_total': 1100,
    });

    expect(order.invoiceSubtotal, 1250);
    expect(order.invoiceDiscount, 150);
    expect(order.invoiceNetTotal, 1100);
    expect(Order.fromJson(order.toJson()).invoiceNetTotal, 1100);
    expect(order.copyWith(invoiceNetTotal: 1050).invoiceNetTotal, 1050);
  });

  test('missing invoice summary values remain unavailable', () {
    final order = Order.fromJson({
      'order_id': 'order-2',
      'customer_id': 'customer-1',
      'customer_name': 'Customer',
      'status': 'pending',
      'currency': 'USD',
    });

    expect(order.invoiceSubtotal, isNull);
    expect(order.invoiceDiscount, isNull);
    expect(order.invoiceNetTotal, isNull);
  });

  test('zero invoice discount remains a valid summary amount', () {
    final order = Order.fromJson({
      'order_id': 'order-3',
      'customer_id': 'customer-1',
      'customer_name': 'Customer',
      'status': 'approved',
      'currency': 'USD',
      'invoice_subtotal': 500,
      'invoice_discount': 0,
      'invoice_net_total': 500,
    });

    expect(order.invoiceSubtotal, 500);
    expect(order.invoiceDiscount, 0);
    expect(order.invoiceNetTotal, 500);
  });
}
