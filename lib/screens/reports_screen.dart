import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../order_status_mapper.dart';
import '../services/api_service.dart';
import '../services/csv_export.dart';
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

  static const Set<String> _knownOrderStatuses = {
    'pending',
    'submitted',
    'pricing',
    'customer_changed',
    'processing',
    'draft',
    'priced',
    'fixed',
    'customer_confirmed',
    'confirmed',
    'accepted',
    'approved',
    'ready_for_shipping',
    'prepared',
    'preparing',
    'warehouse',
    'picking',
    'shipping',
    'shipped',
    'delivered',
    'completed',
    'finished',
    'cancelled',
    'canceled',
    'rejected',
    'void',
  };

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
        final data = await _post({'action': 'getReports'});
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
          if (_discountFromDate != null)
            'from_date': _dateOnly(_discountFromDate!),
          if (_discountToDate != null) 'to_date': _dateOnly(_discountToDate!),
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
    final rawStatusStats = _reportData?['statusStats'];
    final statusStats = <Map<String, dynamic>>[];
    var invalidStatusCount = 0;
    if (rawStatusStats is List) {
      for (final raw in rawStatusStats) {
        if (raw is! Map ||
            raw['name'] is! String ||
            (raw['name'] as String).trim().isEmpty ||
            raw['value'] is! num ||
            !(raw['value'] as num).isFinite ||
            (raw['value'] as num) < 0) {
          invalidStatusCount++;
          continue;
        }
        statusStats.add(Map<String, dynamic>.from(raw));
      }
    } else if (rawStatusStats != null) {
      invalidStatusCount++;
    }
    final chartStatusStats =
        statusStats.where((row) => (row['value'] as num) > 0).toList();

    final rawEntries = _discountReportData?['entries'];
    final discountEntries = <Map<String, dynamic>>[];
    var invalidDiscountEntries = 0;
    if (rawEntries is List) {
      for (final entry in rawEntries) {
        if (entry is Map && entry.keys.every((key) => key is String)) {
          discountEntries.add(Map<String, dynamic>.from(entry));
        } else {
          invalidDiscountEntries++;
        }
      }
    } else if (_discountReportData != null) {
      invalidDiscountEntries++;
    }

    final rawTotals = _discountReportData?['totals'];
    final currencyTotals = <String, dynamic>{};
    var invalidDiscountTotals = 0;
    if (rawTotals is Map) {
      for (final entry in rawTotals.entries) {
        final key = entry.key;
        final value = entry.value;
        if (key is! String || key.isEmpty ||
            value is! num || !value.isFinite || value < 0) {
          invalidDiscountTotals++;
          continue;
        }
        currencyTotals[key] = value;
      }
    } else if (_discountReportData != null) {
      invalidDiscountTotals++;
    }

    final rawLegacy = _discountReportData?['legacy_unposted'];
    final legacyUnposted = <Map<String, dynamic>>[];
    var invalidLegacyEntries = 0;
    if (rawLegacy is List) {
      for (final entry in rawLegacy) {
        if (entry is Map && entry.keys.every((key) => key is String)) {
          legacyUnposted.add(Map<String, dynamic>.from(entry));
        } else {
          invalidLegacyEntries++;
        }
      }
    } else if (rawLegacy != null) {
      invalidLegacyEntries++;
    }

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
                          : chartStatusStats.isEmpty
                              ? invalidStatusCount > 0
                                  ? _message(
                                      context,
                                      Icons.warning_amber_outlined,
                                      'تعذر تصنيف $invalidStatusCount سجل حالة بسبب بيانات غير صالحة؛ '
                                      'قد لا يطابق الملخص عدد الطلبات.',
                                      isError: true,
                                    )
                                  : _message(context, Icons.inbox_outlined,
                                      'لا توجد طلبات لعرضها.')
                              : Column(
                                  children: [
                                    if (chartStatusStats.isNotEmpty)
                                      SizedBox(
                                        height: 170,
                                        child: PieChart(PieChartData(
                                          sectionsSpace: 2,
                                          centerSpaceRadius: 38,
                                          sections: chartStatusStats.map((s) {
                                            final name = s['name'] as String;
                                            return PieChartSectionData(
                                              color: _getStatusColor(name),
                                              value: (s['value'] as num)
                                                  .toDouble(),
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
                                      children: chartStatusStats.map((s) {
                                        final name = s['name'] as String;
                                        return Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.circle,
                                                size: 10,
                                                color: _getStatusColor(name)),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                '${_getStatusTextAr(name)} · ${s['value']}',
                                                softWrap: true,
                                              ),
                                            ),
                                          ],
                                        );
                                      }).toList(),
                                    ),
                                    if (invalidStatusCount > 0) ...[
                                      const SizedBox(height: 12),
                                      _message(
                                        context,
                                        Icons.warning_amber_outlined,
                                        'تعذر تصنيف $invalidStatusCount سجل حالة بسبب بيانات غير صالحة؛ '
                                        'قد لا يطابق الملخص عدد الطلبات.',
                                        isError: true,
                                      ),
                                    ],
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
                              : '${_discountFromDate == null ? 'البداية' : _dateOnly(_discountFromDate!)}'
                                  ' — ${_discountToDate == null ? 'اليوم' : _dateOnly(_discountToDate!)}'),
                          onPressed:
                              _discountLoading ? null : _chooseDiscountPeriod,
                        ),
                        TextButton.icon(
                          onPressed: _discountLoading ||
                                  (discountEntries.isEmpty &&
                                      legacyUnposted.isEmpty)
                              ? null
                              : () => _shareDiscountReport(
                                  discountEntries, legacyUnposted),
                          icon: const Icon(Icons.share_outlined, size: 18),
                          label: const Text('مشاركة CSV'),
                        ),
                      ],
                    ),
                    const Padding(
                      padding: EdgeInsets.only(top: 4),
                      child: Text(
                        'الفترة المحددة تطبق على الحسومات فقط؛ ملخص الطلبات يعرض جميع الفترات.',
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_discountLoading)
                      _loadingSection(context, 'جارٍ تحميل الحسومات')
                    else if (_discountReportError != null)
                      _message(context, Icons.error_outline,
                          'تعذر تحميل حساب الحسومات: $_discountReportError',
                          isError: true)
                    else if (_discountReportData != null) ...[
                      if (invalidDiscountEntries > 0 ||
                          invalidLegacyEntries > 0 ||
                          invalidDiscountTotals > 0)
                        _message(
                          context,
                          Icons.warning_amber_outlined,
                          'استجابة الحسومات تحتوي $invalidDiscountEntries بندًا غير صالح '
                          'و$invalidLegacyEntries فرقًا غير صالح و$invalidDiscountTotals إجماليًا غير صالح. '
                          'تم استبعادها من العرض والنسخ.',
                          isError: true,
                        ),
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
                      if (discountEntries.isEmpty &&
                          invalidDiscountEntries == 0)
                        _message(context, Icons.inbox_outlined,
                            'لا توجد حركات حسم للفترة المحددة.')
                      else if (discountEntries.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text('أحدث الحركات (حتى 30 حركة)',
                            style: theme.textTheme.titleSmall
                                ?.copyWith(fontWeight: FontWeight.bold)),
                        ...discountEntries.reversed.take(30).map((entry) {
                          final row = Map<String, dynamic>.from(entry);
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
                          final row = Map<String, dynamic>.from(entry);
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

  Future<void> _shareDiscountReport(
    List<Map<String, dynamic>> entries,
    List<Map<String, dynamic>> legacyUnposted,
  ) async {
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
    final rows = <List<String>>[];
    for (final entry in entries) {
      final row = Map<String, dynamic>.from(entry);
      rows.add(columns.map((key) => row[key]?.toString() ?? '').toList());
    }
    for (final entry in legacyUnposted) {
      final row = Map<String, dynamic>.from(entry);
      rows.add([
        row['created_at']?.toString() ?? '',
        '',
        row['source_type']?.toString() ?? '',
        row['source_id']?.toString() ?? '',
        row['customer_name']?.toString() ??
            row['customer_id']?.toString() ??
            '',
        'legacy_unposted',
        '',
        row['amount']?.toString() ?? '',
        row['currency']?.toString() ?? '',
        row['warning']?.toString() ?? '',
        '',
      ]);
    }
    final csv = buildCsv(columns, rows);
    await shareCsvFile(
      csv,
      fileName: 'discount_report_${DateTime.now().millisecondsSinceEpoch}.csv',
    );
    if (mounted) {
      AppToast.show(context, 'تم إنشاء تقرير الحسومات بصيغة CSV');
    }
  }

  Color _getStatusColor(String status) {
    final key = status.trim().toLowerCase();
    if (!_knownOrderStatuses.contains(key)) {
      return Theme.of(context).colorScheme.outline;
    }
    return Color(OrderStatusMapper.getStatusColorHex(key));
  }

  String _getStatusTextAr(String status) {
    final key = status.trim().toLowerCase();
    if (!_knownOrderStatuses.contains(key)) {
      return status.trim().isEmpty ? 'حالة غير محددة' : 'حالة أخرى: $status';
    }
    return OrderStatusMapper.getArabicStatus(key);
  }

  static String _dateOnly(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-'
      '${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';
}
