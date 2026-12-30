import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:intl/intl.dart';
import '../providers/drafts_provider.dart';
import '../models/order_draft.dart';
import '../utils/app_toast.dart';
import 'new_order_screen.dart';
import 'sales_invoice_pdf_screen.dart';

class DraftsListScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  const DraftsListScreen({super.key, required this.session});

  @override
  State<DraftsListScreen> createState() => _DraftsListScreenState();
}

class _RenameDraftDialog extends StatefulWidget {
  final OrderDraft draft;
  const _RenameDraftDialog({required this.draft});

  @override
  State<_RenameDraftDialog> createState() => _RenameDraftDialogState();
}

class _RenameDraftDialogState extends State<_RenameDraftDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.draft.customTitle ?? '');
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final draft = widget.draft;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final provider = context.read<DraftsProvider>();
      await provider.saveDraft(OrderDraft(
        id: draft.id,
        customerId: draft.customerId,
        customerName: draft.customerName,
        updatedAt: DateTime.now(),
        items: draft.items,
        note: draft.note,
        currency: draft.currency,
        customTitle: _ctrl.text,
        clientRequestId: draft.clientRequestId,
      ));
      if (!mounted) return;
      Navigator.pop(context);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = context.read<DraftsProvider>().error ??
            'تعذرت إعادة تسمية المسودة: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('إعادة تسمية المسودة'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _ctrl,
            enabled: !_saving,
            decoration: const InputDecoration(labelText: 'اسم المسودة'),
          ),
          if (_error != null) ...[
            const SizedBox(height: 12),
            Text(_error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ],
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Text('حفظ'),
        ),
      ],
    );
  }
}

