import 'dart:convert';

enum AuditOutcome { success, failed, other, unknown }

/// سجل عملية واحد من ورقة AuditLog
class AuditLogEntry {
  static final RegExp _sensitiveKey = RegExp(
    r'password|passwd|token|secret|session|cookie|authorization|credential|'
    r'api.?key|salt|private.?key|^pin$|otp|email|phone|mobile|address|'
    r'account.?number|iban|national.?id',
    caseSensitive: false,
  );
  static final RegExp _secretText = RegExp(
    r'((?:password|passwd|token|secret|session|cookie|authorization|'
    r'credential|api.?key|salt|private.?key|pin|otp)\s*[:=]\s*)'
    r'("[^"]*"|[^\s,;]+)',
    caseSensitive: false,
  );

  final String logId;
  final String timestamp;
  final String timestampDisplay;
  final String userId;
  final String userName;
  final String role;
  final String action;
  final String module;
  final String entity;
  final String entityId;
  final String entityLabel;
  final String description;
  final String oldValue;
  final String newValue;
  final String status;
  final String notes;
  final String appVersion;
  final bool isSensitive;

  const AuditLogEntry({
    required this.logId,
    required this.timestamp,
    required this.timestampDisplay,
    required this.userId,
    required this.userName,
    required this.role,
    required this.action,
    required this.module,
    required this.entity,
    required this.entityId,
    required this.entityLabel,
    required this.description,
    required this.oldValue,
    required this.newValue,
    required this.status,
    required this.notes,
    required this.appVersion,
    required this.isSensitive,
  });

  factory AuditLogEntry.fromJson(Map<String, dynamic> json) {
    String s(String key) => json[key]?.toString() ?? '';
    return AuditLogEntry(
      logId: s('log_id'),
      timestamp: s('timestamp'),
      timestampDisplay: s('timestamp_display'),
      userId: s('user_id'),
      userName: s('user_name').isNotEmpty ? s('user_name') : s('user'),
      role: s('role'),
      action: s('action'),
      module: s('module'),
      entity: s('entity'),
      entityId: s('entity_id'),
      entityLabel: s('entity_label'),
      description: s('description'),
      oldValue: s('old_value'),
      newValue: s('new_value'),
      status: s('status'),
      notes: s('notes'),
      appVersion: s('app_version'),
      isSensitive: json['is_sensitive'] == true,
    );
  }

  AuditOutcome get outcome {
    final normalized = status.trim().toLowerCase();
    if (const {'success', 'نجاح', 'succeeded', 'ok'}.contains(normalized)) {
      return AuditOutcome.success;
    }
    if (const {'failed', 'failure', 'فشل'}.contains(normalized)) {
      return AuditOutcome.failed;
    }
    if (normalized.isEmpty ||
        const {'unknown', 'غير معروف', 'null'}.contains(normalized)) {
      return AuditOutcome.unknown;
    }
    return AuditOutcome.other;
  }

  bool get isFailed => outcome == AuditOutcome.failed;
  bool get isSuccess => outcome == AuditOutcome.success;
  String get outcomeLabel => switch (outcome) {
        AuditOutcome.success => 'نجاح',
        AuditOutcome.failed => 'فشل',
        AuditOutcome.other => 'حالة أخرى: $status',
        AuditOutcome.unknown => 'غير معروف',
      };

  String get safeOldValue => _safeRawValue(oldValue);
  String get safeNewValue => _safeRawValue(newValue);
  String get safeNotes => isSensitive ? '[محجوب]' : _redactText(notes);
  String get safeUserName => _redactText(userName);
  String get safeEntityLabel => _redactText(entityLabel);
  String get safeDescription => isSensitive ? action : _redactText(description);

  Map<String, dynamic> toJson() => {
        'log_id': logId,
        'timestamp': timestamp,
        'timestamp_display': timestampDisplay,
        'user_id': userId,
        'user_name': userName,
        'role': role,
        'action': action,
        'module': module,
        'entity': entity,
        'entity_id': entityId,
        'entity_label': entityLabel,
        'description': description,
        'old_value': oldValue,
        'new_value': newValue,
        'status': status,
        'notes': notes,
        'app_version': appVersion,
        'is_sensitive': isSensitive,
      };

  /// القيم القديمة والجديدة كخرائط للعرض جنباً إلى جنب
  Map<String, dynamic> get oldMap => _safeMap(_decodeMap(oldValue));
  Map<String, dynamic> get newMap => _safeMap(_decodeMap(newValue));

