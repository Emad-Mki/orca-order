import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/test/test_flutter_secure_storage_platform.dart';
import 'package:flutter_secure_storage_platform_interface/flutter_secure_storage_platform_interface.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/screens/customer_receipt_screen.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> invoice(String id, String balance) => {
      'invoice_id': id,
      'status': 'posted',
      'currency': 'USD',
      'balance_due_usd': balance,
    };

CustomerReceiptScreen receiptScreen({
  Future<Map<String, dynamic>> Function(String)? loadInvoices,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? saveReceipt,
  int usdDecimals = 2,
}) =>
    CustomerReceiptScreen(
      loadCustomers: () async => [
        {'customer_id': 'a', 'full_name': 'Customer A'},
        {'customer_id': 'b', 'full_name': 'Customer B'},
      ],
      loadConfiguration: () async =>
          {'usd_decimals': usdDecimals, 'syp_decimals': 0},
      loadInvoices: (customer) async => {
        'receipt_balances_version': 1,
        ...await (loadInvoices?.call(customer) ??
            Future.value({'invoices': <Map<String, dynamic>>[]})),
      },
      saveReceipt: saveReceipt,
    );

Future<void> selectCustomer(WidgetTester tester, String name) async {
  await tester.tap(find.byType(DropdownButtonFormField<String>).first);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.tap(find.text(name).last);
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  test('receipt payload fingerprint changes with payload data', () {
    final first = {
      'client_request_id': 'RCPT-1',
      'customer_id': 'C-1',
      'received_lines': [
        {'method': 'cash_usd', 'amount': 100},
      ],
      'allocations': [
        {'invoice_id': 'INV-1', 'amount_usd': 100},
      ],
      'confirm_customer_credit': false,
    };
    final changed = {...first, 'customer_id': 'C-2'};

    expect(
      customerReceiptPayloadFingerprint(first),
      isNot(customerReceiptPayloadFingerprint(changed)),
    );
  });

  test('credit confirmation fingerprint tracks total and allocation', () {
    expect(
      customerReceiptCreditFingerprint(100, 60),
      isNot(customerReceiptCreditFingerprint(100, 61)),
    );
    expect(
      customerReceiptCreditFingerprint(100, 60),
      customerReceiptCreditFingerprint(100, 60),
    );
  });

  test('duplicate result explicitly reports an existing receipt', () {
    expect(
      customerReceiptSuccessMessage({'receipt_id': 'R-1', 'duplicate': true}),
      'سند مسجل مسبقًا: R-1',
    );
  });

  testWidgets('customer changes cannot apply older invoice responses',
      (tester) async {
    final first = Completer<Map<String, dynamic>>();
    final second = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        loadInvoices: (customer) =>
            customer == 'a' ? first.future : second.future,
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(
              FilledButton,
              'حفظ سند القبض',
            ))
            .onPressed,
        isNull);
    await selectCustomer(tester, 'Customer B');
    second.complete({
      'invoices': [invoice('B-INVOICE', '5.00')]
    });
    await tester.pumpAndSettle();
    first.complete({
      'invoices': [invoice('A-INVOICE', '7.00')]
    });
    await tester.pumpAndSettle();
    expect(find.text('B-INVOICE'), findsOneWidget);
    expect(find.text('A-INVOICE'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('changing customer disposes old allocation controls safely',
      (tester) async {
    final second = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        loadInvoices: (customer) => customer == 'a'
            ? Future.value({
                'invoices': [invoice('OLD', '2.00')],
              })
            : second.future,
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(find.widgetWithText(TextField, 'تخصيص USD'), '1.00');
    await selectCustomer(tester, 'Customer B');
    expect(find.text('OLD'), findsNothing);
    second.complete({
      'invoices': [invoice('NEW', '3.00')],
    });
    await tester.pumpAndSettle();
    expect(find.text('NEW'), findsOneWidget);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'تخصيص USD'))
          .controller!
          .text,
      isEmpty,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('malformed invoice data is an error rather than an empty list',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        loadInvoices: (_) async => {
          'invoices': [
            invoice('same-id', '1.00'),
            invoice('same-id', '2.00'),
          ],
        },
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    expect(find.textContaining('معرّف مفقود أو مكرر'), findsOneWidget);
    expect(find.textContaining('لا توجد فواتير'), findsNothing);
  });

  testWidgets('requires the receipt-balance server contract before saving',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        loadInvoices: (_) async => {
          'receipt_balances_version': null,
          'invoices': <Map<String, dynamic>>[],
        },
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    expect(find.textContaining('يلزم تحديث الخادم'), findsOneWidget);
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'حفظ سند القبض'),
          )
          .onPressed,
      isNull,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('سند قبض غير محفوظ'), findsOneWidget);
  });

  testWidgets('allocation precision, invoice balance and credit confirmation',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        usdDecimals: 4,
        loadInvoices: (_) async => {
          'invoices': [invoice('INV-1', '0.0100')],
        },
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '0.0101');
    await tester.enterText(
        find.widgetWithText(TextField, 'تخصيص USD'), '0.0101');
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.pumpAndSettle();
    expect(
      find.text('لا يمكن أن يتجاوز التخصيص الرصيد المستحق على الفاتورة.'),
      findsOneWidget,
    );
    await tester.enterText(
        find.widgetWithText(TextField, 'تخصيص USD'), '0.0100');
    await tester.pump();
    expect(find.text('0.0001 USD'), findsOneWidget);
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isTrue);
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '0.0102');
    await tester.pump();
    expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse);
    expect(find.text('0.0002 USD'), findsOneWidget);
  });

  testWidgets('decimal lines and allocations match exactly when saving',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Map<String, dynamic>? submitted;
    final pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        loadInvoices: (_) async => {
          'invoices': [invoice('INV-1', '0.30')],
        },
        saveReceipt: (payload) {
          submitted = payload;
          return pending.future;
        },
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.tap(find.byTooltip('إضافة وسيلة'));
    await tester.pump();
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD').first, '0.10');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD').last, '0.20');
    await tester.enterText(find.widgetWithText(TextField, 'تخصيص USD'), '0.30');
    await tester.pump();
    expect(find.byType(SwitchListTile), findsNothing);
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pump();
    expect(submitted?['allocations'], [
      {'invoice_id': 'INV-1', 'amount_usd': '0.30'}
    ]);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'تخصيص USD'))
          .enabled,
      isFalse,
    );
    pending.completeError(const ApiException(
      code: 'INVALID_RECEIPT',
      message: 'رفض الخادم السند',
    ));
    await tester.pumpAndSettle();
  });

  testWidgets('SYP exchange rate rounds to configured USD units',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(home: receiptScreen()));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.tap(find.byType(DropdownButtonFormField<String>).last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('نقدي SYP').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'المبلغ SYP'), '1');
    await tester.enterText(find.widgetWithText(TextField, 'ل.س لكل USD'), '8');
    await tester.pump();
    expect(find.text('0.13 USD'), findsOneWidget);
  });

  testWidgets('fields lock during save and definitive failure permits editing',
      (tester) async {
    final save = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(saveReceipt: (_) => save.future),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '1.00');
    await tester.pump();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pump();
    for (final label in ['المبلغ USD', 'مرجع اختياري', 'ملاحظة اختياري']) {
      expect(
          tester
              .widget<TextField>(find.widgetWithText(TextField, label))
              .enabled,
          isFalse);
    }
    save.completeError(const ApiException(
      code: 'INVALID_RECEIPT',
      message: 'رفض الخادم السند',
    ));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<TextField>(
              find.widgetWithText(TextField, 'المبلغ USD'),
            )
            .enabled,
        isTrue);
    tester.testTextInput.hide();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('مغادرة الصفحة ستفقد بيانات السند غير المحفوظ.'),
        findsOneWidget);
  });

  testWidgets('rollback failure keeps outcome uncertain and blocks retry',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        saveReceipt: (_) async => throw const ApiException(
          code: 'RECEIPT_ROLLBACK_FAILED',
          message: 'راجع السند',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '1.00');
    await tester.pump();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<FilledButton>(find.widgetWithText(
              FilledButton,
              'السند يحتاج إلى مراجعة',
            ))
            .onPressed,
        isNull);
    tester.testTextInput.hide();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.text(
          'تعذر التراجع الكامل عن السند؛ راجع المسؤول والسندات قبل إنشاء سند جديد.'),
      findsOneWidget,
    );
  });

  testWidgets('legacy receipt reconciliation blocks retry', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(
        saveReceipt: (_) async => throw const ApiException(
          code: 'RECEIPT_REQUIRES_RECONCILIATION',
          message: 'راجع السند',
        ),
      ),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '1.00');
    await tester.pump();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'السند يحتاج إلى مراجعة'))
          .onPressed,
      isNull,
    );
    tester.testTextInput.hide();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(
      find.text(
          'تعذر التحقق من بيانات السند السابق؛ راجع المسؤول والسندات قبل إنشاء سند جديد.'),
      findsOneWidget,
    );
  });

  testWidgets('uncertain retry keeps the original request and locked inputs',
      (tester) async {
    final requests = <Map<String, dynamic>>[];
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(saveReceipt: (payload) async {
        requests.add(payload);
        throw ApiException(
          code: requests.length == 1 ? 'NETWORK_ERROR' : 'BUSY',
          message: 'تعذر تأكيد العملية',
          retryable: true,
          transportFailure: requests.length == 1,
        );
      }),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '1.00');
    await tester.pump();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'المبلغ USD'))
          .enabled,
      isFalse,
    );
    await tester.tap(find.text('إعادة محاولة الحفظ'));
    await tester.pumpAndSettle();
    expect(requests, hasLength(2));
    expect(requests[0]['client_request_id'], requests[1]['client_request_id']);
    expect(requests[0], requests[1]);
    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'المبلغ USD'))
          .enabled,
      isFalse,
    );
  });

  testWidgets('completion from a previous session requires review',
      (tester) async {
    const connectivityChannel =
        MethodChannel('dev.fluttercommunity.plus/connectivity_status');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(connectivityChannel, (_) async => null);
    final previousStorage = FlutterSecureStoragePlatform.instance;
    FlutterSecureStoragePlatform.instance =
        TestFlutterSecureStoragePlatform({});
    SharedPreferences.setMockInitialValues({});
    addTearDown(() async {
      await ApiService().setSession(null);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(connectivityChannel, null);
      FlutterSecureStoragePlatform.instance = previousStorage;
    });
    await tester.runAsync(() => ApiService()
        .setSession('session-a', {'user_id': 'a', 'role': 'admin'}));
    final pending = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(MaterialApp(
      home: receiptScreen(saveReceipt: (_) => pending.future),
    ));
    await tester.pumpAndSettle();
    await selectCustomer(tester, 'Customer A');
    await tester.enterText(
        find.widgetWithText(TextField, 'المبلغ USD'), '1.00');
    await tester.pump();
    await tester.ensureVisible(find.byType(SwitchListTile));
    await tester.tap(find.byType(SwitchListTile));
    await tester.pump();
    await tester.ensureVisible(find.text('حفظ سند القبض'));
    await tester.tap(find.text('حفظ سند القبض'));
    await tester.pump();
    await tester.runAsync(() => ApiService()
        .setSession('session-b', {'user_id': 'b', 'role': 'admin'}));
    pending.complete({'receipt_id': 'R-OLD', 'total_usd': 1});
    await tester.pumpAndSettle();
    expect(find.textContaining('سُجل السند في الجلسة السابقة برقم R-OLD'),
        findsOneWidget);
    expect(find.text('السند يحتاج إلى مراجعة'), findsOneWidget);
  });
}
