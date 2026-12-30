import '../models/backup_models.dart';
import 'api_service.dart';

/// طبقة الوصول لإجراءات backup_* في Code.gs.
/// الصلاحيات تُفرض في الخادم؛ هذه الطبقة لا تتحقق من الدور.
class BackupService {
  BackupService({ApiService? api}) : _api = api ?? ApiService();

  final ApiService _api;

  static const String restoreConfirmText = 'استعادة';

  Future<Map<String, dynamic>> _send(Map<String, dynamic> body) =>
      _api.post(body, useCache: false);

  Future<BackupItem> createBackup() async {
    final res = await _send({'action': 'backup_create'});
    return BackupItem.fromJson(_map(res['backup']));
  }

  Future<({List<BackupItem> backups, BackupStorage storage})> listBackups() async {
    final res = await _send({'action': 'backup_list'});
    final raw = res['backups'];
    final backups = raw is List
        ? raw.whereType<Map>().map((e) => BackupItem.fromJson(_cast(e))).toList()
        : <BackupItem>[];
    return (
      backups: backups,
      storage: BackupStorage.fromJson(_nullableMap(res['storage'])),
    );
  }

  Future<({BackupStatus status, BackupStorage storage, bool maintenance, BackupSettings settings})>
      getStatus() async {
    final res = await _send({'action': 'backup_status'});
    return (
      status: BackupStatus.fromJson(_nullableMap(res['status'])),
      storage: BackupStorage.fromJson(_nullableMap(res['storage'])),
      maintenance: res['maintenance'] == true,
      settings: BackupSettings.fromJson(_nullableMap(res['settings'])),
    );
  }

  Future<List<BackupLogEntry>> listLogs() async {
    final res = await _send({'action': 'backup_logs'});
    final raw = res['logs'];
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map((e) => BackupLogEntry.fromJson(_cast(e)))
        .toList();
  }

  Future<BackupSettings> getSettings() async {
    final res = await _send({'action': 'backup_settings_get'});
    return BackupSettings.fromJson(_nullableMap(res['settings']));
  }

  Future<BackupSettings> updateSettings(
    BackupSettings current, {
    required String schedule,
    required int hour,
    required int weekday,
    required String notifyEmail,
    required bool emailEnabled,
  }) async {
    final res = await _send({
      'action': 'backup_settings_update',
      ...current.toUpdateBody(
        schedule: schedule,
        hour: hour,
        weekday: weekday,
        notifyEmail: notifyEmail,
        emailEnabled: emailEnabled,
      ),
    });
    return BackupSettings.fromJson(_nullableMap(res['settings']));
  }

  Future<BackupItem> setPinned(String backupId, bool pinned) async {
    final res = await _send({
      'action': 'backup_pin',
      'backup_id': backupId,
      'pinned': pinned,
    });
    return BackupItem.fromJson(_map(res['backup']));
  }

  Future<BackupItem> verifyBackup(String backupId) async {
    final res = await _send({'action': 'backup_verify', 'backup_id': backupId});
    return BackupItem.fromJson(_map(res['backup']));
  }

  Future<void> deleteBackup(String backupId) async {
    await _send({'action': 'backup_delete', 'backup_id': backupId});
  }

  Future<RestorePreview> previewRestore(
    String backupId, {
    List<String>? sheets,
  }) async {
    final res = await _send({
      'action': 'backup_restore_preview',
      'backup_id': backupId,
      if (sheets != null) 'sheets': sheets,
    });
    return RestorePreview.fromJson(res);
  }

  /// يتطلب كتابة كلمة "استعادة" وكلمة مرور المدير.
  /// الاستعادة تُنفَّذ على خطوات؛ نكرر الطلب نفسه حتى يكتمل (has_more = false).
  Future<Map<String, dynamic>> restore({
    required String backupId,
    required String password,
    required String previewToken,
    List<String>? sheets,
  }) async {
    final Map<String, dynamic> body = {
      'backup_id': backupId,
      'confirm_text': restoreConfirmText,
      'password': password,
      'preview_token': previewToken,
      if (sheets != null) 'sheets': sheets,
    };
    var res = await _send(body);
    while (res['has_more'] == true) {
      res = await _send(body);
    }
    return res;
  }

  static Map<String, dynamic> _cast(Map source) =>
      Map<String, dynamic>.from(source);

  static Map<String, dynamic> _map(dynamic value) =>
      value is Map ? _cast(value) : <String, dynamic>{};

  static Map<String, dynamic>? _nullableMap(dynamic value) =>
      value is Map ? _cast(value) : null;
}