  String _safeRawValue(String value) {
    if (isSensitive) return '[محجوب للعملية الحساسة]';
    try {
      final decoded = jsonDecode(value);
      if (decoded is Map) {
        return jsonEncode(_safeMap(Map<String, dynamic>.from(decoded)));
      }
      if (decoded is List) {
        return jsonEncode(decoded.map(_safeValue).toList(growable: false));
      }
    } on FormatException {
      // Plain text audit values are redacted below.
    }
    return _redactText(value);
  }

  Map<String, dynamic> _safeMap(Map<String, dynamic> values) {
    if (isSensitive) return const {'القيم': '[محجوبة للعملية الحساسة]'};
    return {
      for (final entry in values.entries)
        entry.key: _sensitiveKey.hasMatch(entry.key)
            ? '[محجوب]'
            : _safeValue(entry.value),
    };
  }

  dynamic _safeValue(dynamic value) {
    if (value is Map) return _safeMap(Map<String, dynamic>.from(value));
    if (value is List) return value.map(_safeValue).toList(growable: false);
    if (value is String) return _redactText(value);
    return value;
  }

  String _redactText(String value) => value
      .replaceAllMapped(_secretText, (match) => '${match[1]}[محجوب]')
      .replaceAll(
        RegExp(r'\b[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}\b',
            caseSensitive: false),
        '[محجوب]',
      )
      .replaceAll(
        RegExp(r'(?:\+\d|00\d)[\d\s()-]{7,}\d'),
        '[محجوب]',
      );

  static Map<String, dynamic> _decodeMap(String raw) {
    if (raw.trim().isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return {'value': decoded};
    } catch (_) {
      return {'value': raw};
    }
  }
}

/// ملخص أعلى الصفحة
class AuditLogSummary {
  final int todayCount;
  final int todayFailed;
  final List<AuditTopUser> topUsers;

  const AuditLogSummary({
    required this.todayCount,
    required this.todayFailed,
    required this.topUsers,
  });

  static const empty =
      AuditLogSummary(todayCount: 0, todayFailed: 0, topUsers: []);

  factory AuditLogSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    final rawUsers = json['top_users'];
    return AuditLogSummary(
      todayCount: _asInt(json['today_count']),
      todayFailed: _asInt(json['today_failed']),
      topUsers: rawUsers is List
          ? rawUsers
              .whereType<Map>()
              .map((row) =>
                  AuditTopUser.fromJson(Map<String, dynamic>.from(row)))
              .toList()
          : const [],
    );
  }
}

class AuditTopUser {
  final String user;
  final int count;

  const AuditTopUser({required this.user, required this.count});

  factory AuditTopUser.fromJson(Map<String, dynamic> json) => AuditTopUser(
        user: json['user']?.toString() ?? '',
        count: _asInt(json['count']),
      );
}

/// صفحة واحدة من نتائج السجل
class AuditLogPage {
  final List<AuditLogEntry> logs;
  final int page;
  final int total;
  final bool hasMore;
  final AuditLogSummary summary;
  final bool summaryAvailable;

  const AuditLogPage({
    required this.logs,
    required this.page,
    required this.total,
    required this.hasMore,
    required this.summary,
    this.summaryAvailable = true,
  });

  factory AuditLogPage.fromJson(Map<String, dynamic> json) {
    final rawLogs = json['logs'];
    final rawSummary = json['summary'];
    final validSummary = rawSummary is Map &&
        rawSummary['today_count'] is int &&
        (rawSummary['today_count'] as int) >= 0 &&
        rawSummary['today_failed'] is int &&
        (rawSummary['today_failed'] as int) >= 0;
    return AuditLogPage(
      logs: rawLogs is List
          ? rawLogs
              .whereType<Map>()
              .map((row) =>
                  AuditLogEntry.fromJson(Map<String, dynamic>.from(row)))
              .toList()
          : const [],
      page: _asInt(json['page'], fallback: 1),
      total: _asInt(json['total']),
      hasMore: json['has_more'] == true,
      summary: AuditLogSummary.fromJson(
        validSummary
            ? Map<String, dynamic>.from(rawSummary)
            : null,
      ),
      summaryAvailable: validSummary,
    );
  }
}

/// فترات زمنية جاهزة (بتوقيت دمشق UTC+3)
enum AuditDatePreset { today, yesterday, last7Days, last30Days, custom }

extension AuditDatePresetLabel on AuditDatePreset {
  String get label {
    switch (this) {
      case AuditDatePreset.today:
        return 'اليوم';
      case AuditDatePreset.yesterday:
        return 'أمس';
      case AuditDatePreset.last7Days:
        return 'آخر 7 أيام';
      case AuditDatePreset.last30Days:
        return 'آخر 30 يوماً';
      case AuditDatePreset.custom:
        return 'مخصص';
    }
  }
}

