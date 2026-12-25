import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/backup_models.dart';
import 'package:orca_order/providers/backup_provider.dart';
import 'package:orca_order/screens/backup_settings_screen.dart';
import 'package:orca_order/services/backup_service.dart';
import 'package:provider/provider.dart';

const _backup = BackupItem(
  backupId: 'backup-1',
  name: 'نسخة اختبار',
  type: 'manual',
  createdAt: null,
  createdBy: 'admin',
  sizeBytes: 0,
  rowCounts: {},
  appVersion: '',
  verificationStatus: 'ok',
  verifiedAt: null,
  pinned: false,
);

class _BackupService extends BackupService {
  final createCompleter = Completer<BackupItem>();
  int restores = 0;

  @override
  Future<BackupItem> createBackup() => createCompleter.future;

  @override
  Future<
      ({
        BackupStatus status,
        BackupStorage storage,
        bool maintenance,
        BackupSettings settings,
      })> getStatus() async => (
        status: BackupStatus.empty,
        storage: BackupStorage.empty,
        maintenance: false,
        settings: BackupSettings.defaults,
      );

  @override
  Future<({List<BackupItem> backups, BackupStorage storage})>
      listBackups() async => (backups: [_backup], storage: BackupStorage.empty);

  @override
  Future<RestorePreview> previewRestore(String backupId,
          {List<String>? sheets}) async =>
      const RestorePreview(
        backup: _backup,
        sheets: [
          RestoreSheetPreview(
            name: 'Orders',
            backupRows: 1,
            currentRows: 1,
            columnsBlank: [],
            columnsDropped: [],
            requiredBy: [],
            dependencies: [],
          ),
        ],
        excludedSheets: [],
        previewToken: 'preview',
        dependenciesMap: {},
      );

  @override
  Future<Map<String, dynamic>> restore({
    required String backupId,
    required String password,
    required String previewToken,
    List<String>? sheets,
  }) async {
    restores++;
    return {'success': true};
  }
}

void main() {
  testWidgets('busy restore stays open and can be retried', (tester) async {
    tester.view.physicalSize = const Size(1200, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final service = _BackupService();
    await tester.pumpWidget(MaterialApp(
      home: BackupSettingsScreen(
        session: const {'role': 'admin'},
        service: service,
      ),
    ));
    await tester.pumpAndSettle();
    final menu = find.byType(PopupMenuButton<String>);
    await tester.ensureVisible(menu);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('استعادة...'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'استعادة');
    await tester.enterText(find.byType(TextField).at(1), 'password');
    await tester.pumpAndSettle();

    final button = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'استعادة'),
    );
    expect(button.onPressed, isNotNull);
    final context = tester.element(menu);
    final provider = Provider.of<BackupProvider>(context, listen: false);
    final running = provider.createBackup();
    button.onPressed!();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('استعادة نسخة'), findsOneWidget);
    expect(find.textContaining('لم تُنفذ الاستعادة'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(find.widgetWithText(FilledButton, 'استعادة'))
          .onPressed,
      isNull,
    );
    expect(service.restores, 0);

    service.createCompleter.complete(_backup);
    await running;
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'استعادة'));
    await tester.pumpAndSettle();
    expect(find.text('استعادة نسخة'), findsNothing);
    expect(service.restores, 1);
    expect(tester.takeException(), isNull);
  });
}
