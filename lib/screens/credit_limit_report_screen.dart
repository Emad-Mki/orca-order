import 'package:flutter/material.dart';

import '../core/app_toast.dart';
import '../services/csv_export.dart';
import '../services/api_service.dart';
import 'customer_statement_screen.dart';
import 'order_details_screen.dart';
import 'sales_invoices_screen.dart';

class CreditLimitReportScreen extends StatefulWidget {
  const CreditLimitReportScreen({super.key});

  @override
  State<CreditLimitReportScreen> createState() =>
      _CreditLimitReportScreenState();
}

class _CreditLimitReportScreenState extends State<CreditLimitReportScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _rows = [];
  List<Map<String, dynamic>> _overrides = [];
  final TextEditingController _searchController = TextEditingController();
  String _sortBy = 'excess';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final response = await ApiService().customers.getCreditLimitReport();
      final rows = _validatedRows(
        response['rows'],
        'الحسابات',
        requireCustomerId: true,
      );
      final overrides = _validatedRows(
        response['overrides'],
        'التجاوزات',
        allowMissingAmounts: true,
      );
      if (!mounted) return;
      setState(() {
        _rows = rows;
        _overrides = overrides;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = AppToast.messageForError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  List<Map<String, dynamic>> _validatedRows(
    dynamic rawRows,
    String label, {
    bool allowMissingAmounts = false,
    bool requireCustomerId = false,
  }) {
    if (rawRows is! List) {
      throw FormatException('استجابة تقرير $label لا تحتوي قائمة صالحة.');
    }
    return List<Map<String, dynamic>>.generate(rawRows.length, (index) {
      final raw = rawRows[index];
      if (raw is! Map) {
        throw FormatException('عنصر $label رقم ${index + 1} ليس سجلًا صالحًا.');
      }
      final row = Map<String, dynamic>.from(raw);
      if (requireCustomerId &&
          (row['customer_id'] == null ||
              row['customer_id'].toString().trim().isEmpty)) {
        throw FormatException(
            'معرف العميل مفقود في سجل التقرير رقم ${index + 1}.');
      }
      for (final field in const ['current_balance', 'limit']) {
        final value = row[field];
        if (value == null || value.toString().trim().isEmpty) {
          if (allowMissingAmounts) {
            row[field] = null;
            continue;
          }
          throw FormatException(
            'قيمة $field مفقودة في سجل التقرير رقم ${index + 1}.',
          );
        }
        final parsed = value is num
            ? value.toDouble()
            : double.tryParse(value.toString().trim());
        if (parsed == null || !parsed.isFinite) {
          throw FormatException(
            'قيمة $field غير صالحة في سجل التقرير رقم ${index + 1}.',
          );
        }
        row[field] = parsed;
      }
      return row;
    }, growable: false);
  }

  String _money(dynamic raw) {
    if (raw == null) return 'غير متاح';
    final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
    if (value == null || !value.isFinite) return 'غير متاح';
    return '${value.toStringAsFixed(2)} USD';
  }

  double _number(dynamic raw) => raw is num ? raw.toDouble() : 0;

  String _csvMoney(dynamic raw) {
    if (raw == null) return '';
    final value = raw is num ? raw.toDouble() : double.tryParse('$raw');
    return value == null || !value.isFinite ? '' : value.toStringAsFixed(2);
  }

  String _customerSearchText(Map<String, dynamic> row) =>
      '${row['customer_name'] ?? ''} ${row['customer_id'] ?? ''}';

  List<Map<String, dynamic>> get _visibleRows {
    final query = _searchController.text.trim().toLowerCase();
    final rows = _rows.where((row) {
      return query.isEmpty ||
          _customerSearchText(row).toLowerCase().contains(query);
    }).toList();
    rows.sort((a, b) {
      if (_sortBy == 'name') {
        return _customerSearchText(a)
            .toLowerCase()
            .compareTo(_customerSearchText(b).toLowerCase());
      }
      final aExcess = _number(a['current_balance']) - _number(a['limit']);
      final bExcess = _number(b['current_balance']) - _number(b['limit']);
      return bExcess.compareTo(aExcess);
    });
    return rows;
  }

  List<Map<String, dynamic>> get _visibleOverrides {
    final query = _searchController.text.trim().toLowerCase();
    return _overrides.where((row) {
      final searchable =
          '${_customerSearchText(row)} ${row['entity_type'] ?? ''} ${row['entity_id'] ?? ''} ${row['reason'] ?? ''}';
      return query.isEmpty || searchable.toLowerCase().contains(query);
    }).toList();
  }

  void _openCustomer(Map<String, dynamic> row) {
    final customerId = row['customer_id']?.toString();
    if (customerId == null || customerId.isEmpty) return;
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => CustomerStatementScreen(customerId: customerId),
    ));
  }

  void _openDocument(Map<String, dynamic> row) {
    final entityId = row['entity_id']?.toString();
    if (entityId == null || entityId.isEmpty) return;
    if (row['entity_type'] == 'invoice') {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => SalesInvoicesScreen(
          session: ApiService().currentUser ?? const <String, dynamic>{},
          initialInvoiceId: entityId,
        ),
      ));
    } else {
      Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => OrderDetailsScreen(
          orderId: entityId,
          session: ApiService().currentUser,
        ),
      ));
    }
  }

  Future<void> _exportCsv() async {
    try {
      final rows = <List<String>>[
        ..._visibleRows.map((row) => [
              'حساب',
              _customerSearchText(row).trim(),
              _csvMoney(row['current_balance']),
              _csvMoney(row['limit']),
              (row['needs_financial_review'] == true)
                  ? 'يحتاج مراجعة مالية'
                  : '—',
              '',
              '',
            ]),
        ..._visibleOverrides.map((row) => [
              'تجاوز مسجل',
              _customerSearchText(row).trim(),
              _csvMoney(row['current_balance']),
              _csvMoney(row['limit']),
              row['reason']?.toString() ?? '',
              row['entity_type']?.toString() ?? '',
              row['entity_id']?.toString() ?? '',
            ]),
      ];
      await shareCsvFile(
        buildCsv(
          const [
            'النوع',
            'العميل',
            'الرصيد USD',
            'حد الائتمان USD',
            'الحالة / السبب',
            'نوع المستند',
            'معرف المستند',
          ],
          rows,
        ),
        fileName:
            'credit_limit_report_${DateTime.now().millisecondsSinceEpoch}.csv',
      );
    } catch (error) {
      if (mounted) {
        AppToast.show(
          context,
          'تعذر تصدير التقرير: ${AppToast.messageForError(error)}',
          isError: true,
        );
      }
    }
  }

  Widget _customerCard(Map<String, dynamic> row, ThemeData theme) {
    final balance = _number(row['current_balance']);
    final limit = _number(row['limit']);
    final allowed = row['allowed'] == true;
    final review = row['needs_financial_review'] == true;
    final color = review || !allowed
        ? theme.colorScheme.error
        : theme.colorScheme.tertiary;
    return Card(
      child: ListTile(
        onTap: row['customer_id'] == null ? null : () => _openCustomer(row),
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: .12),
          child: Icon(
            review
                ? Icons.help_outline
                : allowed
                    ? Icons.warning_amber_outlined
                    : Icons.block_outlined,
            color: color,
          ),
        ),
        title: Text(
          row['customer_name']?.toString() ??
              row['customer_id']?.toString() ??
              '',
          style: const TextStyle(fontWeight: FontWeight.bold),
        ),
        subtitle: Text(
          'الرصيد: ${_money(balance)} · الحد: ${_money(limit)}\n'
          '${review ? 'يحتاج مراجعة مالية' : 'المتجاوز: ${_money((balance - limit).clamp(0, double.infinity))}'}',
        ),
        isThreeLine: true,
        trailing: row['customer_id'] == null
            ? null
            : const Icon(Icons.account_balance_outlined),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('تقرير حد السحب'),
        actions: [
          IconButton(
            tooltip: 'تصدير CSV',
            onPressed: _loading ? null : _exportCsv,
            icon: const Icon(Icons.download_outlined),
          ),
          IconButton(
            tooltip: 'تحديث',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_error!),
                      TextButton(
                          onPressed: _load,
                          child: const Text('إعادة المحاولة')),
                    ],
                  ),
                )
              : _rows.isEmpty && _overrides.isEmpty
                  ? const Center(
                      child: Text('لا توجد حسابات قريبة من حد السحب'))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView(
                        padding: const EdgeInsets.all(12),
                        children: [
                          TextField(
                            controller: _searchController,
                            onChanged: (_) => setState(() {}),
                            decoration: InputDecoration(
                              labelText: 'بحث بالعميل أو معرف المستند',
                              prefixIcon: const Icon(Icons.search),
                              suffixIcon: _searchController.text.isEmpty
                                  ? null
                                  : IconButton(
                                      onPressed: () {
                                        _searchController.clear();
                                        setState(() {});
                                      },
                                      icon: const Icon(Icons.clear),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          DropdownButtonFormField<String>(
                            initialValue: _sortBy,
                            decoration: const InputDecoration(
                              labelText: 'ترتيب الحسابات',
                            ),
                            items: const [
                              DropdownMenuItem(
                                value: 'excess',
                                child: Text('الأعلى تجاوزًا أولًا'),
                              ),
                              DropdownMenuItem(
                                value: 'name',
                                child: Text('الاسم أبجديًا'),
                              ),
                            ],
                            onChanged: (value) {
                              if (value != null) {
                                setState(() => _sortBy = value);
                              }
                            },
                          ),
                          if (_visibleRows.isNotEmpty) ...[
                            Text('الحسابات القريبة أو المتجاوزة',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            for (final row in _visibleRows)
                              _customerCard(row, theme),
                          ],
                          if (_visibleOverrides.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            Text('تجاوزات مسجلة بموافقة المدير',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            for (final row in _visibleOverrides)
                              Card(
                                child: ListTile(
                                  leading: const Icon(
                                      Icons.admin_panel_settings_outlined),
                                  title: Text(
                                      '${row['customer_name'] ?? row['customer_id'] ?? ''}'
                                      ' · ${row['entity_type'] == 'invoice' ? 'فاتورة' : 'طلب'} ${row['entity_id'] ?? ''}'),
                                  subtitle: Text(
                                      '${row['created_at'] ?? ''} · ${row['reason'] ?? ''}'
                                      '\nالرصيد ${_money(row['current_balance'])} · الحد ${_money(row['limit'])}'),
                                  isThreeLine: true,
                                  trailing: IconButton(
                                    tooltip: 'فتح المستند',
                                    onPressed: row['entity_id'] == null
                                        ? null
                                        : () => _openDocument(row),
                                    icon: const Icon(Icons.open_in_new),
                                  ),
                                ),
                              ),
                          ],
                          if (_visibleRows.isEmpty && _visibleOverrides.isEmpty)
                            const Padding(
                              padding: EdgeInsets.all(24),
                              child: Center(
                                child: Text('لا توجد نتائج مطابقة للبحث'),
                              ),
                            ),
                        ],
                      ),
                    ),
    );
  }
}
