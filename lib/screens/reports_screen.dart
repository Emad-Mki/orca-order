import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import '../services/api_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';
import 'sales_invoice_report_screen.dart';
import 'credit_limit_report_screen.dart';

class ReportsScreen extends StatefulWidget {
  final Map<String, dynamic> session;
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>)?
      reportLoader;
  const ReportsScreen({super.key, required this.session, this.reportLoader});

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
  bool _summaryLoading = true;
  bool _discountLoading = true;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _fetchReports();
  }

  @override
  void dispose() {
    _loadGeneration++;
    super.dispose();
  }

  Future<Map<String, dynamic>> _post(Map<String, dynamic> request) =>
      widget.reportLoader?.call(request) ?? ApiService().post(request);

  Future<void> _fetchReports() async {
    final generation = ++_loadGeneration;
    final role =
        PermissionHelper.fromString(widget.session['role']?.toString() ?? '');
    setState(() {
      _summaryLoading = role != AppRole.accountant;
      _discountLoading = true;
      _reportLoadError = null;
      _discountReportError = null;
    });

    Future<void> loadSummary() async {
      if (role == AppRole.accountant) return;
      try {
        final data = await _post({
          'action': 'getReports',
          'username': widget.session['username'],
          'token': widget.session['token'],
        });
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _reportData = data);
      } catch (error) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _reportData = null;
          _reportLoadError = AppToast.messageForError(error);
        });
      } finally {
        if (mounted && generation == _loadGeneration) {
          setState(() => _summaryLoading = false);
        }
      }
    }

    Future<void> loadDiscounts() async {
      try {
        final data = await _post({
          'action': 'discounts_report',
          'username': widget.session['username'],
          'token': widget.session['token'],
          if (_discountFromDate != null)
            'from_date': _discountFromDate!.toIso8601String().substring(0, 10),
          if (_discountToDate != null)
            'to_date': _discountToDate!.toIso8601String().substring(0, 10),
        });
        if (!mounted || generation != _loadGeneration) return;
        setState(() => _discountReportData = data);
      } catch (error) {
        if (!mounted || generation != _loadGeneration) return;
        setState(() {
          _discountReportData = null;
          _discountReportError = AppToast.messageForError(error);
        });
      } finally {
        if (mounted && generation == _loadGeneration) {
          setState(() => _discountLoading = false);
        }
      }
    }

    await Future.wait([loadSummary(), loadDiscounts()]);
  }

  @override
  Widget build(BuildContext context) {
    final statusStats = (_reportData?['statusStats'] as List? ?? const [])
        .whereType<Map>()
        .where((row) =>
            row['name'] is String &&
            row['value'] is num &&
            (row['value'] as num) > 0)
        .toList();
    final discountEntries =
        _discountReportData?['entries'] as List? ?? const [];
    final currencyTotals =
        Map<String, dynamic>.from(_discountReportData?['totals'] as Map? ?? {});
    final legacyUnposted =
        _discountReportData?['legacy_unposted'] as List? ?? const [];
    final theme = Theme.of(context);

    final showSummary =
        PermissionHelper.fromString(widget.session['role']?.toString() ?? '') !=
            AppRole.accountant;
    return Scaffold(
      appBar: AppBar(
        title: const Text('التقارير'),
        actions: [
          IconButton(
            tooltip: 'تحديث',
            onPressed:
                _summaryLoading || _discountLoading ? null : _fetchReports,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _fetchReports,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
          children: [
            Text('نظرة على أعمالك',
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('تابع التقارير المتاحة وحركات الحسومات في مكان واحد',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            const SizedBox(height: 20),
            _sectionTitle(context, 'تقارير المبيعات'),
            if ({AppRole.admin, AppRole.manager, AppRole.accountant}.contains(
                PermissionHelper.fromString(
                    widget.session['role']?.toString() ?? '')))
              Card(
                clipBehavior: Clip.antiAlias,
                child: ListTile(
                  leading: _iconBox(context, Icons.speed_outlined),
                  title: const Text('تقرير حد السحب',
                      style: TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: const Text('الحسابات المتجاوزة أو القريبة من الحد'),
                  trailing: const Icon(Icons.chevron_left),
                  onTap: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                        builder: (_) => const CreditLimitReportScreen()),
                  ),
                ),
              ),
            Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                leading: _iconBox(context, Icons.receipt_long_outlined),
                title: const Text('تقرير فواتير المبيعات',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                subtitle: const Text(
                    'الفواتير المرحلة أو الملغاة والإجماليات حسب العملة'),
                trailing: const Icon(Icons.chevron_left),
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => const SalesInvoiceReportScreen(),
                )),
              ),
            ),
            if (showSummary) ...[
              const SizedBox(height: 20),
              _sectionTitle(context, 'ملخص الطلبات'),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: _summaryLoading
                      ? _loadingSection(context, 'جارٍ تحميل ملخص الطلبات')
                      : _reportLoadError != null
                          ? _message(context, Icons.error_outline,
                              'تعذر تحميل ملخص الطلبات: $_reportLoadError',
                              isError: true)
                          : statusStats.isEmpty
                              ? _message(context, Icons.inbox_outlined,
                                  'لا توجد طلبات لعرضها.')
                              : Column(
                                  children: [
                                    SizedBox(
                                      height: 170,
                                      child: PieChart(PieChartData(
                                        sectionsSpace: 2,
                                        centerSpaceRadius: 38,
                                        sections: statusStats.map((s) {
                                          final name = s['name'] as String;
                                          return PieChartSectionData(
                                            color: _getStatusColor(name),
                                            value:
                                                (s['value'] as num).toDouble(),
                                            title: '',
                                            radius: 38,
                                          );
                                        }).toList(),
                                      )),
                                    ),
                                    const SizedBox(height: 12),
                                    Wrap(
                                      spacing: 16,
                                      runSpacing: 10,
                                      children: statusStats.map((s) {
                                        final name = s['name'] as String;
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.circle,
                                                size: 10,
                                                color: _getStatusColor(name)),
                                            const SizedBox(width: 6),
                                            Text(
                                                '${_getStatusTextAr(name)} · ${s['value']}'),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                  ],
                                ),
                ),
              ),
            ],
            const SizedBox(height: 20),
            _sectionTitle(context, 'حساب الحسومات'),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ActionChip(
                          avatar:
                              const Icon(Icons.date_range_outlined, size: 18),
                          label: Text(_discountFromDate == null &&
                                  _discountToDate == null
                              ? 'كل الفترات'
                              : '${_discountFromDate?.toIso8601String().substring(0, 10) ?? 'البداية'}'
                                  ' — ${_discountToDate?.toIso8601String().substring(0, 10) ?? 'اليوم'}'),
                          onPressed:
                              _discountLoading ? null : _chooseDiscountPeriod,
                        ),
                        TextButton.icon(
                          onPressed: _discountLoading || discountEntries.isEmpty
                              ? null
                              : () => _copyDiscountReport(discountEntries),
                          icon: const Icon(Icons.copy_outlined, size: 18),
                          label: const Text('نسخ CSV'),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_discountLoading)
                      _loadingSection(context, 'جارٍ تحميل الحسومات')
                    else if (_discountReportError != null)
                      _message(context, Icons.error_outline,
                          'تعذر تحميل حساب الحسومات: $_discountReportError',
                          isError: true)
                    else if (_discountReportData != null) ...[
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: currencyTotals.entries
                            .where((entry) => entry.key.startsWith('currency:'))
                            .map((entry) => Chip(
                                  label: Text(
                                      '${entry.key.substring('currency:'.length)}: ${entry.value}'),
                                ))
                            .toList(),
                      ),
                      if (discountEntries.isEmpty)
                        _message(context, Icons.inbox_outlined,
                            'لا توجد حركات حسم للفترة المحددة.')
                      else ...[
                        const SizedBox(height: 8),
                        Text('أحدث الحركات (حتى 30 حركة)',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold)),
                        ...discountEntries.reversed.take(30).map((entry) {
                          final row = Map<String, dynamic>.from(entry as Map);
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: _iconBox(context, Icons.sell_outlined),
                            title: Text(
                                '${row['customer_name'] ?? row['customer_id'] ?? 'غير محدد'}'
                                ' · ${row['amount']} ${row['currency']}'),
                            subtitle: Text(
                                '${row['created_at'] ?? ''} · ${row['reason'] ?? ''}'
                                ' · ${row['source_id'] ?? ''}'),
                          );
                        }),
                      ],
                      if (legacyUnposted.isNotEmpty) ...[
                        const Divider(height: 28),
                        Text('فروقات تاريخية تحتاج مراجعة المدير',
                            style: theme.textTheme.titleSmall?.copyWith(
                                color: theme.colorScheme.error,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 4),
                        const Text(
                            'لم تُنشأ قيود تصحيح تلقائيًا. راجع كل فاتورة وسجل الإجراء يدويًا.'),
                        ...legacyUnposted.map((entry) {
                          final row = Map<String, dynamic>.from(entry as Map);
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            leading: Icon(Icons.warning_amber,
                                color: theme.colorScheme.error),
                            title: Text(
                                '${row['source_id']} · ${row['amount']} ${row['currency']}'),
                            subtitle: Text(
                                '${row['customer_name'] ?? row['customer_id'] ?? ''}'
                                ' · ${row['created_at'] ?? ''}'),
                          );
                        }),
                      ],
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(title,
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.bold)),
      );

  Widget _iconBox(BuildContext context, IconData icon) => Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primaryContainer,
          borderRadius: BorderRadius.circular(12),
        ),
        child:
            Icon(icon, color: Theme.of(context).colorScheme.onPrimaryContainer),
      );

  Widget _loadingSection(BuildContext context, String label) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: Row(children: [
          const SizedBox.square(
              dimension: 20, child: CircularProgressIndicator(strokeWidth: 2)),
          const SizedBox(width: 12),
          Expanded(
              child:
                  Text(label, style: Theme.of(context).textTheme.bodyMedium)),
        ]),
      );

  Widget _message(BuildContext context, IconData icon, String text,
      {bool isError = false}) {
    final color = isError
        ? Theme.of(context).colorScheme.error
        : Theme.of(context).colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Icon(icon, size: 20, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: color))),
      ]),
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
