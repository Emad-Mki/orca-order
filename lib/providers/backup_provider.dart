import 'package:flutter/foundation.dart';

import '../models/backup_models.dart';
import '../services/api_service.dart';
import '../services/backup_service.dart';

/// نتيجة عملية في مزود النسخ الاحتياطي.
class BackupActionResult {
  final bool isSuccess;
  final bool isBusy;
  final String? error;

  BackupActionResult._(this.isSuccess, this.isBusy, this.error);
  factory BackupActionResult.success() => BackupActionResult._(true, false, null);
  factory BackupActionResult.busy() => BackupActionResult._(false, true, null);
  factory BackupActionResult.failure(String error) => BackupActionResult._(false, false, error);
}

/// حالة شاشة النسخ الاحتياطي.
class BackupProvider extends ChangeNotifier {
  BackupProvider({BackupService? service})
      : _service = service ?? BackupService();

  final BackupService _service;

  bool _adminLoading = false;
  String? _adminLoadError;
  bool _logsLoading = false;
  String? _logsLoadError;
  String? _busyAction;
  int _adminGen = 0;
  int _logsGen = 0;

  BackupStatus _status = BackupStatus.empty;
  BackupStorage _storage = BackupStorage.empty;
  BackupSettings _settings = BackupSettings.defaults;
  List<BackupItem> _backups = const [];
  List<BackupLogEntry> _logs = const [];
  bool _maintenance = false;
  bool _hasLoaded = false;

  bool get adminLoading => _adminLoading;
  String? get adminLoadError => _adminLoadError;
  bool get logsLoading => _logsLoading;
  String? get logsLoadError => _logsLoadError;
  String? get busyAction => _busyAction;
  bool get isBusy => _busyAction != null;
  BackupStatus get status => _status;
  BackupStorage get storage => _storage;
  BackupSettings get settings => _settings;
  List<BackupItem> get backups => _backups;
  List<BackupLogEntry> get logs => _logs;
  bool get maintenance => _maintenance;
  bool get hasLoaded => _hasLoaded;
  String get _scopeIdentity =>
      '${ApiService().token ?? ''}|'
      '${ApiService().currentUser?['user_id'] ?? ApiService().currentUser?['username'] ?? ''}';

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
    final gen = ++_adminGen;
    final requestScope = _scopeIdentity;
    _adminLoading = true;
    _adminLoadError = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _service.getStatus(),
        _service.listBackups(),
      ]);
      if (gen != _adminGen || requestScope != _scopeIdentity) return;
      final st = results[0] as ({
        BackupStatus status,
        BackupStorage storage,
        bool maintenance,
        BackupSettings settings,
      });
      final list =
          results[1] as ({List<BackupItem> backups, BackupStorage storage});
      _status = st.status;
      _settings = st.settings;
      _maintenance = st.maintenance;
      _backups = list.backups;
      _storage = list.storage.unavailable ? st.storage : list.storage;
      _hasLoaded = true;
    } catch (error) {
      if (gen == _adminGen && requestScope == _scopeIdentity) {
        _adminLoadError = messageFor(error);
      }
    } finally {
      if (gen == _adminGen && requestScope == _scopeIdentity) {
        _adminLoading = false;
        notifyListeners();
      }
    }
  }

  Future<void> loadLogs() async {
    final gen = ++_logsGen;
    final requestScope = _scopeIdentity;
    _logsLoading = true;
    _logsLoadError = null;
    notifyListeners();
    try {
      final list = await _service.listLogs();
      if (gen != _logsGen || requestScope != _scopeIdentity) return;
      _logs = list;
      _hasLoaded = true;
    } catch (error) {
      if (gen == _logsGen && requestScope == _scopeIdentity) {
        _logsLoadError = messageFor(error);
      }
    } finally {
      if (gen == _logsGen && requestScope == _scopeIdentity) {
        _logsLoading = false;
        notifyListeners();
      }
    }
  }

  Future<BackupActionResult> _run(String action, Future<void> Function() op) async {
    if (_busyAction != null) return BackupActionResult.busy();
    _busyAction = action;
    notifyListeners();
    try {
      await op();
      await loadAdmin();
      return BackupActionResult.success();
    } catch (e) {
      final error = messageFor(e);
      await loadAdmin();
      return BackupActionResult.failure(error);
    } finally {
      _busyAction = null;
      notifyListeners();
    }
  }

  Future<BackupActionResult> createBackup() => _run('create', () async {
        await _service.createBackup();
      });

  Future<BackupActionResult> setPinned(BackupItem item, bool pinned) =>
      _run('pin:${item.backupId}', () async {
        await _service.setPinned(item.backupId, pinned);
      });

  Future<BackupActionResult> verify(BackupItem item) =>
      _run('verify:${item.backupId}', () async {
        await _service.verifyBackup(item.backupId);
      });

  Future<BackupActionResult> delete(BackupItem item) =>
      _run('delete:${item.backupId}', () async {
        await _service.deleteBackup(item.backupId);
      });

  Future<BackupActionResult> saveSettings({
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
  Future<RestorePreview> previewRestore(BackupItem item,
          {List<String>? sheets}) =>
      _service.previewRestore(item.backupId, sheets: sheets);

  /// يعيد [BackupActionResult] يوضح النجاح أو الفشل أو الانشغال.
  Future<BackupActionResult> restore(
    BackupItem item, {
    required String password,
    required String previewToken,
    List<String>? sheets,
  }) =>
      _run('restore', () async {
        await _service.restore(
          backupId: item.backupId,
          password: password,
          previewToken: previewToken,
          sheets: sheets,
        );
      });
}
