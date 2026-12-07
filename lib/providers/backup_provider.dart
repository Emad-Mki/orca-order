import 'package:flutter/foundation.dart';

import '../models/backup_models.dart';
import '../services/api_service.dart';
import '../services/backup_service.dart';

/// حالة شاشة النسخ الاحتياطي. الدوال تُرجع null عند النجاح أو رسالة خطأ عربية.
class BackupProvider extends ChangeNotifier {
  BackupProvider({BackupService? service})
      : _service = service ?? BackupService();

  final BackupService _service;

  bool _isLoading = false;
  String? _loadError;
  String? _busyAction;

  BackupStatus _status = BackupStatus.empty;
  BackupStorage _storage = BackupStorage.empty;
  BackupSettings _settings = BackupSettings.defaults;
  List<BackupItem> _backups = const [];
  List<BackupLogEntry> _logs = const [];
  bool _maintenance = false;
  bool _hasLoaded = false;

  bool get isLoading => _isLoading;
  String? get loadError => _loadError;
  String? get busyAction => _busyAction;
  bool get isBusy => _busyAction != null;
  BackupStatus get status => _status;
  BackupStorage get storage => _storage;
  BackupSettings get settings => _settings;
  List<BackupItem> get backups => _backups;
  List<BackupLogEntry> get logs => _logs;
  bool get maintenance => _maintenance;
  bool get hasLoaded => _hasLoaded;

  static String messageFor(Object error) {
    if (error is ApiException) {
      if (error.code == 'MAINTENANCE') {
        return 'التطبيق في وضع الصيانة بسبب استعادة جارية. حاول لاحقاً.';
      }
      if (error.code == 'BACKUP_CONFLICT') {
        return 'تغيّرت الإعدادات من مستخدم آخر. أعد التحميل ثم حاول مجدداً.';
      }
      if (error.message.isNotEmpty) return error.message;
    }
    return 'حدث خطأ غير متوقع. حاول مرة أخرى.';
  }

  Future<void> loadAdmin() async {
    _isLoading = true;
    _loadError = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _service.getStatus(),
        _service.listBackups(),
      ]);
      final st = results[0] as ({
        BackupStatus status,
        BackupStorage storage,
        bool maintenance,
        BackupSettings settings,
      });
      final list = results[1] as ({List<BackupItem> backups, BackupStorage storage});
      _status = st.status;
      _settings = st.settings;
      _maintenance = st.maintenance;
      _backups = list.backups;
      _storage = list.storage.unavailable ? st.storage : list.storage;
      _hasLoaded = true;
    } catch (error) {
      _loadError = messageFor(error);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<void> loadLogs() async {
    _isLoading = true;
    _loadError = null;
    notifyListeners();
    try {
      _logs = await _service.listLogs();
      _hasLoaded = true;
    } catch (error) {
      _loadError = messageFor(error);
    } finally {
      _isLoading = false;
      notifyListeners();
    }
  }

  Future<String?> _run(String action, Future<void> Function() op) async {
    if (_busyAction != null) return null;
    _busyAction = action;
    notifyListeners();
    String? error;
    try {
      await op();
    } catch (e) {
      error = messageFor(e);
    } finally {
      _busyAction = null;
      notifyListeners();
    }
    await loadAdmin();
    return error;
  }

  Future<String?> createBackup() => _run('create', () async {
        await _service.createBackup();
      });

  Future<String?> setPinned(BackupItem item, bool pinned) =>
      _run('pin:${item.backupId}', () async {
        await _service.setPinned(item.backupId, pinned);
      });

  Future<String?> verify(BackupItem item) => _run('verify:${item.backupId}', () async {
        await _service.verifyBackup(item.backupId);
      });

  Future<String?> delete(BackupItem item) => _run('delete:${item.backupId}', () async {
        await _service.deleteBackup(item.backupId);
      });

  Future<String?> saveSettings({
    required String schedule,
    required int hour,
    required int weekday,
    required String notifyEmail,
    required bool emailEnabled,
  }) =>
      _run('settings', () async {
        _settings = await _service.updateSettings(
          _settings,
          schedule: schedule,
          hour: hour,
          weekday: weekday,
          notifyEmail: notifyEmail,
          emailEnabled: emailEnabled,
        );
      });

  /// يُرمي الخطأ الأصلي؛ استخدم [messageFor] لعرضه.
  Future<RestorePreview> previewRestore(BackupItem item, {List<String>? sheets}) =>
      _service.previewRestore(item.backupId, sheets: sheets);

  /// يعيد null عند النجاح، أو رسالة الخطأ.
  Future<String?> restore(BackupItem item, {required String password, List<String>? sheets}) =>
      _run('restore', () async {
        await _service.restore(
          backupId: item.backupId,
          password: password,
          sheets: sheets,
        );
      });
}
