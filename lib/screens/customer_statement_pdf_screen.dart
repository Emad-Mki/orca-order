import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../services/pdf_font_theme.dart';

class CustomerStatementPdfScreen extends StatefulWidget {
  const CustomerStatementPdfScreen({super.key, required this.data});

  final Map<String, dynamic> data;

  @visibleForTesting
  static Future<Uint8List> buildForTesting(Map<String, dynamic> data) =>
      _CustomerStatementPdfScreenState._buildDocument(data);

  @override
  State<CustomerStatementPdfScreen> createState() =>
      _CustomerStatementPdfScreenState();
}

class _CustomerStatementPdfScreenState
    extends State<CustomerStatementPdfScreen> {
  late final Future<Uint8List> _document = _buildDocument(widget.data);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('معاينة كشف الحساب')),
        body: FutureBuilder<Uint8List>(
          future: _document,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text('تعذر تجهيز كشف الحساب: ${snapshot.error}'),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final customer =
                Map<String, dynamic>.from(widget.data['customer'] as Map);
            final safeName = (customer['full_name'] ?? 'customer')
                .toString()
                .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_');
            return PdfPreview(
              build: (_) async => snapshot.data!,
              initialPageFormat: PdfPageFormat.a4.landscape,
              canChangePageFormat: false,
              canChangeOrientation: false,
              canDebug: false,
              pdfFileName: 'statement_$safeName.pdf',
            );
          },
        ),
      );

  static Future<Uint8List> _buildDocument(Map<String, dynamic> data) async {
    final statementValue = data['statement'];
    if (statementValue is! List) {
      throw const FormatException('حركات كشف الحساب غير متوفرة');
    }
    final statement = statementValue
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList()
        .reversed
        .toList();
    final customer =
        Map<String, dynamic>.from(data['customer'] as Map? ?? const {});
    final theme = await AppPdfFontTheme.load();
    final generatedAt = DateTime.now();
    final numberFormat = NumberFormat('#,##0.00', 'en_US');
    double amount(dynamic value, String field) {
      final parsed = switch (value) {
        num number => number.toDouble(),
        String text => double.tryParse(text
            .replaceAll(',', '')
            .replaceAll('\$', '')
            .replaceAll(RegExp(r'\bUSD\b|\bSYP\b', caseSensitive: false), '')
            .trim()),
        _ => null,
      };
      if (parsed == null || !parsed.isFinite) {
        throw FormatException('قيمة $field مفقودة أو غير صالحة');
      }
      return parsed;
    }

    String money(double value) => numberFormat.format(value);
    String date(dynamic value) {
      final parsed = DateTime.tryParse(value?.toString() ?? '');
      return parsed == null ? '-' : DateFormat('yyyy/MM/dd').format(parsed);
    }

    final parsedRows = <({
      Map<String, dynamic> row,
      double debit,
      double credit,
      double balance
    })>[];
    for (var index = 0; index < statement.length; index++) {
      final row = statement[index];
      parsedRows.add((
        row: row,
        debit: amount(row['debit'], 'مدين في الحركة ${index + 1}'),
        credit: amount(row['credit'], 'دائن في الحركة ${index + 1}'),
        balance: amount(row['balance'], 'الرصيد في الحركة ${index + 1}'),
      ));
    }
    final debits =
        parsedRows.fold<double>(0, (total, item) => total + item.debit);
    final credits =
        parsedRows.fold<double>(0, (total, item) => total + item.credit);
    final balance = amount(data['finalBalance'], 'الرصيد النهائي');
    const navy = PdfColor.fromInt(0xFF123047);
    const teal = PdfColor.fromInt(0xFF087E8B);
    const pale = PdfColor.fromInt(0xFFF0F5F8);
    const red = PdfColor.fromInt(0xFFB63D45);
    const green = PdfColor.fromInt(0xFF25805A);

    pw.Widget text(
      String value, {
      double size = 9,
      PdfColor? color,
      bool boldText = false,
      pw.TextAlign align = pw.TextAlign.right,
    }) =>
        pw.Text(
          value,
          textDirection: pw.TextDirection.rtl,
          textAlign: align,
          style: pw.TextStyle(
            fontSize: size,
            color: color,
            fontWeight: boldText ? pw.FontWeight.bold : pw.FontWeight.normal,
          ),
        );

    pw.Widget amountCell(String value, {PdfColor? color}) => pw.Directionality(
          textDirection: pw.TextDirection.ltr,
          child: pw.Text(
            value,
            textAlign: pw.TextAlign.center,
            style: pw.TextStyle(fontSize: 8, color: color),
          ),
        );

    pw.Widget summaryCard(String label, String value, PdfColor color) =>
        pw.Expanded(
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            margin: const pw.EdgeInsets.only(left: 7),
            decoration: pw.BoxDecoration(
              color: pale,
              borderRadius: pw.BorderRadius.circular(7),
              border: pw.Border.all(color: PdfColors.blueGrey100),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                text(label, size: 9, color: navy),
                pw.SizedBox(height: 4),
                pw.Directionality(
                  textDirection: pw.TextDirection.ltr,
                  child: pw.Text(
                    '$value USD',
                    style: pw.TextStyle(
                      fontSize: 13,
                      fontWeight: pw.FontWeight.bold,
                      color: color,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

    final document = pw.Document();
    document.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4.landscape,
        margin: const pw.EdgeInsets.fromLTRB(28, 26, 28, 30),
        theme: theme,
        textDirection: pw.TextDirection.rtl,
        header: (context) => pw.Container(
          margin: const pw.EdgeInsets.only(bottom: 12),
          padding: const pw.EdgeInsets.only(bottom: 9),
          decoration: const pw.BoxDecoration(
            border: pw.Border(bottom: pw.BorderSide(color: teal, width: 1.5)),
          ),
          child: pw.Row(
            mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
            children: [
              text('ORCA  |  أوركا أوردر',
                  size: 10, color: teal, boldText: true),
              text('كشف حساب عميل', size: 19, color: navy, boldText: true),
            ],
          ),
        ),
        footer: (context) => pw.Container(
          alignment: pw.Alignment.center,
          margin: const pw.EdgeInsets.only(top: 8),
          padding: const pw.EdgeInsets.only(top: 6),
          decoration: const pw.BoxDecoration(
            border: pw.Border(top: pw.BorderSide(color: PdfColors.blueGrey200)),
          ),
          child: text(
            'تم إصدار الكشف في ${DateFormat('yyyy/MM/dd  HH:mm').format(generatedAt)}'
            '     •     صفحة ${context.pageNumber} من ${context.pagesCount}',
            size: 8,
            color: PdfColors.blueGrey700,
            align: pw.TextAlign.center,
          ),
        ),
        build: (context) => [
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: pale,
              borderRadius: pw.BorderRadius.circular(7),
            ),
            child: pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.end,
                    children: [
                      text(
                        (customer['full_name'] ?? '—').toString(),
                        size: 15,
                        color: navy,
                        boldText: true,
                      ),
                      pw.SizedBox(height: 3),
                      text(
                        'الشركة: ${(customer['company_name'] ?? '—').toString()}'
                        '     |     رقم الزبون: ${(customer['customer_id'] ?? '—').toString()}',
                        size: 9,
                        color: PdfColors.blueGrey700,
                      ),
                    ],
                  ),
                ),
                text(
                  'تاريخ الطباعة: ${DateFormat('yyyy/MM/dd').format(generatedAt)}',
                  size: 9,
                  color: PdfColors.blueGrey700,
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Row(
            children: [
              summaryCard('إجمالي المدين', money(debits), red),
              summaryCard('إجمالي الدائن', money(credits), green),
              summaryCard(
                balance >= 0 ? 'الرصيد المستحق' : 'الرصيد الدائن',
                money(balance.abs()),
                balance >= 0 ? navy : teal,
              ),
            ],
          ),
          if (data['needs_manual_review'] == true) ...[
            pw.SizedBox(height: 9),
            pw.Container(
              width: double.infinity,
              padding: const pw.EdgeInsets.all(8),
              decoration: pw.BoxDecoration(
                color: const PdfColor.fromInt(0xFFFFF4DE),
                borderRadius: pw.BorderRadius.circular(5),
              ),
              child: text(
                'تنبيه: توجد حركات بعملة أو سعر صرف غير موثق؛ الرصيد المعروض جزئي ويحتاج إلى مراجعة.',
                size: 9,
                color: const PdfColor.fromInt(0xFF855B12),
                boldText: true,
              ),
            ),
          ],
          pw.SizedBox(height: 13),
          pw.Table(
            border: const pw.TableBorder(
              horizontalInside: pw.BorderSide(color: PdfColors.blueGrey100),
              bottom: pw.BorderSide(color: PdfColors.blueGrey300),
            ),
            columnWidths: const {
              0: pw.FlexColumnWidth(1.25),
              1: pw.FlexColumnWidth(2.7),
              2: pw.FlexColumnWidth(1.5),
              3: pw.FlexColumnWidth(1.2),
              4: pw.FlexColumnWidth(1.2),
              5: pw.FlexColumnWidth(1.3),
            },
            children: [
              pw.TableRow(
                decoration: const pw.BoxDecoration(color: navy),
                children: [
                  'الرصيد (USD)',
                  'دائن (USD)',
                  'مدين (USD)',
                  'المرجع',
                  'البيان',
                  'التاريخ',
                ]
                    .map(
                      (label) => pw.Padding(
                        padding: const pw.EdgeInsets.symmetric(
                            horizontal: 5, vertical: 8),
                        child: text(
                          label,
                          size: 8,
                          color: PdfColors.white,
                          boldText: true,
                          align: pw.TextAlign.center,
                        ),
                      ),
                    )
                    .toList(),
              ),
              ...List.generate(parsedRows.length, (index) {
                final parsed = parsedRows[index];
                final row = parsed.row;
                final debit = parsed.debit;
                final credit = parsed.credit;
                return pw.TableRow(
                  decoration: index.isEven
                      ? const pw.BoxDecoration(color: PdfColors.white)
                      : const pw.BoxDecoration(color: pale),
                  children: [
                    amountCell(money(parsed.balance)),
                    amountCell(credit == 0 ? '—' : money(credit),
                        color: credit == 0 ? null : green),
                    amountCell(debit == 0 ? '—' : money(debit),
                        color: debit == 0 ? null : red),
                    text((row['ref'] ?? '—').toString(), size: 8),
                    pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.end,
                      children: [
                        text((row['type'] ?? 'حركة').toString(),
                            size: 9, boldText: true, color: navy),
                        if (row['note']?.toString().trim().isNotEmpty == true)
                          text(row['note'].toString(),
                              size: 7, color: PdfColors.blueGrey700),
                      ],
                    ),
                    amountCell(date(row['date'])),
                  ]
                      .map(
                        (cell) => pw.Padding(
                          padding: const pw.EdgeInsets.symmetric(
                              horizontal: 5, vertical: 6),
                          child: pw.Align(
                            alignment: pw.Alignment.center,
                            child: cell,
                          ),
                        ),
                      )
                      .toList(),
                );
              }),
            ],
          ),
        ],
      ),
    );
    return document.save();
  }
}
