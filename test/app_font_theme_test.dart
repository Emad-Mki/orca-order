import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/theme/app_theme.dart';
import 'package:orca_order/utils/number_utils.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('uses Latin-only Times with Calibri as the Arabic fallback', () async {
    final theme = AppTheme.lightTheme;
    expect(theme.textTheme.bodyMedium?.fontFamily, AppTheme.latinFontFamily);
    expect(theme.textTheme.bodyMedium?.fontFamilyFallback,
        [AppTheme.arabicFontFamily]);
    expect(AppTheme.darkTheme.textTheme.bodyMedium?.fontFamily,
        AppTheme.latinFontFamily);
    expect(AppTheme.darkTheme.textTheme.bodyMedium?.fontFamilyFallback,
        [AppTheme.arabicFontFamily]);
    for (final font in [
      'assets/fonts/times_latin.ttf',
      'assets/fonts/timesbd_latin.ttf',
      'assets/fonts/times.ttf',
      'assets/fonts/timesbd.ttf',
      'assets/fonts/calibri.ttf',
      'assets/fonts/calibrib.ttf',
    ]) {
      expect((await rootBundle.load(font)).lengthInBytes, greaterThan(1000));
    }
  });

  testWidgets('mixed Arabic, Latin, currency and digits fit in RTL at scale',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(1.6)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: Scaffold(
              appBar: AppBar(title: Text('فاتورة Invoice 123')),
              body: const Column(
                children: [
                  Text('الرصيد 123.45 USD — تم الحفظ'),
                  TextField(decoration: InputDecoration(labelText: 'المبلغ')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('الرصيد 123.45 USD — تم الحفظ'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
      'grouped display numbers handle null, invalid, negative and large values',
      () {
    expect(formatGroupedValue(0), '0.00');
    expect(formatGroupedValue(null), '0.00');
    expect(formatGroupedValue(''), '0.00');
    expect(formatGroupedValue('NaN'), '0.00');
    expect(formatGroupedValue(-1234567.5), '-1,234,567.50');
    expect(formatGroupedValue(1234567890123.25), '1,234,567,890,123.25');
    expect(formatGroupedValue('١٢٣٤٥٦٧.٥'), '1,234,567.50');
  });
}
