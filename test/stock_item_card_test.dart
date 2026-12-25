import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/widgets/stock_item_card.dart';

void main() {
  testWidgets('distinguishes physical stock from sale availability',
      (tester) async {
    final product = Product(
      code: 'ITEM-1',
      name: 'Reserved product',
      category: 'Parts',
      origin: '',
      unit: 'piece',
      price: 1,
      quantity: 10,
      stockQuantity: 10,
      availableForSale: 0,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: StockItemCard(
            product: product,
            quantity: 10,
            statusLabel: 'رصيد فعلي',
            statusColor: Colors.green,
            onTap: () {},
            onHistory: () {},
          ),
        ),
      ),
    );

    expect(find.text('رصيد فعلي'), findsOneWidget);
    expect(find.text('المتاح للبيع: 0'), findsOneWidget);
    expect(find.text('حالة البيع: غير متاح للبيع'), findsOneWidget);
  });
}
