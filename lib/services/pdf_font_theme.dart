import 'package:flutter/services.dart';
import 'package:pdf/widgets.dart' as pw;

class AppPdfFontTheme {
  AppPdfFontTheme._();

  static Future<pw.ThemeData> load() async {
    final timesRegular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/times_latin.ttf'),
    );
    final timesBold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/timesbd_latin.ttf'),
    );
    final calibriRegular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/calibri.ttf'),
    );
    final calibriBold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/calibrib.ttf'),
    );
    return pw.ThemeData.withFont(
      base: timesRegular,
      bold: timesBold,
      fontFallback: [calibriRegular, calibriBold],
    );
  }
}
