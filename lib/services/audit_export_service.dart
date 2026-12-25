import 'dart:ui' show Rect;

import '../models/audit_log_entry.dart';
import 'csv_export.dart';

const List<String> _csvHeaders = [
  'log_id',
  'timestamp_utc',
  'timestamp_display',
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
          entry.timestamp,
          entry.timestampDisplay,
          entry.safeUserName,
          entry.role,
          entry.action,
          entry.module,
          entry.entity,
          entry.entityId,
          entry.safeEntityLabel,
          entry.status,
          entry.isSensitive ? 'نعم' : 'لا',
          entry.safeDescription,
          entry.safeOldValue,
          entry.safeNewValue,
          entry.safeNotes,
        ]),
  );
}

/// مشاركة ملف CSV لسجل العمليات
Future<void> shareAuditCsv(String csv, {Rect? origin}) {
  final stamp = DateTime.now().toUtc().millisecondsSinceEpoch;
  return shareCsvFile(csv, fileName: 'audit_log_$stamp.csv', origin: origin);
}
