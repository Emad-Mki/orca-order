import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/audit_log_entry.dart';

AuditLogEntry _entry({
  String status = 'success',
  bool sensitive = false,
  String oldValue = '{"name":"Sam","password":"old-secret"}',
  String newValue = '{"name":"Pat","api_token":"new-secret"}',
  String notes = 'token=notes-secret contact user@example.com',
}) =>
    AuditLogEntry(
      logId: 'audit-1',
      timestamp: '2026-12-21T10:00:00Z',
      timestampDisplay: '2026/12/21 13:00',
      userId: 'user-1',
      userName: 'User',
      role: 'admin',
      action: 'UPDATE',
      module: 'accounts',
      entity: 'Users',
      entityId: 'user-2',
      entityLabel: 'User 2',
      description: 'Updated account',
      oldValue: oldValue,
      newValue: newValue,
      status: status,
      notes: notes,
      appVersion: '1',
      isSensitive: sensitive,
    );

void main() {
  test('sensitive audit entries conceal snapshots and notes', () {
    final entry = _entry(sensitive: true);

    expect(entry.oldMap.values, everyElement('[محجوبة للعملية الحساسة]'));
    expect(entry.safeOldValue, '[محجوب للعملية الحساسة]');
    expect(entry.safeNewValue, '[محجوب للعملية الحساسة]');
    expect(entry.safeNotes, '[محجوب]');
  });

  test('ordinary audit snapshots redact sensitive keys and inline secrets', () {
    final entry = _entry(
      oldValue:
          '{"name":"Sam","password":"old-secret","nested":{"email":"a@b.com"}}',
      newValue: 'token=raw-secret updated',
    );

    expect(entry.oldMap['password'], '[محجوب]');
    expect((entry.oldMap['nested'] as Map)['email'], '[محجوب]');
    expect(entry.safeNewValue, 'token=[محجوب] updated');
    expect(entry.safeNotes, contains('token=[محجوب]'));
    expect(entry.safeNotes, isNot(contains('user@example.com')));
  });

  test('unknown and unrecognized outcomes never imply success', () {
    expect(_entry(status: '').outcome, AuditOutcome.unknown);
    expect(_entry(status: 'future-state').outcome, AuditOutcome.other);
    expect(
        _entry(status: 'future-state').outcomeLabel, 'حالة أخرى: future-state');
    expect(_entry(status: 'failed').outcome, AuditOutcome.failed);
    expect(_entry(status: 'success').outcome, AuditOutcome.success);
  });
}