class _DraftsListScreenState extends State<DraftsListScreen> {
  bool _initialLoadPending = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await context.read<DraftsProvider>().loadDrafts();
      if (mounted) setState(() => _initialLoadPending = false);
    });
  }

  Future<void> _renameDraft(OrderDraft draft) async {
    await showDialog<void>(
      context: context,
      builder: (_) => _RenameDraftDialog(draft: draft),
    );
  }

  void _showPendingSubmissionMessage() {
    AppToast.show(
      context,
      'لا يمكن تعديل أو حذف مسودة إرسالها غير مؤكد. افتحها لإعادة الإرسال أو التأكد.',
      isError: true,
    );
  }

  Future<void> _confirmDelete(OrderDraft draft) async {
    final draftId = draft.id;
    if (draftId == null) return;
    var deleting = false;
    String? error;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            title: const Text('حذف المسودة'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('هل أنت متأكد من حذف هذه المسودة نهائياً؟'),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ],
              ],
            ),
            actions: [
              TextButton(
                onPressed: deleting ? null : () => Navigator.pop(dialogContext),
                child: const Text('إلغاء'),
              ),
              TextButton(
                onPressed: deleting
                    ? null
                    : () async {
                        setDialogState(() {
                          deleting = true;
                          error = null;
                        });
                        final provider = context.read<DraftsProvider>();
                        final deleted = await provider.deleteDraft(draftId);
                        if (!dialogContext.mounted) return;
                        if (deleted) {
                          Navigator.pop(dialogContext);
                          return;
                        }
                        setDialogState(() {
                          deleting = false;
                          error = provider.error ?? 'تعذر تأكيد حذف المسودة.';
                        });
                      },
                child: deleting
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('حذف', style: TextStyle(color: Colors.red)),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(
        title: const Text('مسوداتي'),
      ),
      body: Consumer<DraftsProvider>(
        builder: (context, provider, child) {
          if (_initialLoadPending || provider.isLoading) {
            return const Center(child: CircularProgressIndicator());
          }
          if (provider.drafts.isEmpty && provider.invalidDraftIds.isEmpty) {
            if (provider.error != null) {
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.error_outline,
                          size: 56, color: Theme.of(context).colorScheme.error),
                      const SizedBox(height: 12),
                      const Text('تعذر تحميل المسودات'),
                      const SizedBox(height: 8),
                      Text(
                        provider.error!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.error),
                      ),
                      const SizedBox(height: 16),
                      FilledButton.icon(
                        onPressed: provider.loadDrafts,
                        icon: const Icon(Icons.refresh),
                        label: const Text('إعادة المحاولة'),
                      ),
                    ],
                  ),
                ),
              );
            }
            return Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.note_add_outlined, size: 64, color: muted),
                  const SizedBox(height: 16),
                  Text('لا توجد مسودات حالياً', style: TextStyle(color: muted)),
                ],
              ),
            );
          }

          final bannerCount = provider.error == null ? 0 : 1;
          final invalidIds = provider.invalidDraftIds;
          final invalidCount = invalidIds.length;
          return ListView.builder(
            padding: const EdgeInsets.all(8),
            itemCount: bannerCount + invalidCount + provider.drafts.length,
            itemBuilder: (context, index) {
              if (index < bannerCount) {
                return Card(
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: ListTile(
                    leading: const Icon(Icons.warning_amber_outlined),
                    title: const Text('تعذر تحديث المسودات'),
                    subtitle: Text(provider.error!),
                    trailing: IconButton(
                      tooltip: 'إعادة المحاولة',
                      onPressed: provider.loadDrafts,
                      icon: const Icon(Icons.refresh),
                    ),
                  ),
                );
              }
              final afterBanner = index - bannerCount;
              if (afterBanner < invalidCount) {
                return Card(
                  margin: const EdgeInsets.only(bottom: 8),
                  color: Theme.of(context).colorScheme.errorContainer,
                  child: ListTile(
                    leading: const Icon(Icons.build_circle_outlined),
                    title: Text(
                        'مسودة تحتاج إصلاحًا (#${invalidIds[afterBanner]})'),
                    subtitle: const Text(
                        'بياناتها غير صالحة. لم تُحذف تلقائيًا؛ تواصل مع الدعم لإصلاحها.'),
                  ),
                );
              }
              final draft = provider.drafts[afterBanner - invalidCount];
              final isPendingSubmission = draft.clientRequestId != null;
              final muted = Theme.of(context).colorScheme.onSurfaceVariant;
              return Card(
                margin: const EdgeInsets.only(bottom: 8),
                child: ListTile(
                  title: Text(
                      draft.customTitle ??
                          (draft.customerName.isEmpty
                              ? 'طلب بدون زبون'
                              : draft.customerName),
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          'عدد البنود: ${draft.items.length} | المجموع: ${draft.total.toStringAsFixed(2)} ${draft.currency}'),
                      Text(
                          'آخر تعديل: ${DateFormat('yyyy-MM-dd HH:mm').format(draft.updatedAt)}',
                          style: const TextStyle(fontSize: 12)),
                      if (draft.clientRequestId != null)
                        const Text(
                            'إرسال غير مؤكد؛ افتح المسودة لإعادة المحاولة'),
                    ],
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'معاينة مسودة PDF',
                        icon: const Icon(Icons.picture_as_pdf_outlined),
                        onPressed: () {
                          final snapshot = <String, dynamic>{
                            'invoice_id': 'order-draft-${draft.id}',
                            'kind': 'order_draft',
                            'is_unsynced': true,
                            'sync_uncertain': draft.clientRequestId != null,
                            'invoice_date': draft.updatedAt.toIso8601String(),
                            'customer_name': draft.customerName,
                            'currency': draft.currency,
                            'subtotal': draft.total,
                            'net_total': draft.total,
                            'notes': draft.note,
                            'items': draft.items
                                .map((item) => {
                                      'code': item.productCode,
                                      'name_snapshot': item.productName,
                                      'quantity': item.quantity,
                                      'unit': item.unit,
                                      'unit_price': item.price,
                                      'line_total': item.quantity * item.price,
                                      'note': item.note,
                                    })
                                .toList(),
                          };
                          Navigator.push(
                            context,
                            MaterialPageRoute<void>(
                              builder: (_) =>
                                  SalesInvoicePdfScreen(invoice: snapshot),
                            ),
                          );
                        },
                      ),
                      IconButton(
                          tooltip: isPendingSubmission
                              ? 'إرسال غير مؤكد'
                              : 'تعديل الاسم',
                          icon: Icon(Icons.edit_outlined,
                              color: isPendingSubmission ? muted : null),
                          onPressed: isPendingSubmission
                              ? _showPendingSubmissionMessage
                              : () => _renameDraft(draft)),
                      IconButton(
                          tooltip: 'حذف المسودة',
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red),
                          onPressed: () => _confirmDelete(draft)),
                    ],
                  ),
                  onTap: () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(
                        builder: (context) => NewOrderScreen(
                          session: widget.session,
                          draft: draft,
                        ),
                      ),
                    );
                  },
                ),
              );
            },
          );
        },
      ),
    );
  }
}
