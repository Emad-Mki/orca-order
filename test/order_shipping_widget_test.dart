import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/widgets/order_shipping_widget.dart';

void main() {
  Widget buildWidget(Map<String, dynamic> shipment) {
    return MaterialApp(
      home: Scaffold(
        body: OrderShippingWidget(
          shipmentData: shipment,
          role: 'admin',
        ),
      ),
    );
  }

  testWidgets('displays internal shipping cost with its recorded currency',
      (tester) async {
    await tester.pumpWidget(buildWidget({
      'shipping_cost_internal': 12.5,
      'shipping_cost_currency': 'USD',
    }));
    expect(find.text('12.5 USD'), findsOneWidget);

    await tester.pumpWidget(buildWidget({
      'shipping_cost_internal': 12000,
      'shipping_cost_currency': 'SYP',
    }));
    expect(find.text('12000 SYP'), findsOneWidget);
  });

  testWidgets('does not imply a currency for unclassified legacy costs',
      (tester) async {
    await tester.pumpWidget(buildWidget({
      'shipping_cost_internal': 12000,
    }));

    expect(find.text('12000 (العملة غير محددة)'), findsOneWidget);
    expect(find.textContaining('\$12000'), findsNothing);
  });
}
