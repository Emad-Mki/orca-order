import 'dart:ui' show Rect;

import '../models/audit_log_entry.dart';
import 'csv_export.dart';

const List<String> _csvHeaders = [
  'log_id',
  'timestamp',
  'user_name',
  'role',
  'action',
  'module',
  'entity',
  'entity_id',
  'entity_label',
  'status',
  'sensitive',
  'description',
  'old_value',
  'new_value',
  'notes',
];

/// بناء ملف CSV لسجل العمليات
String buildAuditCsv(List<AuditLogEntry> logs) {
  return buildCsv(
    _csvHeaders,
    logs.map((entry) => [
          entry.logId,
          entry.timestampDisplay,
          entry.userName,
          entry.role,
          entry.action,
          entry.module,
          entry.entity,
          entry.entityId,
          entry.entityLabel,
          entry.status,
          entry.isSensitive ? 'نعم' : 'لا',
          entry.description,
          entry.oldValue,
          entry.newValue,
          entry.notes,
        ]),
  );
}

/// مشاركة ملف CSV لسجل العمليات
Future<void> shareAuditCsv(String csv, {Rect? origin}) {
  final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
  return shareCsvFile(csv, fileName: 'audit_log_$stamp.csv', origin: origin);
}
