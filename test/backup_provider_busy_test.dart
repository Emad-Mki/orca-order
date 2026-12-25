import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/backup_models.dart';
import 'package:orca_order/providers/backup_provider.dart';
import 'package:orca_order/services/backup_service.dart';

class _BlockingBackupService extends BackupService {
  final Completer<BackupItem> createCompleter = Completer<BackupItem>();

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
      listBackups() async =>
          (backups: <BackupItem>[], storage: BackupStorage.empty);
}

void main() {
  test('reports busy instead of returning success-shaped null', () async {
    final service = _BlockingBackupService();
    final provider = BackupProvider(service: service);

    final firstRequest = provider.createBackup();
    expect(provider.isBusy, isTrue);

    final secondRequest = await provider.createBackup();
    expect(secondRequest.isBusy, isTrue);

    service.createCompleter.complete(
      const BackupItem(
        backupId: 'backup-1',
        name: 'Backup',
        type: 'manual',
        createdAt: null,
        createdBy: 'admin',
        sizeBytes: 0,
        rowCounts: {},
        appVersion: '',
        verificationStatus: 'pending',
        verifiedAt: null,
        pinned: false,
      ),
    );
    final result = await firstRequest;
    expect(result.isSuccess, isTrue);
    provider.dispose();
  });

  test('reports a failed operation separately from a busy one', () async {
    final service = _BlockingBackupService();
    final provider = BackupProvider(service: service);
    final request = provider.createBackup();
    service.createCompleter.completeError(StateError('backup failed'));

    final result = await request;
    expect(result.isSuccess, isFalse);
    expect(result.isBusy, isFalse);
    expect(result.error, isNotEmpty);
    expect(provider.isBusy, isFalse);
    provider.dispose();
  });
}
