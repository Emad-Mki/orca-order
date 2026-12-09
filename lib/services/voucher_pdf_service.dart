import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

/// يبني PDF لسند القبض/الدفع من الصفوف المعروضة في تفاصيل السند.
class VoucherPdfService {
  VoucherPdfService._();

  static Future<Uint8List> build({
    required String title,
    required String amountText,
    required List<(String, String)> rows,
    required String generatedAt,
  }) async {
    final regular = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Amiri-Regular.ttf'),
    );
    final bold = pw.Font.ttf(
      await rootBundle.load('assets/fonts/Amiri-Bold.ttf'),
    );
    final theme = pw.ThemeData.withFont(base: regular, bold: bold);
    const navy = PdfColor.fromInt(0xFF123047);
    const pale = PdfColor.fromInt(0xFFF0F5F8);

    final doc = pw.Document(theme: theme);
    doc.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Directionality(
            textDirection: pw.TextDirection.rtl,
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.stretch,
              children: [
                pw.Container(
                  padding: const pw.EdgeInsets.all(16),
                  decoration: pw.BoxDecoration(
                    color: navy,
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Column(
                    children: [
                      pw.Text(
                        'ORCA ORDER',
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 12,
                        ),
                      ),
                      pw.SizedBox(height: 4),
                      pw.Text(
                        title,
                        style: pw.TextStyle(
                          color: PdfColors.white,
                          fontSize: 20,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(height: 16),
                pw.Container(
                  padding: const pw.EdgeInsets.symmetric(vertical: 14),
                  decoration: pw.BoxDecoration(
                    color: pale,
                    borderRadius: pw.BorderRadius.circular(8),
                  ),
                  child: pw.Center(
                    child: pw.Text(
                      amountText,
                      style: pw.TextStyle(
                        fontSize: 22,
                        fontWeight: pw.FontWeight.bold,
                        color: navy,
                      ),
                    ),
                  ),
                ),
                pw.SizedBox(height: 16),
                for (final row in rows)
                  pw.Container(
                    padding: const pw.EdgeInsets.symmetric(vertical: 6),
                    decoration: const pw.BoxDecoration(
                      border: pw.Border(
                        bottom: pw.BorderSide(color: PdfColors.blueGrey100),
                      ),
                    ),
                    child: pw.Row(
                      crossAxisAlignment: pw.CrossAxisAlignment.start,
                      children: [
                        pw.SizedBox(
                          width: 130,
                          child: pw.Text(
                            row.$1,
                            style: pw.TextStyle(
                              fontSize: 11,
                              color: PdfColors.blueGrey700,
                            ),
                          ),
                        ),
                        pw.Expanded(
                          child: pw.Text(
                            row.$2,
                            style: const pw.TextStyle(fontSize: 11),
                          ),
                        ),
                      ],
                    ),
                  ),
                pw.SizedBox(height: 24),
                pw.Text(
                  'تاريخ الإصدار: $generatedAt',
                  style: pw.TextStyle(
                    fontSize: 9,
                    color: PdfColors.blueGrey600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
    return doc.save();
  }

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
