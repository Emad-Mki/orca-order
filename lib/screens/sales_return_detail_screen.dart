import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';
import 'sales_returns_screen.dart';

const Map<String, String> _returnStatusLabels = {
  'pending_approval': 'بانتظار الاعتماد',
  'settled': 'معتمد ومسوّى',
  'approved': 'معتمد',
  'rejected': 'مرفوض',
};

const Map<String, String> _settlementLabels = {
  'invoice_credit': 'خصم من الفاتورة',
  'customer_credit': 'رصيد دائن للزبون',
  'customer_credit_application': 'تطبيق رصيد دائن',
  'cash_refund': 'رد نقدي',
};

const Map<String, String> _dispositionLabels = {
  'restock': 'إعادة للمخزون',
  'damaged': 'تالف',
};

String _text(dynamic value) => value == null ? '' : value.toString();

String _amount(dynamic value) {
  final number = double.tryParse(_text(value));
  if (number == null) return _text(value).isEmpty ? '0' : _text(value);
  return number.toStringAsFixed(2);
}

/// Shows a sales return and exposes editing only while it awaits approval.
class SalesReturnDetailScreen extends StatefulWidget {
  const SalesReturnDetailScreen({required this.entry, super.key});

  final Map<String, dynamic> entry;

  @override
  State<SalesReturnDetailScreen> createState() =>
      _SalesReturnDetailScreenState();
}

