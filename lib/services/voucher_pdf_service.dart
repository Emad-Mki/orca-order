import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
// The package's Arabic shaping helper is not exported by its public API.
// ignore: implementation_imports
import 'package:pdf/src/pdf/font/arabic.dart' as pdf_arabic;
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// Builds receipt/payment vouchers from the exact rows shown in voucher details.
class VoucherPdfService {
  VoucherPdfService._();

  static const _navy = PdfColor.fromInt(0xFF123047);
  static const _pale = PdfColor.fromInt(0xFFF0F5F8);
  static const _border = PdfColor.fromInt(0xFFD8E1E8);

  static Future<Uint8List> build({
    required String title,
    required String amountText,
    required List<(String, String)> rows,
    required String generatedAt,
  }) async {
    final timesRegular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/times_latin.ttf'),
    );
    final timesBold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/timesbd_latin.ttf'),
    );
    final arabicRegular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/calibri.ttf'),
    );
    final arabicBold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/calibrib.ttf'),
    );
    final logo = pw.MemoryImage(
      (await rootBundle.load('assets/icon/app_logo.png')).buffer.asUint8List(),
    );
    final theme = pw.ThemeData.withFont(
      base: timesRegular,
      bold: timesBold,
      fontFallback: [arabicRegular, arabicBold],
    );
    final doc = pw.Document(theme: theme);

    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(44),
        header: (context) => _header(
          title: title,
          logo: logo,
          timesBold: timesBold,
          arabicBold: arabicBold,
        ),
        footer: (context) => _footer(
          generatedAt: generatedAt,
          timesRegular: timesRegular,
          arabicRegular: arabicRegular,
        ),
        build: (context) => [
          pw.SizedBox(height: 18),
          pw.Container(
            width: double.infinity,
            padding:
                const pw.EdgeInsets.symmetric(vertical: 16, horizontal: 12),
            decoration: pw.BoxDecoration(
              color: _pale,
              borderRadius: pw.BorderRadius.circular(8),
              border: pw.Border.all(color: _border),
            ),
            child: _text(
              amountText,
              timesRegular: timesRegular,
              timesBold: timesBold,
              arabicRegular: arabicRegular,
              arabicBold: arabicBold,
              fontSize: 22,
              bold: true,
              color: _navy,
              alignment: pw.TextAlign.center,
            ),
          ),
          pw.SizedBox(height: 18),
          for (final row in rows) ...[
            _detailRow(
              row.$1,
              row.$2,
              timesRegular: timesRegular,
              timesBold: timesBold,
              arabicRegular: arabicRegular,
              arabicBold: arabicBold,
            ),
            pw.SizedBox(height: 8),
          ],
        ],
      ),
    );
    return doc.save();
  }

  static pw.Widget _header({
    required String title,
    required pw.ImageProvider logo,
    required pw.Font timesBold,
    required pw.Font arabicBold,
  }) {
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Container(
        padding: const pw.EdgeInsets.only(bottom: 12),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            bottom: pw.BorderSide(color: _border, width: 1),
          ),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.center,
          children: [
            pw.Image(logo, width: 42, height: 42, fit: pw.BoxFit.contain),
            pw.SizedBox(width: 12),
            pw.Expanded(
              child: pw.Column(
                crossAxisAlignment: pw.CrossAxisAlignment.stretch,
                children: [
                  _text(
                    'ORCA ORDER',
                    timesRegular: timesBold,
                    timesBold: timesBold,
                    arabicRegular: arabicBold,
                    arabicBold: arabicBold,
                    fontSize: 11,
                    bold: true,
                    color: _navy,
                    alignment: pw.TextAlign.center,
                  ),
                  pw.SizedBox(height: 5),
                  _text(
                    title,
                    timesRegular: timesBold,
                    timesBold: timesBold,
                    arabicRegular: arabicBold,
                    arabicBold: arabicBold,
                    fontSize: 20,
                    bold: true,
                    color: _navy,
                    alignment: pw.TextAlign.center,
                  ),
                ],
              ),
            ),
            pw.SizedBox(width: 54),
          ],
        ),
      ),
    );
  }

  static pw.Widget _detailRow(
    String label,
    String value, {
    required pw.Font timesRegular,
    required pw.Font timesBold,
    required pw.Font arabicRegular,
    required pw.Font arabicBold,
  }) {
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Container(
        decoration: pw.BoxDecoration(
          border: pw.Border.all(color: _border),
          borderRadius: pw.BorderRadius.circular(5),
        ),
        child: pw.Row(
          crossAxisAlignment: pw.CrossAxisAlignment.start,
          children: [
            pw.Container(
              width: 132,
              padding: const pw.EdgeInsets.symmetric(
                horizontal: 10,
                vertical: 11,
              ),
              color: _pale,
              child: _text(
                label,
                timesRegular: timesRegular,
                timesBold: timesBold,
                arabicRegular: arabicRegular,
                arabicBold: arabicBold,
                fontSize: 11,
                color: PdfColors.blueGrey700,
              ),
            ),
            pw.Container(width: 1, color: _border),
            pw.Expanded(
              child: pw.Padding(
                padding: const pw.EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 11,
                ),
                child: _text(
                  value,
                  timesRegular: timesRegular,
                  timesBold: timesBold,
                  arabicRegular: arabicRegular,
                  arabicBold: arabicBold,
                  fontSize: 12,
                  color: PdfColors.blueGrey900,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _footer({
    required String generatedAt,
    required pw.Font timesRegular,
    required pw.Font arabicRegular,
  }) {
    return pw.Directionality(
      textDirection: pw.TextDirection.rtl,
      child: pw.Container(
        padding: const pw.EdgeInsets.only(top: 8),
        decoration: const pw.BoxDecoration(
          border: pw.Border(
            top: pw.BorderSide(color: _border, width: 1),
          ),
        ),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            _text(
              'تاريخ الإصدار',
              timesRegular: timesRegular,
              timesBold: timesRegular,
              arabicRegular: arabicRegular,
              arabicBold: arabicRegular,
              fontSize: 9,
              color: PdfColors.blueGrey600,
            ),
            pw.Directionality(
              textDirection: pw.TextDirection.ltr,
              child: _text(
                generatedAt,
                timesRegular: timesRegular,
                timesBold: timesRegular,
                arabicRegular: arabicRegular,
                arabicBold: arabicRegular,
                fontSize: 9,
                color: PdfColors.blueGrey600,
                alignment: pw.TextAlign.left,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static pw.Widget _text(
    String text, {
    required pw.Font timesRegular,
    required pw.Font timesBold,
    required pw.Font arabicRegular,
    required pw.Font arabicBold,
    required double fontSize,
    bool bold = false,
    PdfColor color = PdfColors.black,
    pw.TextAlign alignment = pw.TextAlign.right,
  }) {
    final spans = <pw.InlineSpan>[];

    void add(String value, {required bool arabic}) {
      if (value.isEmpty) return;
      final visualText =
          arabic ? pdf_arabic.convert(arabicVisualOrder(value)) : value;
      spans.add(
        pw.TextSpan(
          text: visualText,
          style: pw.TextStyle(
            font: arabic
                ? (bold ? arabicBold : arabicRegular)
                : (bold ? timesBold : timesRegular),
            fontSize: fontSize,
            fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal,
            color: color,
          ),
        ),
      );
    }

    final lines = text.split('\n');
    for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      final groups = _textGroups(line);
      if (groups.runs.isEmpty) {
        add(line, arabic: false);
      } else {
        add(groups.trailingWhitespace, arabic: false);
        for (var index = groups.runs.length - 1; index >= 0; index--) {
          final run = groups.runs[index];
          add(run.text.toString(), arabic: run.arabic);
          if (index > 0) add(groups.separators[index - 1], arabic: false);
        }
        add(groups.leadingWhitespace, arabic: false);
      }
      if (lineIndex < lines.length - 1) add('\n', arabic: false);
    }

    return pw.RichText(
      text: pw.TextSpan(children: spans),
      textDirection: pw.TextDirection.ltr,
      textAlign: alignment,
    );
  }

  @visibleForTesting
  static String arabicVisualOrder(String text) {
    return text.split('\n').map((line) {
      final words = RegExp(r'\S+').allMatches(line).toList(growable: false);
      if (words.length < 2) return line;

      final leading = line.substring(0, words.first.start);
      final trailing = line.substring(words.last.end);
      final separators = <String>[];
      for (var index = 1; index < words.length; index++) {
        separators
            .add(line.substring(words[index - 1].end, words[index].start));
      }

      final result = StringBuffer(leading);
      for (var index = words.length - 1; index >= 0; index--) {
        result.write(words[index].group(0));
        if (index > 0) result.write(separators[index - 1]);
      }
      result.write(trailing);
      return result.toString();
    }).join('\n');
  }

  static _VoucherTextGroups _textGroups(String text) {
    final words = RegExp(r'\S+').allMatches(text).toList(growable: false);
    if (words.isEmpty) {
      return const _VoucherTextGroups(
        runs: [],
        separators: [],
        leadingWhitespace: '',
        trailingWhitespace: '',
      );
    }

    final runs = <_VoucherTextRun>[];
    final separators = <String>[];
    final leadingWhitespace = text.substring(0, words.first.start);
    var previousEnd = words.first.start;

    for (final word in words) {
      final whitespace = text.substring(previousEnd, word.start);
      final value = word.group(0)!;
      final arabic = _containsArabic(value);
      if (runs.isNotEmpty && runs.last.arabic == arabic) {
        runs.last.text.write(whitespace);
        runs.last.text.write(value);
      } else {
        if (runs.isNotEmpty) separators.add(whitespace);
        runs.add(_VoucherTextRun(arabic, StringBuffer(value)));
      }
      previousEnd = word.end;
    }

    return _VoucherTextGroups(
      runs: runs,
      separators: separators,
      leadingWhitespace: leadingWhitespace,
      trailingWhitespace: text.substring(previousEnd),
    );
  }

  static bool _containsArabic(String text) => text.runes.any(
        (rune) =>
            (rune >= 0x0621 && rune <= 0x064A) ||
            (rune >= 0x066E && rune <= 0x06D3) ||
            (rune >= 0x06FA && rune <= 0x06FC) ||
            (rune >= 0x0750 && rune <= 0x077F) ||
            (rune >= 0x08A0 && rune <= 0x08FF),
      );

  static Future<void> share({
    required String title,
    required String amountText,
    required List<(String, String)> rows,
    required String paymentId,
    required String generatedAt,
  }) async {
    final bytes = await build(
      title: title,
      amountText: amountText,
      rows: rows,
      generatedAt: generatedAt,
    );
    final safeId = paymentId.replaceAll(RegExp(r'[\\/:*?"<>|\s]'), '_');
    await Printing.sharePdf(
      bytes: bytes,
      filename: 'voucher_${safeId.isEmpty ? 'payment' : safeId}.pdf',
    );
  }
}

class _VoucherTextRun {
  _VoucherTextRun(this.arabic, this.text);

  final bool arabic;
  final StringBuffer text;
}

class _VoucherTextGroups {
  const _VoucherTextGroups({
    required this.runs,
    required this.separators,
    required this.leadingWhitespace,
    required this.trailingWhitespace,
  });

  final List<_VoucherTextRun> runs;
  final List<String> separators;
  final String leadingWhitespace;
  final String trailingWhitespace;
}
