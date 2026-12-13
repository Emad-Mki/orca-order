import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/screens/add_product_screen.dart';
import 'package:orca_order/utils/permissions.dart';

Finder _fieldWithText(String text) => find.byWidgetPredicate(
      (widget) => widget is TextField && widget.controller?.text == text,
    );

Future<void> _pumpScreen(WidgetTester tester, AppRole role) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AddProductScreen(role: role, existingProducts: const <Product>[]),
    ),
  );
  await tester.pump();
}

Product _sampleProduct() => Product(
      code: 'P-100',
      name: 'فلتر زيت',
      category: 'فلاتر',
      group: 'فلاتر',
      subGroup: 'زيت',
      origin: 'تركيا',
      oem: 'OEM-1',
      unit: 'قطعة',
      price: 150,
      barcode: '8690001',
    );

Future<void> _pumpEditScreen(WidgetTester tester, AppRole role) async {
  await tester.pumpWidget(
    MaterialApp(
      home: AddProductScreen(
        role: role,
        existingProducts: [_sampleProduct()],
        product: _sampleProduct(),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('salesperson cannot open edit screen', (tester) async {
    await _pumpEditScreen(tester, AppRole.salesperson);

    expect(find.text('ليست لديك صلاحية تعديل المواد'), findsOneWidget);
    expect(find.text('حفظ التعديلات'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('accountant edit screen prefills product and locks code', (tester) async {
    await _pumpEditScreen(tester, AppRole.accountant);

    expect(find.text('تعديل المادة'), findsOneWidget);
    expect(_fieldWithText('P-100'), findsOneWidget);
    expect(find.text('فلتر زيت'), findsOneWidget);
    expect(find.text('150'), findsOneWidget);
    expect(find.text('حفظ التعديلات'), findsOneWidget);
    expect(find.text('حفظ وإضافة أخرى'), findsNothing);

    final codeField = tester.widget<TextField>(_fieldWithText('P-100'));
    expect(codeField.readOnly, isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('non-authorized role sees no-permission message only', (tester) async {
    await _pumpScreen(tester, AppRole.salesperson);

    expect(find.text('ليست لديك صلاحية إضافة المواد'), findsOneWidget);
    expect(find.text('حفظ'), findsNothing);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('accountant sees the form and required-field errors on save', (tester) async {
    await _pumpScreen(tester, AppRole.accountant);

    expect(find.text('ليست لديك صلاحية إضافة المواد'), findsNothing);

    final saveButton = find.text('حفظ');
    expect(saveButton, findsOneWidget);
    await tester.ensureVisible(saveButton);
    await tester.tap(saveButton);
    await tester.pump();

    expect(find.text('رمز المادة مطلوب'), findsOneWidget);
    expect(find.text('اسم المادة مطلوب'), findsOneWidget);
    expect(find.text('السعر مطلوب'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
  });
}
