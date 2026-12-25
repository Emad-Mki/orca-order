// نماذج النسخ الاحتياطي — مطابقة لاستجابات backup_* في Code.gs

int _asInt(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

String _asString(dynamic value) => value?.toString() ?? '';

DateTime? _asDate(dynamic value) {
  final text = _asString(value);
  if (text.isEmpty) return null;
  return DateTime.tryParse(text)?.toLocal();
}

class BackupItem {
  final String backupId;
  final String name;
  final String type;
  final DateTime? createdAt;
  final String createdBy;
  final int sizeBytes;
  final Map<String, int> rowCounts;
  final String appVersion;
  final String verificationStatus;
  final DateTime? verifiedAt;
  final bool pinned;

  const BackupItem({
    required this.backupId,
    required this.name,
    required this.type,
    required this.createdAt,
    required this.createdBy,
    required this.sizeBytes,
    required this.rowCounts,
    required this.appVersion,
    required this.verificationStatus,
    required this.verifiedAt,
    required this.pinned,
  });

  bool get isHealthy => verificationStatus == 'ok';

  factory BackupItem.fromJson(Map<String, dynamic> json) {
    final rawCounts = json['row_counts'];
    final counts = <String, int>{};
    if (rawCounts is Map) {
      rawCounts.forEach((key, value) => counts[key.toString()] = _asInt(value));
    }
    return BackupItem(
      backupId: _asString(json['backup_id']),
      name: _asString(json['name']),
      type: _asString(json['type']),
      createdAt: _asDate(json['created_at']),
      createdBy: _asString(json['created_by']),
      sizeBytes: _asInt(json['size_bytes']),
      rowCounts: counts,
      appVersion: _asString(json['app_version']),
      verificationStatus: _asString(json['verification_status']).isEmpty
          ? 'pending'
          : _asString(json['verification_status']),
      verifiedAt: _asDate(json['verified_at']),
      pinned: json['pinned'] == true,
    );
  }
}

class BackupStorage {
  final int usedBytes;
  final int limitBytes;
  final bool warning;
  final bool unavailable;

  const BackupStorage({
    required this.usedBytes,
    required this.limitBytes,
    required this.warning,
    required this.unavailable,
  });

  static const empty = BackupStorage(
    usedBytes: 0,
    limitBytes: 0,
    warning: false,
    unavailable: false,
  );

  factory BackupStorage.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    return BackupStorage(
      usedBytes: _asInt(json['used_bytes']),
      limitBytes: _asInt(json['limit_bytes']),
      warning: json['warning'] == true,
      unavailable: json['unavailable'] == true,
    );
  }
}

class BackupStatus {
  final DateTime? lastSuccessAt;
  final String lastSuccessBackupId;
  final DateTime? lastAttemptAt;
  final DateTime? lastFailureAt;
  final String lastErrorCode;
  final String lastErrorMessage;

  const BackupStatus({
    required this.lastSuccessAt,
    required this.lastSuccessBackupId,
    required this.lastAttemptAt,
    required this.lastFailureAt,
    required this.lastErrorCode,
    required this.lastErrorMessage,
  });

  static const empty = BackupStatus(
    lastSuccessAt: null,
    lastSuccessBackupId: '',
    lastAttemptAt: null,
    lastFailureAt: null,
    lastErrorCode: '',
    lastErrorMessage: '',
  );

  /// true عندما لا توجد نسخة ناجحة خلال 48 ساعة (أو لا توجد أصلاً).
  bool get isStale {
    final last = lastSuccessAt;
    if (last == null) return true;
    return DateTime.now().difference(last) > const Duration(hours: 48);
  }

  factory BackupStatus.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    return BackupStatus(
      lastSuccessAt: _asDate(json['last_success_at']),
      lastSuccessBackupId: _asString(json['last_success_backup_id']),
      lastAttemptAt: _asDate(json['last_attempt_at']),
      lastFailureAt: _asDate(json['last_failure_at']),
      lastErrorCode: _asString(json['last_error_code']),
      lastErrorMessage: _asString(json['last_error_message']),
    );
  }
}

class BackupSettings {
  final String schedule; // off | daily | weekly
  final int hour;
  final int weekday; // 1..7
  final String notifyEmail;
  final bool emailEnabled;
  final String version;

  const BackupSettings({
    required this.schedule,
    required this.hour,
    required this.weekday,
    required this.notifyEmail,
    required this.emailEnabled,
    required this.version,
  });

