import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/order_item.dart';
import 'package:orca_order/screens/order_preview_screen.dart';
import 'package:orca_order/utils/number_utils.dart';
import 'package:orca_order/utils/permissions.dart';

OrderItem _item(String name, {double quantity = 2, double price = 10}) {
  return OrderItem(
    itemId: name,
    code: name,
    name: name,
    unit: 'pcs',
    quantityRequested: quantity,
    quantityApproved: quantity,
    quantityPrepared: quantity,
    priceOffer: price,
    defaultPrice: null,
    finalPrice: null,
    currency: 'USD',
    status: 'draft',
    stockAvailable: 0,
    quantity: quantity,
    unitFactor: 1,
  );
}

Future<void> _pumpPreview(
  WidgetTester tester, {
  required AppRole role,
  String? customerId = 'c1',
  bool isStaffOrder = false,
  List<OrderItem>? items,
  String? customerPhone = '0500000000',
  double discount = 0,
  double fees = 0,
  double? shippingCost,
  String? deliveryMethod,
  void Function(bool?)? onResult,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: ElevatedButton(
              onPressed: () async {
                final result = await Navigator.push<bool>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => OrderPreviewScreen(
                      role: role,
                      items: items ?? [_item('Apple'), _item('Pear')],
                      currency: 'USD',
                      customerId: customerId,
                      isStaffOrder: isStaffOrder,
                      customerName: 'Ali',
                      customerPhone: customerPhone,
                      address: 'Street 1',
                      city: 'Istanbul',
                      shippingNote: 'Ring twice',
                      paymentMethod: 'Cash',
                      discount: discount,
                      fees: fees,
                      shippingCost: shippingCost,
                      deliveryMethod: deliveryMethod,
                    ),
                  ),
                );
                onResult?.call(result);
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
}

FilledButton _confirmButton(WidgetTester tester) => tester
    .widget<FilledButton>(find.widgetWithText(FilledButton, 'تأكيد الطلب'));

void main() {
  testWidgets('unknown shipping cost is not presented as no shipping',
      (tester) async {
    await _pumpPreview(tester, role: AppRole.customer);
    expect(find.text('ملخص الفاتورة'), findsOneWidget);
    expect(find.text('ملخص الشحن'), findsOneWidget);
    expect(find.text('الحسم'), findsNothing);
    expect(find.text('تكلفة الشحن غير محددة'), findsOneWidget);
    expect(find.text('طريقة التسليم'), findsOneWidget);
    expect(find.text('غير محددة'), findsOneWidget);
    expect(find.text('0500000000'), findsOneWidget);
    expect(find.text('Cash'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'explicit zero shipping cost is presented separately from delivery',
      (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.customer,
      shippingCost: 0,
      deliveryMethod: 'استلام من المستودع',
    );
    expect(find.text('الشحن مجاني'), findsOneWidget);
    expect(find.text('استلام من المستودع'), findsOneWidget);
    expect(find.text('تكلفة الشحن غير محددة'), findsNothing);
  });

  testWidgets('customer with discount and shipping shows both values',
      (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.customer,
      discount: 150,
      shippingCost: 50,
    );
    expect(find.text('الحسم'), findsOneWidget);
    expect(
      find.text('-${formatMoneyGrouped(150, currency: 'USD')}'),
      findsOneWidget,
    );
    expect(find.text('رسوم الشحن'), findsOneWidget);
    expect(find.text('لا يوجد شحن'), findsNothing);
    expect(find.text('Istanbul'), findsOneWidget);
    expect(find.text('Ring twice'), findsOneWidget);
  });

  testWidgets('plain user sees no invoice, shipping, phone or prices',
      (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.user,
      discount: 150,
      shippingCost: 50,
    );
    expect(find.text('ملخص الفاتورة'), findsNothing);
    expect(find.text('ملخص الشحن'), findsNothing);
    expect(find.text('0500000000'), findsNothing);
    expect(find.text('الحسم'), findsNothing);
    expect(find.textContaining('سعر الوحدة'), findsNothing);
    expect(find.text('Istanbul'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('accountant sees invoice and line prices but not shipping',
      (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.accountant,
      isStaffOrder: true,
      discount: 150,
    );
    expect(find.text('ملخص الفاتورة'), findsOneWidget);
    expect(find.text('ملخص الشحن'), findsNothing);
    expect(find.text('0500000000'), findsNothing);
    expect(find.textContaining('سعر الوحدة'), findsWidgets);
    expect(find.text('الحسم'), findsOneWidget);
  });

  testWidgets('missing customer disables the confirm button', (tester) async {
    await _pumpPreview(tester, role: AppRole.customer, customerId: null);
    expect(_confirmButton(tester).onPressed, isNull);
    expect(find.text('ملخص الطلب'), findsOneWidget);
  });

  testWidgets('empty cart disables the confirm button', (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.customer,
      items: const [],
    );
    expect(_confirmButton(tester).onPressed, isNull);
  });

  testWidgets('discount above subtotal disables confirmation', (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.customer,
      discount: 21,
      items: [_item('Apple')],
    );
    expect(_confirmButton(tester).onPressed, isNull);
    expect(
        find.text('الحسم لا يمكن أن يتجاوز إجمالي المنتجات'), findsOneWidget);
  });

  testWidgets('valid staff order enables confirm', (tester) async {
    await _pumpPreview(
      tester,
      role: AppRole.admin,
      isStaffOrder: true,
    );
    expect(_confirmButton(tester).onPressed, isNotNull);
  });

  testWidgets('تعديل returns false and تأكيد الطلب returns true',
      (tester) async {
    final results = <bool?>[];
    await _pumpPreview(
      tester,
      role: AppRole.customer,
      onResult: results.add,
    );
    await tester.tap(find.text('تعديل'));
    await tester.pumpAndSettle();
    expect(results.last, isFalse);

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('تأكيد الطلب'));
    await tester.pumpAndSettle();
    expect(results.last, isTrue);
  });

  testWidgets('long product list fits a small 320x568 screen', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final items = [for (var i = 0; i < 30; i++) _item('Product $i')];
    await _pumpPreview(
      tester,
      role: AppRole.admin,
      isStaffOrder: true,
      items: items,
      discount: 150,
      shippingCost: 50,
    );
    await tester.dragUntilVisible(
      find.text('ملخص المنتجات'),
      find.byType(ListView),
      const Offset(0, -200),
    );
    expect(find.text('ملخص المنتجات'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
