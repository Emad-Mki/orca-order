import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:printing/printing.dart';

import '../app_config.dart';
import '../services/api_service.dart';
import '../services/invoice_pdf_archive.dart';
import '../services/invoice_product_images.dart';
import '../services/sales_invoice_pdf.dart';
import '../utils/permissions.dart';
import '../utils/app_toast.dart';
import 'invoice_html_preview.dart';
import 'invoice_pdf_archive_screen.dart';

class SalesInvoicePdfScreen extends StatefulWidget {
  const SalesInvoicePdfScreen({super.key, required this.invoice});

  final Map<String, dynamic> invoice;

  @override
  State<SalesInvoicePdfScreen> createState() => _SalesInvoicePdfScreenState();
}

class _SalesInvoicePdfScreenState extends State<SalesInvoicePdfScreen> {
  late Future<_GeneratedInvoice> _document;
  bool _exporting = false;

  @override
  void initState() {
    super.initState();
    _document = _generate();
  }

  void _retryGeneration() {
    setState(() {
      _document = _generate();
    });
  }

  Future<void> _export({required bool print}) async {
    setState(() => _exporting = true);
    try {
      final document = await _document;
      if (!mounted) return;
      if (ApiService().token != document.sessionToken) {
        AppToast.show(
          context,
          'تغيرت جلسة المستخدم؛ لم تتم الطباعة أو المشاركة.',
          isError: true,
        );
        return;
      }
      if (document.archiveWarning != null) {
        AppToast.show(context, document.archiveWarning!, isError: true);
      }
      try {
        if (print) {
          await Printing.layoutPdf(
            onLayout: (_) async => document.bytes,
            name: document.fileName,
            format: PdfPageFormat.a4,
          );
        } else {
          await Printing.sharePdf(
              bytes: document.bytes, filename: document.fileName);
        }
      } catch (error, stack) {
        debugPrint('Invoice PDF export action failed: $error\n$stack');
        if (mounted) {
          AppToast.show(
            context,
            print
                ? 'تم إنشاء PDF، لكن تعذرت الطباعة.'
                : 'تم إنشاء PDF، لكن تعذرت المشاركة.',
            isError: true,
          );
        }
      }
    } catch (error, stack) {
      if (mounted) {
        AppToast.show(
          context,
          SalesInvoicePdf.friendlyError(error, stack),
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<_GeneratedInvoice> _generate() async {
    final api = ApiService();
    final user = api.currentUser;
    final token = api.token;
    final userId =
        (user?['user_id'] ?? user?['id'] ?? user?['customer_id'])?.toString() ??
            '';
    final role = user?['role']?.toString() ?? '';
    final invoiceId = widget.invoice['invoice_id']?.toString() ?? '';
    if (token == null) {
      debugPrint(
        'Invoice PDF continuing without a server session; '
        'offline snapshot will be used.',
      );
    }
    final template = await api.invoiceTemplateStore.current();
    var currencyDecimals = SalesInvoicePdf.parseCurrencyDecimals(
        widget.invoice['currency_decimals']);
    if (currencyDecimals == null) {
      try {
        final configuration = await api.sales.getConfiguration();
        currencyDecimals = SalesInvoicePdf.currencyDecimalsFromConfiguration(
          (widget.invoice['currency'] ?? 'USD').toString(),
          configuration,
        );
      } catch (error, stack) {
        debugPrint(
          'Invoice PDF currency configuration unavailable; '
          'using 2 decimals: $error\n$stack',
        );
        currencyDecimals = 2;
      }
    }
    final environment = '${AppConfig.environmentName}:${AppConfig.apiUrl}';
    final roleName = PermissionHelper.fromString(role).name;
    final imageStore = InvoiceProductImages(
        scope: invoiceImageScope(environment, userId, roleName));
    final exportedAt = DateTime.now();
    final items = widget.invoice['items'];
    if (items is! List) {
      debugPrint('Invoice PDF normalized missing items to an empty list');
    }
    final safeItems = items is List ? items : const <dynamic>[];
    var invoiceForPdf = Map<String, dynamic>.from(widget.invoice);
    invoiceForPdf['items'] = safeItems;
    final kind = (widget.invoice['kind'] ?? '').toString().toLowerCase();
    final shouldReconcile = invoiceId.trim().isNotEmpty &&
        widget.invoice['is_unsynced'] != true &&
        !{'order', 'order_draft', 'sales_return'}.contains(kind);
    if (shouldReconcile) {
      try {
        final response = await api.sales.getInvoices(invoiceId: invoiceId);
        final rows = response['invoices'];
        Map<String, dynamic>? saved;
        if (rows is List) {
          for (final row in rows.whereType<Map>()) {
            final candidate = Map<String, dynamic>.from(row);
            if (candidate['invoice_id']?.toString() == invoiceId) {
              saved = candidate;
              break;
            }
          }
        }
        if (saved != null) {
          final mismatches = SalesInvoicePdf.financialSnapshotMismatches(
              widget.invoice, saved);
          if (mismatches.isNotEmpty) {
            debugPrint(
              'Invoice PDF reconciliation mismatch ignored for export: '
              '${mismatches.join(', ')}',
            );
            saved = null;
          }
          if (saved != null) {
            invoiceForPdf = saved;
          }
        } else {
          debugPrint(
            'Invoice PDF reconciliation: saved invoice was not returned; '
            'using the available invoice snapshot.',
          );
        }
      } catch (error) {
        debugPrint(
          'Invoice PDF reconciliation unavailable: $error; '
          'using the available invoice snapshot.',
        );
      }
    }
    if (!const {'admin', 'manager', 'accountant'}.contains(roleName)) {
      invoiceForPdf.remove('accounting_invoice_no');
    }
    final codes = safeItems
        .whereType<Map>()
        .map((item) => item['code']?.toString() ?? '')
        .where((code) => code.isNotEmpty);
    final images = await imageStore.read(invoiceId, codes);
    final invoiceRevision = (invoiceForPdf['version'] ??
            invoiceForPdf['revision'] ??
            invoiceForPdf['updated_at'] ??
            invoiceForPdf['created_at'] ??
            'unversioned')
        .toString();
    final templateMap = template.toMap();
    final fingerprint = SalesInvoicePdf.documentFingerprint(
      invoice: invoiceForPdf,
      template: templateMap,
      documentId: invoiceId,
      revision: invoiceRevision,
    );
    final identity = <String, String>{
      'document_id': invoiceId,
      'revision': invoiceRevision,
      'template_version': SalesInvoicePdf.templateVersion,
      'engine_version': SalesInvoicePdf.engineVersion,
      'fingerprint': fingerprint,
    };
    final previewHtml = await SalesInvoicePdf.prepareHtml(
      invoiceForPdf,
      template: templateMap,
      logoBytes: template.logoBytes,
      productImages: images,
      currencyDecimals: currencyDecimals,
      exportedAt: exportedAt,
      documentIdentity: identity,
      includeAccountantNotes:
          const {'admin', 'manager', 'accountant'}.contains(roleName),
    );
    final bytes = await SalesInvoicePdf.buildFromHtml(previewHtml);
    final fileHash = sha256.convert(bytes).toString();
    if (api.token != token) {
      throw StateError('تغيرت جلسة المستخدم أثناء التصدير');
    }
    final canArchive = userId.trim().isNotEmpty &&
        role.trim().isNotEmpty &&
        invoiceId.trim().isNotEmpty;
    final archive = kIsWeb || !canArchive
        ? null
        : InvoicePdfArchive(
            environment: environment,
            userId: userId,
            role: role,
          );
    final version = SalesInvoicePdf.templateVersion;
    final fileName = SalesInvoicePdf.exportFileName(invoiceForPdf, exportedAt);
    String? archiveWarning;
    if (!kIsWeb && !canArchive) {
      archiveWarning =
          'تم إنشاء PDF، لكن تعذر حفظه في الأرشيف لعدم توفر هوية الفاتورة أو الحساب.';
    }
    if (archive != null) {
      final result = await archive.saveBestEffort(
        bytes: bytes,
        invoiceId: invoiceId,
        templateVersion: version,
        revision: invoiceRevision,
        engineVersion: SalesInvoicePdf.engineVersion,
        fingerprint: fingerprint,
      );
      if (!result.saved) {
        archiveWarning =
            'تم إنشاء PDF، لكن تعذر حفظ نسخة في الأرشيف. يمكنك متابعة الطباعة أو المشاركة.';
      }
    }
    return _GeneratedInvoice(
      bytes,
      version,
      archive,
      invoiceId,
      fileName,
      archiveWarning,
      fileHash,
      fingerprint,
      previewHtml,
      token ?? '',
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('معاينة فاتورة PDF')),
        body: FutureBuilder<_GeneratedInvoice>(
          future: _document,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        SalesInvoicePdf.friendlyError(
                          snapshot.error!,
                          snapshot.stackTrace,
                        ),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: _retryGeneration,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                ),
              );
            }
            if (!snapshot.hasData) {
              return const Center(child: CircularProgressIndicator());
            }
            final document = snapshot.data!;
            return Column(
              children: [
                if (document.archiveWarning != null)
                  ListTile(
                    dense: true,
                    leading: const Icon(Icons.warning_amber_rounded,
                        color: Colors.deepOrange),
                    title: Text(document.archiveWarning!),
                  ),
                if (document.archive != null)
                  ListTile(
                    dense: true,
                    title: const Text('تم حفظ نسخة خاصة'),
                    trailing: TextButton(
                      onPressed: () => Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => InvoicePdfArchiveScreen(
                              archive: document.archive!,
                              invoiceId: document.invoiceId),
                        ),
                      ),
                      child: const Text('النسخ المؤرشفة'),
                    ),
                  ),
                Expanded(
                  child: buildInvoiceHtmlPreview(document.previewHtml),
                ),
                Wrap(
                  spacing: 12,
                  children: [
                    TextButton.icon(
                      onPressed: _exporting ? null : () => _export(print: true),
                      icon: const Icon(Icons.print),
                      label: const Text('طباعة'),
                    ),
                    TextButton.icon(
                      onPressed:
                          _exporting ? null : () => _export(print: false),
                      icon: const Icon(Icons.share),
                      label: const Text('مشاركة PDF'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      );
}

class _GeneratedInvoice {
  const _GeneratedInvoice(
      this.bytes,
      this.version,
      this.archive,
      this.invoiceId,
      this.fileName,
      this.archiveWarning,
      this.fileHash,
      this.fingerprint,
      this.previewHtml,
      this.sessionToken);
  final Uint8List bytes;
  final String version;
  final InvoicePdfArchive? archive;
  final String invoiceId;
  final String fileName;
  final String? archiveWarning;
  final String fileHash;
  final String fingerprint;
  final String previewHtml;
  final String sessionToken;
}