  static const defaults = BackupSettings(
    schedule: 'off',
    hour: 2,
    weekday: 1,
    notifyEmail: '',
    emailEnabled: false,
    version: '',
  );

  factory BackupSettings.fromJson(Map<String, dynamic>? json) {
    if (json == null) return defaults;
    final schedule = _asString(json['schedule']);
    return BackupSettings(
      schedule: const {'off', 'daily', 'weekly'}.contains(schedule)
          ? schedule
          : 'off',
      hour: _asInt(json['hour']).clamp(0, 23),
      weekday: (_asInt(json['weekday']) == 0 ? 1 : _asInt(json['weekday']))
          .clamp(1, 7),
      notifyEmail: _asString(json['notify_email']),
      emailEnabled: json['email_enabled'] == true,
      version: _asString(json['version']),
    );
  }

  /// الحقول المرسلة إلى backup_settings_update (على المستوى الأعلى).
  Map<String, dynamic> toUpdateBody({
    required String schedule,
    required int hour,
    required int weekday,
    required String notifyEmail,
    required bool emailEnabled,
  }) {
    return {
      'schedule': schedule,
      'hour': hour,
      'weekday': weekday,
      'notify_email': notifyEmail,
      'email_enabled': emailEnabled,
      'expected_version': version,
    };
  }
}

class BackupLogEntry {
  final String logId;
  final String action;
  final String userId;
  final String entityId;
  final Map<String, dynamic> details;
  final DateTime? createdAt;

  const BackupLogEntry({
    required this.logId,
    required this.action,
    required this.userId,
    required this.entityId,
    required this.details,
    required this.createdAt,
  });

  factory BackupLogEntry.fromJson(Map<String, dynamic> json) {
    final details = json['details'];
    return BackupLogEntry(
      logId: _asString(json['log_id']),
      action: _asString(json['action']),
      userId: _asString(json['user_id']),
      entityId: _asString(json['entity_id']),
      details: details is Map
          ? details.map((key, value) => MapEntry(key.toString(), value))
          : const {},
      createdAt: _asDate(json['created_at']),
    );
  }
}

class RestoreSheetPreview {
  final String name;
  final int backupRows;
  final int currentRows;
  final List<String> columnsBlank;
  final List<String> columnsDropped;
  final List<String> requiredBy;
  final List<String> dependencies;

  const RestoreSheetPreview({
    required this.name,
    required this.backupRows,
    required this.currentRows,
    required this.columnsBlank,
    required this.columnsDropped,
    required this.requiredBy,
    required this.dependencies,
  });

  factory RestoreSheetPreview.fromJson(Map<String, dynamic> json) {
    List<String> list(dynamic value) =>
        value is List ? value.map((e) => e.toString()).toList() : const [];
    return RestoreSheetPreview(
      name: _asString(json['name']),
      backupRows: _asInt(json['backup_rows']),
      currentRows: _asInt(json['current_rows']),
      columnsBlank: list(json['columns_blank']),
      columnsDropped: list(json['columns_dropped']),
      requiredBy: list(json['required_by']),
      dependencies: list(json['dependencies']),
    );
  }
}

class RestorePreview {
  final BackupItem backup;
  final List<RestoreSheetPreview> sheets;
  final List<String> excludedSheets;
  final String previewToken;
  final Map<String, List<String>> dependenciesMap;

  const RestorePreview({
    required this.backup,
    required this.sheets,
    required this.excludedSheets,
    required this.previewToken,
    required this.dependenciesMap,
  });

  factory RestorePreview.fromJson(Map<String, dynamic> json) {
    final backup = json['backup'];
    final sheets = json['sheets'];
    final excluded = json['excluded_sheets'];
    final deps = json['dependencies'];
    final depsMap = <String, List<String>>{};
    if (deps is Map) {
      deps.forEach((key, value) {
        if (value is List) {
          depsMap[key.toString()] = value.map((e) => e.toString()).toList();
        }
      });
    }

    return RestorePreview(
      backup: BackupItem.fromJson(
          backup is Map ? Map<String, dynamic>.from(backup) : const {}),
      sheets: sheets is List
          ? sheets
              .whereType<Map>()
              .map((e) => RestoreSheetPreview.fromJson(
                  Map<String, dynamic>.from(e)))
              .toList()
          : const [],
      excludedSheets: excluded is List
          ? excluded.map((e) => e.toString()).toList()
          : const [],
      previewToken: _asString(json['preview_token']),
      dependenciesMap: depsMap,
    );
  }
}