class _SalesReturnDetailScreenState extends State<SalesReturnDetailScreen> {
  late Map<String, dynamic> _entry;
  bool _hasChanges = false;
  bool _allowPop = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    _entry = Map<String, dynamic>.from(widget.entry);
  }

  bool get _canEdit {
    final role = PermissionHelper.fromString(
      ApiService().currentUser?['role']?.toString() ?? '',
    );
    return {
      AppRole.admin,
      AppRole.accountant,
      AppRole.manager,
    }.contains(role);
  }

  Future<void> _edit() async {
    final header = Map<String, dynamic>.from(_entry['header'] as Map? ?? {});
    if (_editing || header['status'] != 'pending_approval' || !_canEdit) return;
    setState(() => _editing = true);
    try {
      final response = await ApiService().sales.getSalesReturnSources();
      final sources = response['sources'];
      if (sources is! List) {
        throw const FormatException('قائمة مصادر المرتجعات غير صالحة');
      }
      final sourceId = _text(header['original_order_id']).isNotEmpty
          ? _text(header['original_order_id'])
          : _text(header['original_invoice_id']);
      final sourceType = _text(header['source_type']);
      if (sourceType.isEmpty) {
        throw const FormatException('نوع مصدر المرتجع غير متوفر من الخادم');
      }
      final matchingSources = sources
          .whereType<Map>()
          .map((row) => Map<String, dynamic>.from(row))
          .where((row) =>
              row['source_id']?.toString() == sourceId &&
              row['source_type']?.toString() == sourceType);
      if (matchingSources.isEmpty) {
        throw const FormatException('مصدر المرتجع غير متاح للتعديل');
      }
      final source = matchingSources.first;
      final items = (source['items'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();
      if (!mounted) return;
      final saved = await showDialog<bool>(
        context: context,
        builder: (_) => SalesReturnCreateDialog(
          invoice: Map<String, dynamic>.from(source),
          items: items,
          existingReturn: _entry,
        ),
      );
      if (saved != true || !mounted) return;
      _hasChanges = true;
      final updated = await ApiService().sales.getSalesReturns(
            query: _text(header['return_id']),
          );
      final returns = updated['returns'];
      if (returns is! List) {
        throw const FormatException('استجابة المرتجع بعد التعديل غير صالحة');
      }
      final refreshed = returns.whereType<Map>().firstWhere(
            (row) =>
                ((row['header'] as Map?)?['return_id']?.toString() ?? '') ==
                _text(header['return_id']),
            orElse: () => const {},
          );
      if (refreshed.isEmpty) {
        throw const FormatException('لم يظهر المرتجع المعدل في القائمة');
      }
      setState(() => _entry = Map<String, dynamic>.from(refreshed));
      if (mounted) AppToast.show(context, 'تم حفظ تعديلات المرتجع');
    } catch (error) {
      if (!mounted) return;
      AppToast.show(context, 'تعذر تعديل المرتجع: $error', isError: true);
    } finally {
      if (mounted) setState(() => _editing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final header =
        Map<String, dynamic>.from(_entry['header'] as Map? ?? const {});
    final items = (_entry['items'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final allocations = (_entry['allocations'] as List? ?? const [])
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
    final status = _text(header['status']);
    final isOrder = _text(header['original_order_id']).isNotEmpty;
    final sourceLabel = isOrder ? 'الطلب' : 'الفاتورة';
    final sourceValue = _text(header['invoice_number']).isNotEmpty
        ? _text(header['invoice_number'])
        : (isOrder
            ? _text(header['original_order_id'])
            : _text(header['original_invoice_id']));
    final currency =
        _text(header['currency']).isEmpty ? 'USD' : _text(header['currency']);

    return PopScope<bool>(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        setState(() => _allowPop = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.of(context).pop(_hasChanges);
        });
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text('مرتجع ${_text(header['return_id'])}'),
          actions: [
            if (status == 'pending_approval' && _canEdit)
              IconButton(
                tooltip: 'تعديل المرتجع',
                icon: _editing
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.edit),
                onPressed: _editing ? null : _edit,
              ),
            if (status == 'settled')
              IconButton(
                tooltip: 'معاينة وطباعة فاتورة المرتجع',
                icon: const Icon(Icons.picture_as_pdf),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SalesReturnPdfScreen(entry: _entry),
                  ),
                ),
              ),
          ],
        ),
        body: ListView(
          padding: const EdgeInsets.all(12),
          children: [
            _Section(
              title: 'بيانات المرتجع',
              children: [
                _Row('الرقم', _text(header['return_id'])),
                _Row('التاريخ', _text(header['return_date'])),
                _Row(
                  'الحالة',
                  _returnStatusLabels[status] ??
                      (status.isEmpty
                          ? 'غير محددة'
                          : 'حالة غير معروفة: $status'),
                ),
                _Row('الزبون', _text(header['customer_name'])),
                _Row(sourceLabel, sourceValue),
                _Row('العملة', currency),
                _Row('السبب', _text(header['reason'])),
                if (_text(header['note']).isNotEmpty)
                  _Row('ملاحظات', _text(header['note'])),
              ],
            ),
            _Section(
              title: 'البنود (${items.length})',
              children: [
                if (items.isEmpty)
                  const Text('لا توجد بنود')
                else
                  for (final item in items) _ItemTile(item: item),
              ],
            ),
            _Section(
              title: 'الإجماليات',
              children: [
                _Row('الإجمالي قبل الحسم', _amount(header['subtotal'])),
                _Row('الحسم الموزع', _amount(header['discount_allocated'])),
                _Row('الصافي', '${_amount(header['net_total'])} $currency'),
              ],
            ),
            _Section(
              title: 'التسوية والاعتماد',
              children: [
                _Row(
                  'طريقة التسوية',
                  _settlementLabels[_text(header['settlement_method'])] ??
                      (_text(header['settlement_method']).isEmpty
                          ? '—'
                          : _text(header['settlement_method'])),
                ),
                if (allocations.isEmpty)
                  const _Row('حركات التسوية', 'لا توجد حركات بعد')
                else
                  for (final line in allocations)
                    _Row(
                      _settlementLabels[_text(line['allocation_type'])] ??
                          _text(line['allocation_type']),
                      '${_amount(line['amount_usd'])} USD'
                      '${_text(line['currency']) == 'SYP' ? ' · ${_text(line['amount'])} SYP' : ''}',
                    ),
                _Row('المنشئ', _text(header['created_by'])),
                _Row('المعتمد', _text(header['approved_by'])),
                _Row('تاريخ الاعتماد', _text(header['approved_at'])),
                _Row('تاريخ الاستلام', _text(header['received_at'])),
                _Row('آخر تحديث', _text(header['updated_at'])),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: TextStyle(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.start,
            ),
          ),
        ],
      ),
    );
  }
}

class _ItemTile extends StatelessWidget {
  const _ItemTile({required this.item});

  final Map<String, dynamic> item;

  @override
  Widget build(BuildContext context) {
    final name = _text(item['name_snapshot']).isNotEmpty
        ? _text(item['name_snapshot'])
        : _text(item['code']);
    final disposition = _text(item['disposition']);
    final received = _text(item['received_quantity']);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text(
            'الكمية: ${_text(item['quantity'])} ${_text(item['unit'])}'
            ' · السعر: ${_amount(item['unit_price'])}'
            ' · الإجمالي: ${_amount(item['gross_amount'])}',
          ),
          Text(
            'الحسم: ${_amount(item['discount_allocated'])}'
            ' · الصافي: ${_amount(item['net_amount'])}'
            '${disposition.isEmpty ? '' : ' · ${_dispositionLabels[disposition] ?? disposition}'}'
            '${received.isEmpty || received == '0' ? '' : ' · مستلم: $received'}',
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const Divider(height: 16),
        ],
      ),
    );
  }
}
