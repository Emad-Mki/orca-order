import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/audit_log_entry.dart';
import 'package:orca_order/services/audit_export_service.dart';

void main() {
  test('audit CSV includes machine-readable UTC and display timestamps', () {
    const entry = AuditLogEntry(
      logId: 'audit-1',
      timestamp: '2026-12-21T10:00:00Z',
      timestampDisplay: '2026/12/21 13:00',
      userId: 'user-1',
      userName: 'User',
      role: 'admin',
      action: 'PASSWORD_UPDATE',
      module: 'accounts',
      entity: 'Users',
      entityId: 'user-1',
      entityLabel: 'User',
      description: 'Updated password',
      oldValue: '{"password":"old-secret"}',
      newValue: '{"token":"new-secret"}',
      status: 'success',
      notes: 'private note',
      appVersion: '1',
      isSensitive: true,
    );

    final csv = buildAuditCsv([entry]);

    expect(csv, contains('timestamp_utc'));
    expect(csv, contains('timestamp_display'));
    expect(csv, contains('2026-12-21T10:00:00Z'));
    expect(csv, contains('2026/12/21 13:00'));
    expect(csv, isNot(contains('old-secret')));
    expect(csv, isNot(contains('new-secret')));
    expect(csv, isNot(contains('private note')));
    expect(csv, contains('[محجوب]'));
  });
}
