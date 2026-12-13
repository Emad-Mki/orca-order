import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/core/app_messages.dart';
import 'package:orca_order/core/app_toast.dart';
import 'package:orca_order/services/api_service.dart';
import 'package:toastification/toastification.dart';

void main() {
  test('exceptions are mapped without exposing technical details', () {
    expect(AppToast.messageForError(TimeoutException('secret')),
        AppMessages.timeout);
    expect(AppToast.messageForError(const SocketException('secret')),
        AppMessages.networkError);
    expect(
      AppToast.messageForError(const ApiException(
        code: 'HTTP_403',
        message: 'secret',
      )),
      AppMessages.permissionDenied,
    );
    expect(AppToast.messageForError(Exception('secret')),
        AppMessages.unexpectedError);
  });

  testWidgets('global toasts respect the modal, limit, RTL and expiration',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(ToastificationWrapper(
      config: AppToast.config,
      child: MaterialApp(
        builder: (context, child) => ToastificationConfigProvider(
          config: AppToast.config,
          child: Stack(
            fit: StackFit.expand,
            children: [child!, Overlay(key: AppToast.overlayKey)],
          ),
        ),
        home: const Scaffold(body: Text('صفحة')),
      ),
    ));

    AppToast.success('نجاح فريد', 'اكتملت العملية');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('نجاح فريد'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    expect(tester.getSize(find.text('نجاح فريد')).width, lessThan(320));

    AppToast.success('نجاح فريد', 'اكتملت العملية');
    await tester.pump();
    expect(find.text('نجاح فريد'), findsOneWidget);
    AppToast.error('خطأ فريد');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    AppToast.warning('تحذير فريد');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 16));
    AppToast.info('معلومة فريدة');
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
        toastification.managers[Alignment.topCenter]!.notifications.length, 3);
    expect(find.text('خطأ فريد'), findsOneWidget);
    expect(find.text('تحذير فريد'), findsOneWidget);
    expect(find.text('معلومة فريدة'), findsOneWidget);

    final context = tester.element(find.text('صفحة'));
    unawaited(showDialog<void>(
      context: context,
      builder: (_) => const AlertDialog(content: Text('نافذة')),
    ));
    await tester.pumpAndSettle(const Duration(milliseconds: 100));
    AppToast.info('فوق النافذة');
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('فوق النافذة'), findsOneWidget);
    expect(tester.getTopLeft(find.text('فوق النافذة')).dy,
        lessThan(tester.getTopLeft(find.text('نافذة')).dy));
    expect(
      tester
          .widget<Directionality>(
            find
                .ancestor(
                  of: find.text('فوق النافذة'),
                  matching: find.byType(Directionality),
                )
                .first,
          )
          .textDirection,
      TextDirection.rtl,
    );
    await tester.tap(find.text('فوق النافذة'));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(find.text('فوق النافذة'), findsNothing);
    AppToast.info('يختفي تلقائيًا');
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('يختفي تلقائيًا'), findsNothing);
    final dialogContext = tester.element(find.text('نافذة'));
    Navigator.of(dialogContext).pop();
    await tester.pumpAndSettle();
    AppToast.show(dialogContext, 'لا يظهر بعد الإغلاق');
    await tester.pump();
    expect(find.text('لا يظهر بعد الإغلاق'), findsNothing);

    tester.view.viewInsets = const FakeViewPadding(bottom: 260);
    addTearDown(tester.view.resetViewInsets);
    AppToast.info('مع لوحة المفاتيح');
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
        tester.getBottomLeft(find.text('مع لوحة المفاتيح')).dy, lessThan(380));
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(milliseconds: 300));
    tester.view.resetViewInsets();

    AppToast.info('متتابع ١');
    AppToast.info('متتابع ٢');
    AppToast.info('متتابع ٣');
    AppToast.info('متتابع ٤');
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
        toastification.managers[Alignment.topCenter]!.notifications.length, 3);
    expect(find.text('متتابع ٤'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 1));
  });
}
