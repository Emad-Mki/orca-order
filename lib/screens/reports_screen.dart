import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';
import 'sales_invoice_report_screen.dart';

class ReportsScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  const ReportsScreen({super.key, required this.session});

  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  Map<String, dynamic>? _reportData;
  String? _reportLoadError;
  Map<String, dynamic>? _discountReportData;
  String? _discountReportError;
  DateTime? _discountFromDate;
  DateTime? _discountToDate;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchReports();
  }

  Future<void> _fetchReports() async {
    setState(() => _isLoading = true);
    try {
      final role =
          PermissionHelper.fromString(widget.session['role']?.toString() ?? '');
      final data = role == AppRole.accountant
          ? <String, dynamic>{}
          : await ApiService().post({
              'action': 'getReports',
              'username': widget.session['username'],
              'token': widget.session['token'],
            });
      _reportLoadError = null;
      try {
        _discountReportData = await ApiService().post({
          'action': 'discounts_report',
          'username': widget.session['username'],
          'token': widget.session['token'],
          if (_discountFromDate != null)
            'from_date': _discountFromDate!.toIso8601String().substring(0, 10),
          if (_discountToDate != null)
            'to_date': _discountToDate!.toIso8601String().substring(0, 10),
        });
        _discountReportError = null;
      } catch (error) {
        _discountReportError = AppToast.messageForError(error);
      }
      if (mounted) {
        setState(() {
          _reportData = data;
          _isLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _reportData = {};
          _reportLoadError = AppToast.messageForError(e);
          _isLoading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) return const Center(child: CircularProgressIndicator());
    if (_reportData == null) {
      return const Center(child: Text('تعذر تحميل التقارير'));
    }

    final statusStats = _reportData!['statusStats'] as List? ?? [];
    final discountEntries =
        _discountReportData?['entries'] as List? ?? const [];
    final currencyTotals =
        Map<String, dynamic>.from(_discountReportData?['totals'] as Map? ?? {});
    final legacyUnposted =
        _discountReportData?['legacy_unposted'] as List? ?? const [];
    final theme = Theme.of(context);

    return RefreshIndicator(
      onRefresh: _fetchReports,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(Icons.receipt_long),
              title: const Text('تقرير فواتير المبيعات'),
              subtitle: const Text(
                  'الفواتير المرحلة أو الملغاة والإجماليات حسب العملة'),
              trailing: const Icon(Icons.chevron_left),
              onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                builder: (_) => const SalesInvoiceReportScreen(),
              )),
            ),
          ),
          if (_reportLoadError != null)
            Text('تعذر تحميل ملخص الطلبات: $_reportLoadError'),
          if (statusStats.isNotEmpty) ...[
            Text('حالة الطلبات',
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            AspectRatio(
              aspectRatio: 1.3,
              child: PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 40,
                  sections: statusStats.map((s) {
                    final double val = (s['value'] as num).toDouble();
                    return PieChartSectionData(
                      color: _getStatusColor(s['name']),
                      value: val,
                      title: '${_getStatusTextAr(s['name'])}\n$val',
                      radius: 60,
                      titleStyle: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: Colors.white),
                    );
                  }).toList(),
                ),
              ),
            ),
            const SizedBox(height: 24),
          ],
          const Text('توزيع المبيعات حسب المجموعة غير متاح حاليًا.'),
          Row(
            children: [
              Expanded(
                child: Text(
                  'حساب الحسومات',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
              ),
              IconButton(
                tooltip: 'نسخ تقرير الحسومات بصيغة CSV',
                onPressed: discountEntries.isEmpty
                    ? null
                    : () => _copyDiscountReport(discountEntries),
                icon: const Icon(Icons.file_download_outlined),
              ),
              IconButton(
                tooltip: 'تحديد فترة حساب الحسومات',
                onPressed: _chooseDiscountPeriod,
                icon: const Icon(Icons.date_range),
              ),
            ],
          ),
          Text(
            _discountFromDate == null && _discountToDate == null
                ? 'كل الفترات'
                : '${_discountFromDate?.toIso8601String().substring(0, 10) ?? 'البداية'}'
                    ' — ${_discountToDate?.toIso8601String().substring(0, 10) ?? 'اليوم'}',
            style: theme.textTheme.bodySmall,
          ),
          if (_discountReportError != null)
            Text('تعذر تحميل حساب الحسومات: $_discountReportError'),
          if (_discountReportData != null) ...[
            Text(
              currencyTotals.entries
                  .where((entry) => entry.key.startsWith('currency:'))
                  .map((entry) =>
                      '${entry.key.substring('currency:'.length)}: ${entry.value}')
                  .join(' · '),
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 8),
            ...discountEntries.reversed.take(30).map((entry) {
              final row = Map<String, dynamic>.from(entry as Map);
              return Card(
                child: ListTile(
                  dense: true,
                  title: Text(
                    '${row['customer_name'] ?? row['customer_id'] ?? 'غير محدد'}'
                    ' · ${row['amount']} ${row['currency']}',
                  ),
                  subtitle: Text(
                    '${row['created_at'] ?? ''} · ${row['reason'] ?? ''}'
                    ' · ${row['source_id'] ?? ''}',
                  ),
                ),
              );
            }),
            if (discountEntries.isEmpty)
              const Text('لا توجد حركات حسم للفترة المحددة.'),
            if (legacyUnposted.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                'فروقات تاريخية تحتاج مراجعة المدير',
                style: theme.textTheme.titleSmall?.copyWith(
                  color: theme.colorScheme.error,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Text(
                'لم تُنشأ قيود تصحيح تلقائيًا. راجع كل فاتورة وسجل الإجراء يدويًا.',
              ),
              ...legacyUnposted.map((entry) {
                final row = Map<String, dynamic>.from(entry as Map);
                return ListTile(
                  dense: true,
                  leading:
                      Icon(Icons.warning_amber, color: theme.colorScheme.error),
                  title: Text(
                    '${row['source_id']} · ${row['amount']} ${row['currency']}',
                  ),
                  subtitle: Text(
                    '${row['customer_name'] ?? row['customer_id'] ?? ''}'
                    ' · ${row['created_at'] ?? ''}',
                  ),
                );
              }),
            ],
          ],
        ],
      ),
    );
  }

  Future<void> _chooseDiscountPeriod() async {
    final now = DateTime.now();
    final from = await showDatePicker(
      context: context,
      initialDate: _discountFromDate ?? DateTime(now.year, 1, 1),
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year + 5),
      helpText: 'بداية فترة الحسومات',
    );
    if (!mounted || from == null) return;
    final to = await showDatePicker(
      context: context,
      initialDate: _discountToDate ?? now,
      firstDate: from,
      lastDate: DateTime(now.year + 5),
      helpText: 'نهاية فترة الحسومات',
    );
    if (!mounted || to == null) return;
    setState(() {
      _discountFromDate = from;
      _discountToDate = to;
    });
    await _fetchReports();
  }

  Future<void> _copyDiscountReport(List entries) async {
    const columns = [
      'created_at',
      'discount_entry_id',
      'source_type',
      'source_id',
      'customer_name',
      'discount_type',
      'discount_input',
      'amount',
      'currency',
      'reason',
      'created_by',
    ];
    String csvValue(dynamic value) {
      final text = (value ?? '').toString().replaceAll('"', '""');
      return '"$text"';
    }

    final lines = <String>[columns.join(',')];
    for (final entry in entries) {
      final row = Map<String, dynamic>.from(entry as Map);
      lines.add(columns.map((key) => csvValue(row[key])).join(','));
    }
    await Clipboard.setData(ClipboardData(text: lines.join('\r\n')));
    if (mounted) {
      AppToast.show(context, 'تم نسخ تقرير الحسومات بصيغة CSV');
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'submitted':
        return Colors.orange;
      case 'priced':
        return Theme.of(context).colorScheme.primary;
      case 'customer_confirmed':
        return Colors.purple;
      case 'approved':
        return Colors.green;
      case 'delivered':
        return Theme.of(context).colorScheme.onSurfaceVariant;
      default:
        return Theme.of(context).colorScheme.outline;
    }
  }

  String _getStatusTextAr(String status) {
    switch (status.toLowerCase()) {
      case 'submitted':
        return 'جديدة';
      case 'priced':
        return 'مسعرة';
      case 'customer_confirmed':
        return 'مؤكدة من العميل';
      case 'approved':
        return 'معتمدة';
      case 'delivered':
        return 'تم التسليم';
      default:
        return status;
    }
  }
}
