import 'package:flutter/material.dart';

import '../core/app_toast.dart';
import '../services/api_service.dart';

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
      final rows = response['rows'];
      if (rows is! List) throw const FormatException('قائمة التقرير غير صالحة');
      final overrides = response['overrides'];
      if (!mounted) return;
      setState(() {
        _rows = rows
            .whereType<Map>()
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        _overrides = overrides is List
            ? overrides
                .whereType<Map>()
                .map((row) => Map<String, dynamic>.from(row))
                .toList()
            : [];
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = AppToast.messageForError(error));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _money(dynamic raw) {
    final value = raw is num ? raw.toDouble() : double.tryParse('$raw') ?? 0;
    return '${value.toStringAsFixed(2)} USD';
  }

  Widget _customerCard(Map<String, dynamic> row, ThemeData theme) {
    final balance = (row['current_balance'] as num?)?.toDouble() ?? 0;
    final limit = (row['limit'] as num?)?.toDouble() ?? 0;
    final allowed = row['allowed'] == true;
    final review = row['needs_financial_review'] == true;
    final color = review || !allowed
        ? theme.colorScheme.error
        : theme.colorScheme.tertiary;
    return Card(
      child: ListTile(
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
                          if (_rows.isNotEmpty) ...[
                            Text('الحسابات القريبة أو المتجاوزة',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            for (final row in _rows) _customerCard(row, theme),
                          ],
                          if (_overrides.isNotEmpty) ...[
                            const SizedBox(height: 20),
                            Text('تجاوزات مسجلة بموافقة المدير',
                                style: theme.textTheme.titleMedium
                                    ?.copyWith(fontWeight: FontWeight.bold)),
                            const SizedBox(height: 8),
                            for (final row in _overrides)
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
                                ),
                              ),
                          ],
                        ],
                      ),
                    ),
    );
  }
}
