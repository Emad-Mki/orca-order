import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/audit_log_entry.dart';
import 'package:orca_order/screens/audit_log_detail_screen.dart';

AuditLogEntry _entry({required bool sensitive, required String status}) =>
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
      entityId: '',
      entityLabel: 'User',
      description: 'Updated account',
      oldValue: '{"password":"old-secret"}',
      newValue: '{"token":"new-secret"}',
      status: status,
      notes: 'note-secret',
      appVersion: '1',
      isSensitive: sensitive,
    );

void main() {
  testWidgets('sensitive values are masked and unknown status is not success',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: AuditLogDetailScreen(
        entry: _entry(sensitive: true, status: 'future-status'),
      ),
    ));

    expect(find.text('حالة أخرى: future-status'), findsOneWidget);
    expect(find.text('نجاح'), findsNothing);
    expect(find.textContaining('old-secret'), findsNothing);
    expect(find.textContaining('new-secret'), findsNothing);
    expect(find.textContaining('note-secret'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
