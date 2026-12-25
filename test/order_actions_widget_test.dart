import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/order_status_mapper.dart';
import 'package:orca_order/screens/widgets/order_actions_widget.dart';
import 'package:orca_order/theme/app_theme.dart';
import 'package:orca_order/utils/permissions.dart';

void main() {
  test('customer-confirmed status is distinct from financial approval', () {
    expect(
      OrderStatusMapper.getArabicStatus('customer_confirmed'),
      'مؤكدة من الزبون',
    );
  });

  Widget buildActions({
    required String status,
    required AppRole role,
    VoidCallback? onApprove,
    VoidCallback? onPrepare,
    VoidCallback? onDeliver,
    VoidCallback? onEdit,
    VoidCallback? onProxyCustomerConfirm,
    VoidCallback? onPrint,
    ThemeData? theme,
  }) {
    return MaterialApp(
      theme: theme,
      home: Scaffold(
        body: OrderActionsWidget(
          status: status,
          userRole: role,
          onApprove: onApprove,
          onPrepare: onPrepare,
          onDeliver: onDeliver,
          onEdit: onEdit,
          onProxyCustomerConfirm: onProxyCustomerConfirm,
          onPrint: onPrint,
        ),
      ),
    );
  }

  testWidgets('customer confirms a priced order without financial approval',
      (tester) async {
    var confirmed = false;
    await tester.pumpWidget(buildActions(
      status: 'priced',
      role: AppRole.customer,
      onApprove: () => confirmed = true,
    ));

    await tester.tap(find.text('موافق على السعر'));
    expect(confirmed, isTrue);
    expect(find.text('اعتماد الطلب'), findsNothing);
  });

  testWidgets('customer can edit processing orders but not priced orders',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'processing',
      role: AppRole.customer,
      onEdit: () {},
    ));
    expect(find.text('تعديل الطلب'), findsOneWidget);

    await tester.pumpWidget(buildActions(
      status: 'priced',
      role: AppRole.customer,
      onEdit: () {},
    ));
    expect(find.text('تعديل الطلب'), findsNothing);
    expect(find.text('التعديل غير متاح في هذه المرحلة'), findsOneWidget);

    await tester.pumpWidget(buildActions(
      status: 'approved',
      role: AppRole.customer,
      onEdit: () {},
    ));
    expect(find.text('تعديل الطلب'), findsNothing);
    expect(find.text('التعديل غير متاح في هذه المرحلة'), findsOneWidget);
  });

  testWidgets('print action uses a darker gray only in dark mode',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'pending',
      role: AppRole.customer,
      onPrint: () {},
      theme: ThemeData.dark(),
    ));
    var printButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'طباعة / PDF'));
    expect(
      printButton.style!.backgroundColor!.resolve({}),
      AppTheme.darkActionButton,
    );
    expect(printButton.style!.foregroundColor!.resolve({}), Colors.white);

    await tester.pumpWidget(buildActions(
      status: 'pending',
      role: AppRole.customer,
      onPrint: () {},
      theme: ThemeData.light(),
    ));
    await tester.pumpAndSettle();
    printButton = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'طباعة / PDF'));
    expect(
      printButton.style!.backgroundColor!.resolve({}),
      ThemeData.light().colorScheme.onSurfaceVariant,
    );
    expect(printButton.style!.foregroundColor!.resolve({}), Colors.white);
  });

  testWidgets('customer cannot confirm a changed order before repricing',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'customer_changed',
      role: AppRole.customer,
    ));

    expect(find.text('موافق على السعر'), findsNothing);
  });

  testWidgets('only authorized staff can confirm a priced order for customer',
      (tester) async {
    var confirmations = 0;
    for (final role in [AppRole.manager, AppRole.accountant, AppRole.admin]) {
      await tester.pumpWidget(buildActions(
        status: 'priced',
        role: role,
        onProxyCustomerConfirm: () => confirmations++,
      ));
      await tester.tap(find.text('تأكيد السعر نيابةً عن الزبون'));
      expect(find.text('اعتماد الطلب'), findsNothing);
    }
    expect(confirmations, 3);
    for (final role in [
      AppRole.customer,
      AppRole.warehouse,
      AppRole.salesperson
    ]) {
      await tester.pumpWidget(buildActions(
        status: 'priced',
        role: role,
        onProxyCustomerConfirm: () => confirmations++,
      ));
      expect(find.text('تأكيد السعر نيابةً عن الزبون'), findsNothing);
    }
    await tester.pumpWidget(buildActions(
      status: 'customer_confirmed',
      role: AppRole.manager,
      onProxyCustomerConfirm: () => confirmations++,
    ));
    expect(find.text('تأكيد السعر نيابةً عن الزبون'), findsNothing);
  });

  testWidgets(
      'accountant can financially approve only customer-confirmed orders',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'priced',
      role: AppRole.accountant,
    ));
    expect(find.text('اعتماد الطلب'), findsNothing);

    await tester.pumpWidget(buildActions(
      status: 'customer_confirmed',
      role: AppRole.accountant,
    ));
    expect(find.text('اعتماد الطلب'), findsOneWidget);
  });

  testWidgets('warehouse can prepare only financially approved orders',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'customer_confirmed',
      role: AppRole.warehouse,
    ));
    expect(find.text('تجهيز الطلب'), findsNothing);

    await tester.pumpWidget(buildActions(
      status: 'approved',
      role: AppRole.warehouse,
    ));
    expect(find.text('متابعة التعبئة'), findsOneWidget);

    await tester.pumpWidget(buildActions(
      status: 'preparing',
      role: AppRole.warehouse,
    ));
    expect(find.text('متابعة التعبئة'), findsOneWidget);
  });

  testWidgets('delivery requires delivery permission and normalizes status',
      (tester) async {
    var deliveries = 0;
    await tester.pumpWidget(buildActions(
      status: ' SHIPPING ',
      role: AppRole.accountant,
      onDeliver: () => deliveries++,
    ));
    expect(find.text('تسليم'), findsNothing);

    await tester.pumpWidget(buildActions(
      status: ' SHIPPING ',
      role: AppRole.warehouse,
      onDeliver: () => deliveries++,
    ));
    expect(find.text('تسليم'), findsOneWidget);
    await tester.tap(find.text('تسليم'));
    expect(deliveries, 1);
  });

  testWidgets('priced status is normalized before showing customer action',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: ' PRICED ',
      role: AppRole.customer,
    ));
    expect(find.text('موافق على السعر'), findsOneWidget);
  });

  testWidgets('customer edit action stays hidden and staff edits by policy',
      (tester) async {
    await tester.pumpWidget(buildActions(
      status: 'priced',
      role: AppRole.customer,
    ));
    expect(find.text('تعديل الطلب'), findsNothing);

    await tester.pumpWidget(buildActions(
      status: 'approved',
      role: AppRole.customer,
    ));
    expect(find.text('تعديل الطلب'), findsNothing);

    await tester.pumpWidget(buildActions(
      status: 'approved',
      role: AppRole.accountant,
    ));
    expect(find.text('تعديل الطلب'), findsOneWidget);

    await tester.pumpWidget(buildActions(
      status: 'preparing',
      role: AppRole.warehouse,
    ));
    expect(find.text('تعديل التجهيز'), findsOneWidget);
  });
}
