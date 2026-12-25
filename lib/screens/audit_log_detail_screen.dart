import 'dart:convert';

import 'package:flutter/material.dart';

import '../models/audit_log_entry.dart';
import 'audit_log_screen.dart';
import 'customer_statement_screen.dart';
import 'order_details_screen.dart';

/// تفاصيل عملية واحدة مع مقارنة القيم القديمة والجديدة جنباً إلى جنب
class AuditLogDetailScreen extends StatelessWidget {
  final AuditLogEntry entry;
  final Map<String, dynamic>? session;

  const AuditLogDetailScreen({super.key, required this.entry, this.session});

  String _format(dynamic value) {
    if (value == null) return '—';
    if (value is Map || value is List) return jsonEncode(value);
    final text = value.toString();
    return text.isEmpty ? '—' : text;
  }

  void _openEntity(BuildContext context) {
    final id = entry.entityId;
    if (id.isEmpty) return;
    switch (entry.entity) {
      case 'Orders':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => OrderDetailsScreen(orderId: id, session: session),
          ),
        );
        break;
      case 'Customers':
        Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => CustomerStatementScreen(customerId: id),
          ),
        );
        break;
    }
  }

  bool get _canOpenEntity =>
      entry.entityId.isNotEmpty &&
      (entry.entity == 'Orders' || entry.entity == 'Customers');

  Widget _headerCard(BuildContext context, AuditVisual visual) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              backgroundColor: visual.color.withValues(alpha: 0.15),
              child: Icon(visual.icon, color: visual.color),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.safeDescription.isNotEmpty
                        ? entry.safeDescription
                        : entry.action,
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      _tag(auditModuleLabel(entry.module), scheme.primary),
                      _tag(
                        entry.outcomeLabel,
                        entry.isFailed
                            ? scheme.error
                            : entry.isSuccess
                                ? Colors.green
                                : scheme.onSurfaceVariant,
                      ),
                      if (entry.isSensitive) _tag('حساسة', Colors.orange),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tag(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        text,
        style:
            TextStyle(color: color, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _infoRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '—' : value,
              style: theme.textTheme.bodyMedium,
            ),
          ),
        ],
      ),
    );
  }

  Widget _diffTable(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final oldMap = entry.oldMap;
    final newMap = entry.newMap;
    final keys = <String>{...oldMap.keys, ...newMap.keys}.toList();

    if (keys.isEmpty) {
      return _rawValues(context);
    }

    Widget cell(String text, {bool bold = false, Color? color}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
          child: Text(
            text,
            style: TextStyle(
              fontWeight: bold ? FontWeight.bold : FontWeight.normal,
              color: color,
              fontSize: 13,
            ),
          ),
        );

    final rows = <TableRow>[
      TableRow(
        decoration: BoxDecoration(color: scheme.surfaceContainerHighest),
        children: [
          cell('الحقل', bold: true),
          cell('قبل', bold: true),
          cell('بعد', bold: true),
        ],
      ),
      for (final key in keys)
        TableRow(
          decoration: BoxDecoration(
            color: _format(oldMap[key]) != _format(newMap[key])
                ? scheme.primary.withValues(alpha: 0.06)
                : null,
          ),
          children: [
            cell(key, bold: true),
            cell(_format(oldMap[key]), color: scheme.error),
            cell(_format(newMap[key]), color: Colors.green.shade700),
          ],
        ),
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Table(
          border: TableBorder.symmetric(
            inside: BorderSide(color: scheme.outlineVariant),
          ),
          columnWidths: const {
            0: FlexColumnWidth(1.2),
            1: FlexColumnWidth(1),
            2: FlexColumnWidth(1),
          },
          children: rows,
        ),
      ),
    );
  }

  /// يعرض القيم الخام عند عدم قدرتها على التحويل إلى خرائط
  Widget _rawValues(BuildContext context) {
    if (entry.safeOldValue.isEmpty && entry.safeNewValue.isEmpty) {
      return const SizedBox.shrink();
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _infoRow(context, 'القيمة القديمة', entry.safeOldValue),
            _infoRow(context, 'القيمة الجديدة', entry.safeNewValue),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visual = auditVisualFor(entry);
    return Scaffold(
      appBar: AppBar(title: const Text('تفاصيل العملية')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _headerCard(context, visual),
          const SizedBox(height: 12),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                children: [
                  _infoRow(context, 'المستخدم', entry.safeUserName),
                  _infoRow(context, 'الدور', auditRoleLabel(entry.role)),
                  _infoRow(context, 'الوقت', entry.timestampDisplay),
                  _infoRow(context, 'الكيان', entry.safeEntityLabel),
                  _infoRow(context, 'رقم الكيان', entry.entityId),
                  _infoRow(context, 'الإصدار', entry.appVersion),
                  _infoRow(context, 'المعرّف', entry.logId),
                  if (entry.safeNotes.isNotEmpty)
                    _infoRow(context, 'ملاحظات', entry.safeNotes),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'القيم قبل وبعد التعديل',
            style: Theme.of(context)
                .textTheme
                .titleSmall
                ?.copyWith(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 8),
          _diffTable(context),
          if (_canOpenEntity) ...[
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => _openEntity(context),
              icon: const Icon(Icons.open_in_new),
              label: Text(
                entry.entity == 'Orders'
                    ? 'الذهاب إلى الطلب'
                    : 'الذهاب إلى كشف العميل',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