/// الفلاتر المطبقة على السجل
class AuditFilters {
  final AuditDatePreset datePreset;
  final DateTime? customFrom;
  final DateTime? customTo;
  final String? userId;
  final String? role;
  final String? module;
  final String? actionType;
  final String? status;
  final bool sensitiveOnly;

  const AuditFilters({
    this.datePreset = AuditDatePreset.last7Days,
    this.customFrom,
    this.customTo,
    this.userId,
    this.role,
    this.module,
    this.actionType,
    this.status,
    this.sensitiveOnly = false,
  });

  AuditFilters copyWith({
    AuditDatePreset? datePreset,
    DateTime? customFrom,
    DateTime? customTo,
    Object? userId = _unset,
    Object? role = _unset,
    Object? module = _unset,
    Object? actionType = _unset,
    Object? status = _unset,
    bool? sensitiveOnly,
  }) {
    return AuditFilters(
      datePreset: datePreset ?? this.datePreset,
      customFrom: customFrom ?? this.customFrom,
      customTo: customTo ?? this.customTo,
      userId: identical(userId, _unset) ? this.userId : userId as String?,
      role: identical(role, _unset) ? this.role : role as String?,
      module: identical(module, _unset) ? this.module : module as String?,
      actionType: identical(actionType, _unset)
          ? this.actionType
          : actionType as String?,
      status: identical(status, _unset) ? this.status : status as String?,
      sensitiveOnly: sensitiveOnly ?? this.sensitiveOnly,
    );
  }

  static const Object _unset = Object();

  /// يحسب نطاق التاريخ بصيغة YYYY-MM-DD حسب توقيت دمشق
  ({String? from, String? to}) get dateRange {
    final now = _damascusNow();
    final today = DateTime(now.year, now.month, now.day);
    switch (datePreset) {
      case AuditDatePreset.today:
        return (from: _fmt(today), to: _fmt(today));
      case AuditDatePreset.yesterday:
        final y = today.subtract(const Duration(days: 1));
        return (from: _fmt(y), to: _fmt(y));
      case AuditDatePreset.last7Days:
        return (
          from: _fmt(today.subtract(const Duration(days: 6))),
          to: _fmt(today)
        );
      case AuditDatePreset.last30Days:
        return (
          from: _fmt(today.subtract(const Duration(days: 29))),
          to: _fmt(today)
        );
      case AuditDatePreset.custom:
        final cf = customFrom;
        final ct = customTo;
        return (
          from: cf == null ? null : _fmt(cf),
          to: ct == null ? null : _fmt(ct),
        );
    }
  }

  Map<String, dynamic> toJson() => {
        'date_preset': datePreset.name,
        'custom_from': customFrom?.toIso8601String(),
        'custom_to': customTo?.toIso8601String(),
        'user_id': userId,
        'role': role,
        'module': module,
        'action_type': actionType,
        'status': status,
        'sensitive_only': sensitiveOnly,
      };

  factory AuditFilters.fromJson(Map<String, dynamic> json) {
    final presetName = json['date_preset']?.toString();
    final preset = AuditDatePreset.values.firstWhere(
      (p) => p.name == presetName,
      orElse: () => AuditDatePreset.last7Days,
    );
    return AuditFilters(
      datePreset: preset,
      customFrom: DateTime.tryParse(json['custom_from']?.toString() ?? ''),
      customTo: DateTime.tryParse(json['custom_to']?.toString() ?? ''),
      userId: json['user_id']?.toString(),
      role: json['role']?.toString(),
      module: json['module']?.toString(),
      actionType: json['action_type']?.toString(),
      status: json['status']?.toString(),
      sensitiveOnly: json['sensitive_only'] == true,
    );
  }

  static DateTime _damascusNow() =>
      DateTime.now().toUtc().add(const Duration(hours: 3));

  static String _fmt(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
}

/// وقت نسبي بالعربية مثل "منذ 5 دقائق"، ويعود للتاريخ الكامل بعد أسبوع
String auditRelativeTime(String isoUtc, String fallbackDisplay) {
  final parsed = DateTime.tryParse(isoUtc);
  if (parsed == null) return fallbackDisplay;
  final diff = DateTime.now().toUtc().difference(parsed.toUtc());
  if (diff.isNegative || diff.inSeconds < 60) return 'الآن';
  if (diff.inMinutes < 60) return 'منذ ${diff.inMinutes} دقيقة';
  if (diff.inHours < 24) return 'منذ ${diff.inHours} ساعة';
  if (diff.inDays < 7) return 'منذ ${diff.inDays} يوم';
  return fallbackDisplay;
}

int _asInt(Object? value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}
