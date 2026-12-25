import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;
import 'package:printing/printing.dart';

import '../services/invoice_pdf_archive.dart';
import '../utils/app_toast.dart';

class InvoicePdfArchiveScreen extends StatelessWidget {
  const InvoicePdfArchiveScreen({
    super.key,
    required this.archive,
    required this.invoiceId,
  });

  final InvoicePdfArchive archive;
  final String invoiceId;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('نسخ الفاتورة المؤرشفة')),
        body: FutureBuilder(
          future: archive.list(invoiceId: invoiceId),
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(child: Text('تعذر فتح الأرشيف: ${snapshot.error}'));
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final files = snapshot.data!;
            if (files.isEmpty) {
              return const Center(child: Text('لا توجد نسخ مؤرشفة'));
            }
            return ListView.builder(
              itemCount: files.length,
              itemBuilder: (context, index) {
                final file = files[index];
                final parts =
                    path.basenameWithoutExtension(file.path).split('_');
                final version = parts.length > 2 ? parts.last : 'غير معروف';
                return ListTile(
                  leading: const Icon(Icons.picture_as_pdf),
                  title: Text('قالب $version'),
                  subtitle: FutureBuilder<DateTime>(
                    future: file.lastModified(),
                    builder: (context, modified) => Text(
                      modified.hasData
                          ? modified.data!.toLocal().toString()
                          : 'نسخة محفوظة',
                    ),
                  ),
                  trailing: IconButton(
                    tooltip: 'مشاركة النسخة',
                    icon: const Icon(Icons.share),
                    onPressed: () => _share(context, file, version),
                  ),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          _ArchivedInvoicePreview(file: file, version: version),
                    ),
                  ),
                );
              },
            );
          },
        ),
      );

  Future<void> _share(BuildContext context, File file, String version) async {
    try {
      await Printing.sharePdf(
        bytes: await file.readAsBytes(),
        filename: 'invoice-$version.pdf',
      );
    } catch (error) {
      if (context.mounted) {
        AppToast.show(
          context,
          'تعذرت مشاركة النسخة: $error',
          isError: true,
        );
      }
    }
  }
}

class _ArchivedInvoicePreview extends StatelessWidget {
  const _ArchivedInvoicePreview({required this.file, required this.version});

  final File file;
  final String version;

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text('معاينة النسخة المؤرشفة · $version')),
        body: PdfPreview(
          build: (_) => file.readAsBytes(),
          canChangePageFormat: false,
          canChangeOrientation: false,
          canDebug: false,
          allowPrinting: false,
          allowSharing: false,
          pdfFileName: 'invoice-$version.pdf',
        ),
      );
}
