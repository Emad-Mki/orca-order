import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/backup_models.dart';
import '../providers/backup_provider.dart';
import '../services/backup_service.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

/// شاشة النسخ الاحتياطي: كاملة للمدير، وسجل للقراءة فقط للمحاسب.
/// الصلاحيات تُفرض في Code.gs؛ هذا الفحص لإظهار الواجهة المناسبة فقط.
class BackupSettingsScreen extends StatelessWidget {
  final Map<String, dynamic> session;
  final bool logsOnly;
  final BackupService? service;

  const BackupSettingsScreen({
    super.key,
    required this.session,
    this.logsOnly = false,
    this.service,
  });

  @override
  Widget build(BuildContext context) {
    final role = PermissionHelper.fromString(session['role'] ?? 'user');
    final fullAccess = role == AppRole.admin && !logsOnly;

    return ChangeNotifierProvider<BackupProvider>(
      create: (_) {
        final provider = BackupProvider(service: service);
        if (fullAccess) {
          provider.loadAdmin();
        } else {
          provider.loadLogs();
        }
        return provider;
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(fullAccess ? 'النسخ الاحتياطي' : 'سجل النسخ الاحتياطي'),
        ),
        body: fullAccess ? const _AdminView() : const _LogsView(),
      ),
    );
  }
}

class _AdminView extends StatefulWidget {
  const _AdminView();

  @override
  State<_AdminView> createState() => _AdminViewState();
}

class _AdminViewState extends State<_AdminView> {
  final _emailController = TextEditingController();
  String _schedule = 'off';
  int _hour = 2;
  int _weekday = 1;
  bool _emailEnabled = false;
  String? _syncedVersion;

  bool _isDirty(BackupSettings s) {
    return _schedule != s.schedule ||
        _hour != s.hour ||
        _weekday != s.weekday ||
        _emailEnabled != s.emailEnabled ||
        _emailController.text != s.notifyEmail;
  }

  @override
  void dispose() {
    _emailController.dispose();
    super.dispose();
  }

  void _applySettings(BackupSettings s) {
    setState(() {
      _schedule = s.schedule;
      _hour = s.hour;
      _weekday = s.weekday;
      _emailEnabled = s.emailEnabled;
      _emailController.text = s.notifyEmail;
    });
  }

  Future<void> _createBackup(BackupProvider p) async {
    final result = await p.createBackup();
    if (!mounted) return;
    if (result.isBusy) return;
    _snack(
      context,
      result.error ?? 'تم إنشاء النسخة الاحتياطية بنجاح',
      error: result.error != null,
    );
  }

  Future<void> _saveSchedule(BackupProvider p) async {
    final email = _emailController.text.trim();
    if (_emailEnabled && !email.contains('@')) {
      _snack(context, 'أدخل بريداً إلكترونياً صالحاً', error: true);
      return;
    }
    final result = await p.saveSettings(
      schedule: _schedule,
      hour: _hour,
      weekday: _weekday,
      notifyEmail: email,
      emailEnabled: _emailEnabled,
    );
    if (!mounted) return;
    if (result.isBusy) return;
    _snack(
      context,
      result.error ?? 'تم حفظ إعدادات الجدولة',
      error: result.error != null,
    );
  }

  Future<void> _onBackupAction(
    BackupProvider p,
    BackupItem item,
    String action,
  ) async {
    switch (action) {
      case 'verify':
        final result = await p.verify(item);
        if (!mounted || result.isBusy) return;
        _snack(context, result.error ?? 'تم التحقق من النسخة',
            error: result.error != null);
        return;
      case 'pin':
        final result = await p.setPinned(item, !item.pinned);
        if (!mounted || result.isBusy) return;
        _snack(
          context,
          result.error ?? (item.pinned ? 'تم إلغاء التثبيت' : 'تم تثبيت النسخة'),
          error: result.error != null,
        );
        return;
      case 'delete':
        final confirmed = await _confirm(
          context,
          title: 'حذف النسخة',
          body: 'سيتم حذف "${item.name}" نهائياً.',
          action: 'حذف',
        );
        if (!confirmed) return;
        final result = await p.delete(item);
        if (!mounted || result.isBusy) return;
        _snack(context, result.error ?? 'تم حذف النسخة', error: result.error != null);
        return;
      case 'restore':
        final result = await showDialog<({bool success, bool isBusy, String? error})>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _RestoreDialog(provider: p, item: item),
        );
        if (!mounted || result == null || result.isBusy) return;
        _snack(
          context,
          result.error ?? 'تمت استعادة البيانات بنجاح',
          error: result.error != null,
        );
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.watch<BackupProvider>();

    if (!p.hasLoaded) {
      if (p.adminLoadError != null) {
        return _ErrorView(
          message: p.adminLoadError!,
          onRetry: () => p.loadAdmin(),
        );
      }
      return const Center(child: CircularProgressIndicator());
    }

    // مزامنة النموذج عند تغيّر الإعدادات من الخادم.
    // يتم التحديث تلقائياً فقط إذا لم تكن هناك تعديلات محلية غير محفوظة.
    final s = p.settings;
    if (_syncedVersion != s.version) {
      if (_syncedVersion == null || !_isDirty(s)) {
        _syncedVersion = s.version;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _applySettings(s);
        });
      }
    }

    final hasConflict = _syncedVersion != s.version && _isDirty(s);

    return RefreshIndicator(
      onRefresh: p.isBusy
          ? () async {}
          : () => p.loadAdmin(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (p.isBusy) const LinearProgressIndicator(),
          if (hasConflict)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.errorContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                children: [
                  Row(
                    children: [
                      Icon(Icons.sync_problem,
                          color: Theme.of(context).colorScheme.onErrorContainer),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'تغيّرت الإعدادات على الخادم ولديك تعديلات غير محفوظة.',
                          style: TextStyle(
                            color:
                                Theme.of(context).colorScheme.onErrorContainer,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () {
                          _syncedVersion = s.version;
                          _applySettings(s);
                        },
                        child: const Text('تحميل قيم الخادم'),
                      ),
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: () {
                          // إبقاء المسودة يعني اعتبار النسخة الحالية هي الأساس للمقارنة القادمة
                          setState(() => _syncedVersion = s.version);
                        },
                        child: const Text('الإبقاء على مسودتي'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          if (p.adminLoadError != null)
          _statusCard(context, p),
          const SizedBox(height: 12),
          _createCard(context, p),
          const SizedBox(height: 12),
          _scheduleCard(context, p),
          const SizedBox(height: 12),
          _backupsCard(context, p),
          const SizedBox(height: 12),
          _SectionCard(
            title: 'سجل العمليات',
            child: ExpansionTile(
              tilePadding: EdgeInsets.zero,
              title: const Text('عرض آخر العمليات'),
              onExpansionChanged: (open) {
                if (open) context.read<BackupProvider>().loadLogs();
              },
              children: const [_LogsList()],
            ),
          ),
          const SizedBox(height: 24),
        ],
      ),
    );
  }

  Widget _statusCard(BuildContext context, BackupProvider p) {
    final st = p.status;
    final storage = p.storage;
    return _SectionCard(
      title: 'الحالة',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (st.isStale)
            _notice(
              context,
              Icons.warning_amber_rounded,
              'لا توجد نسخة ناجحة خلال آخر 48 ساعة',
              error: true,
            ),
          if (p.maintenance)
            _notice(
              context,
              Icons.build_circle_outlined,
              'وضع الصيانة مفعّل: جارٍ تنفيذ استعادة',
              error: true,
            ),
          Text('آخر نسخة ناجحة: ${_fmtDate(st.lastSuccessAt)}'),
          if (st.lastFailureAt != null) ...[
            const SizedBox(height: 4),
            Text(
              'آخر محاولة فاشلة: ${_fmtDate(st.lastFailureAt)}'
              '${st.lastErrorMessage.isNotEmpty ? ' — ${st.lastErrorMessage}' : ''}',
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
          ],
          const SizedBox(height: 4),
          Text(
            storage.unavailable
                ? 'تعذر قراءة مساحة Drive'
                : storage.limitBytes > 0
                    ? 'مساحة النسخ: ${_fmtBytes(storage.usedBytes)} من ${_fmtBytes(storage.limitBytes)}'
                    : 'مساحة النسخ: ${_fmtBytes(storage.usedBytes)}',
          ),
          if (storage.warning) ...[
            const SizedBox(height: 8),
            _notice(
              context,
              Icons.storage_outlined,
              'مساحة Drive تقترب من الامتلاء',
              error: true,
            ),
          ],
        ],
      ),
    );
  }

  Widget _createCard(BuildContext context, BackupProvider p) {
    final creating = p.busyAction == 'create';
    return _SectionCard(
      title: 'نسخ يدوي',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'تُحفظ النسخة في مجلد Orca_Backups على Drive مع ملف metadata.json.',
          ),
          const SizedBox(height: 12),
          if (creating) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 8),
            const Text('جارٍ إنشاء النسخة، لا تغلق الشاشة...'),
          ] else
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton.icon(
                onPressed: p.isBusy ? null : () => _createBackup(p),
                icon: const Icon(Icons.cloud_upload_outlined),
                label: const Text('إنشاء نسخة الآن'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _scheduleCard(BuildContext context, BackupProvider p) {
    const scheduleLabels = {
      'off': 'معطّل',
      'daily': 'يومي',
      'weekly': 'أسبوعي',
    };
    const weekdayLabels = [
      'الاثنين',
      'الثلاثاء',
      'الأربعاء',
      'الخميس',
      'الجمعة',
      'السبت',
      'الأحد',
    ];

    return _SectionCard(
      title: 'الجدولة التلقائية',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final entry in scheduleLabels.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: _schedule == entry.key,
                  onSelected: p.isBusy
                      ? null
                      : (_) => setState(() => _schedule = entry.key),
                ),
            ],
          ),
          if (_schedule != 'off') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                const Text('الساعة'),
                IconButton(
                  tooltip: 'ساعة أقل',
                  icon: const Icon(Icons.remove_circle_outline),
                  onPressed: (p.isBusy || _hour <= 0)
                      ? null
                      : () => setState(() => _hour--),
                ),
                Text(
                  '${_hour.toString().padLeft(2, '0')}:00',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                IconButton(
                  tooltip: 'ساعة أكثر',
                  icon: const Icon(Icons.add_circle_outline),
                  onPressed: (p.isBusy || _hour >= 23)
                      ? null
                      : () => setState(() => _hour++),
                ),
              ],
            ),
          ],
          if (_schedule == 'weekly') ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var i = 0; i < weekdayLabels.length; i++)
                  ChoiceChip(
                    label: Text(weekdayLabels[i]),
                    selected: _weekday == i + 1,
                    onSelected: p.isBusy
                        ? null
                        : (_) => setState(() => _weekday = i + 1),
                  ),
              ],
            ),
          ],
          const Divider(height: 24),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('إشعار بالبريد عند فشل النسخ'),
            value: _emailEnabled,
            onChanged: p.isBusy ? null : (v) => setState(() => _emailEnabled = v),
          ),
          if (_emailEnabled)
            TextField(
              controller: _emailController,
              enabled: !p.isBusy,
              keyboardType: TextInputType.emailAddress,
              decoration: const InputDecoration(
                labelText: 'البريد الإلكتروني',
                border: OutlineInputBorder(),
              ),
            ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            height: 48,
            child: FilledButton(
              onPressed: (p.isBusy || (!_isDirty(p.settings) && _syncedVersion == p.settings.version))
                  ? null
                  : () => _saveSchedule(p),
              child: const Text('حفظ الجدولة'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _backupsCard(BuildContext context, BackupProvider p) {
    return _SectionCard(
      title: 'النسخ الاحتياطية',
      child: p.backups.isEmpty
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text('لا توجد نسخ احتياطية بعد'),
            )
          : Column(
              children: [
                for (final item in p.backups) _backupTile(context, p, item),
              ],
            ),
    );
  }

  Widget _backupTile(BuildContext context, BackupProvider p, BackupItem item) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(item.pinned ? Icons.push_pin : Icons.archive_outlined),
      title: Text(item.name.isEmpty ? item.backupId : item.name),
      subtitle: Text(
        '${_typeLabel(item.type)} • ${_fmtDate(item.createdAt)} • '
        '${_fmtBytes(item.sizeBytes)}\n'
        '${_statusLabel(item.verificationStatus)}',
        style: TextStyle(
          color: item.isHealthy ? null : scheme.error,
        ),
      ),
      isThreeLine: true,
      trailing: PopupMenuButton<String>(
        enabled: !p.isBusy,
        onSelected: (action) => _onBackupAction(p, item, action),
        itemBuilder: (_) => [
          const PopupMenuItem(value: 'verify', child: Text('تحقق من السلامة')),
          PopupMenuItem(
            value: 'pin',
            child: Text(item.pinned ? 'إلغاء التثبيت' : 'تثبيت النسخة'),
          ),
          PopupMenuItem(
            value: 'restore',
            enabled: item.isHealthy,
            child: const Text('استعادة...'),
          ),
          PopupMenuItem(
            value: 'delete',
            enabled: !item.pinned,
            child: Text(item.pinned ? 'حذف (مثبّتة)' : 'حذف'),
          ),
        ],
      ),
    );
  }
}

/// عرض السجل فقط (المحاسب).
class _LogsView extends StatelessWidget {
  const _LogsView();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<BackupProvider>();
    return RefreshIndicator(
      onRefresh: p.isBusy ? () async {} : () => p.loadLogs(),
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _notice(
            context,
            Icons.visibility_outlined,
            'عرض للقراءة فقط. إنشاء النسخ واستعادتها للمدير فقط.',
          ),
          const _LogsList(),
        ],
      ),
    );
  }
}

class _LogsList extends StatelessWidget {
  const _LogsList();

  @override
  Widget build(BuildContext context) {
    final p = context.watch<BackupProvider>();

    if (p.logs.isEmpty) {
      if (p.logsLoading) {
        return const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CircularProgressIndicator()),
        );
      }
      if (p.logsLoadError != null) {
        return Column(
          children: [
            _notice(context, Icons.error_outline, p.logsLoadError!, error: true),
            OutlinedButton.icon(
              onPressed: () => p.loadLogs(),
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        );
      }
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 12),
        child: Text('لا توجد عمليات مسجلة'),
      );
    }

    return Column(
      children: [
        for (final entry in p.logs)
          ListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.history, size: 20),
            title: Text(_logLabel(entry.action)),
            subtitle: Text(
              '${_fmtDate(entry.createdAt)} • ${entry.userId.isEmpty ? '—' : entry.userId}',
            ),
          ),
      ],
    );
  }
}

class _RestoreDialog extends StatefulWidget {
  final BackupProvider provider;
  final BackupItem item;

  const _RestoreDialog({required this.provider, required this.item});

  @override
  State<_RestoreDialog> createState() => _RestoreDialogState();
}

class _RestoreDialogState extends State<_RestoreDialog> {
  final _confirmController = TextEditingController();
  final _passwordController = TextEditingController();
  final Set<String> _deselected = {};
  late final Future<RestorePreview> _previewFuture;
  RestorePreview? _preview;
  bool _submitting = false;
  String? _submitError;

  @override
  void initState() {
    super.initState();
    final future = widget.provider.previewRestore(widget.item);
    _previewFuture = future;
    future.then((p) {
      if (mounted) setState(() => _preview = p);
    }).catchError((_) {});
  }

  @override
  void dispose() {
    _confirmController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  List<String> _selectedSheets(RestorePreview preview) => preview.sheets
      .map((s) => s.name)
      .where((name) => !_deselected.contains(name))
      .toList();

  bool get _canSubmit {
    final preview = _preview;
    if (preview == null || _submitting || widget.provider.isBusy) return false;
    return _confirmController.text.trim() == BackupService.restoreConfirmText &&
        _passwordController.text.isNotEmpty &&
        _selectedSheets(preview).isNotEmpty;
  }

  void _onSheetToggle(String name, bool checked, RestorePreview preview) {
    setState(() {
      if (checked) {
        _deselected.remove(name);
        // إذا اخترنا جدولاً تابعاً، يجب اختيار متبوعه تلقائياً
        final deps = preview.dependenciesMap[name] ?? [];
        for (final dep in deps) {
          _deselected.remove(dep);
        }
      } else {
        _deselected.add(name);
        // إذا ألغينا متبوعاً، يجب إلغاء كل توابعه
        for (final sheet in preview.sheets) {
          if (sheet.dependencies.contains(name)) {
            _deselected.add(sheet.name);
          }
        }
      }
    });
  }

  Future<void> _submit() async {
    final preview = _preview;
    if (preview == null) return;
    final sheets = _selectedSheets(preview);
    final allSelected = sheets.length == preview.sheets.length;
    setState(() {
      _submitting = true;
      _submitError = null;
    });
    final result = await widget.provider.restore(
      widget.item,
      password: _passwordController.text,
      previewToken: preview.previewToken,
      sheets: allSelected ? null : sheets,
    );
    if (!mounted) return;
    if (result.isBusy) {
      setState(() {
        _submitting = false;
        _submitError = 'توجد عملية نسخ احتياطي جارية؛ لم تُنفذ الاستعادة. حاول مجددًا بعد انتهائها.';
      });
      return;
    }
    Navigator.pop(context, (success: result.isSuccess, isBusy: result.isBusy, error: result.error));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.provider,
      builder: (context, _) => PopScope(
        canPop: !_submitting,
        child: AlertDialog(
          title: const Text('استعادة نسخة'),
          content: SizedBox(
            width: double.maxFinite,
            child: FutureBuilder<RestorePreview>(
              future: _previewFuture,
              builder: (context, snap) {
                if (snap.connectionState != ConnectionState.done) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  );
                }
                if (snap.hasError || _preview == null) {
                  return Text(
                    BackupProvider.messageFor(snap.error ?? 'error'),
                  );
                }
                return SingleChildScrollView(child: _body(context, _preview!));
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: _submitting ? null : () => Navigator.pop(context),
              child: const Text('إلغاء'),
            ),
            FilledButton(
              onPressed: _canSubmit ? _submit : null,
              child: _submitting
                  ? const SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('استعادة'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(BuildContext context, RestorePreview preview) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('النسخة: ${preview.backup.name}'),
        Text('التاريخ: ${_fmtDate(preview.backup.createdAt)}'),
        if (_submitError != null)
          _notice(context, Icons.error_outline, _submitError!, error: true),
        const SizedBox(height: 8),
        _notice(
          context,
          Icons.info_outline,
          'سيُنشأ نسخة أمان تلقائياً قبل الاستعادة، ويدخل التطبيق وضع الصيانة. '
          'استعادة جدول المستخدمين تعيد كلمات المرور إلى ما كانت عليه في النسخة.',
          error: true,
        ),
        for (final sheet in preview.sheets)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: !_deselected.contains(sheet.name),
            onChanged: _submitting
                ? null
                : (checked) => _onSheetToggle(sheet.name, checked == true, preview),
            title: Text(sheet.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'في النسخة: ${sheet.backupRows} صف • الحالي: ${sheet.currentRows} صف',
                ),
                if (sheet.dependencies.isNotEmpty)
                  Text(
                    'يعتمد على: ${sheet.dependencies.join('، ')}',
                    style: const TextStyle(fontSize: 11, fontStyle: FontStyle.italic),
                  ),
              ],
            ),
            secondary: sheet.columnsBlank.isEmpty && sheet.columnsDropped.isEmpty
                ? null
                : Icon(Icons.warning_amber_rounded, color: scheme.error),
          ),
        for (final sheet in preview.sheets) ...[
          if (sheet.columnsBlank.isNotEmpty)
            Text(
              '${sheet.name}: أعمدة حالية ستصبح فارغة (غير موجودة في النسخة): '
              '${sheet.columnsBlank.join('، ')}',
              style: TextStyle(color: scheme.error, fontSize: 12),
            ),
          if (sheet.columnsDropped.isNotEmpty)
            Text(
              '${sheet.name}: أعمدة في النسخة لن تُستعاد (غير موجودة حالياً): '
              '${sheet.columnsDropped.join('، ')}',
              style: TextStyle(color: scheme.error, fontSize: 12),
            ),
        ],
        if (preview.excludedSheets.isNotEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'أوراق لا تُستعاد: ${preview.excludedSheets.join('، ')}',
            style: const TextStyle(fontSize: 12),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          controller: _confirmController,
          enabled: !_submitting,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: 'اكتب "${BackupService.restoreConfirmText}" للتأكيد',
            border: const OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _passwordController,
          enabled: !_submitting,
          obscureText: true,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            labelText: 'كلمة مرور المدير',
            border: OutlineInputBorder(),
          ),
        ),
      ],
    );
  }
}

class _SectionCard extends StatelessWidget {
  final String title;
  final Widget child;

  const _SectionCard({required this.title, required this.child});

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class _ErrorView extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorView({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.cloud_off, size: 48),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      ),
    );
  }
}

Widget _notice(
  BuildContext context,
  IconData icon,
  String text, {
  bool error = false,
}) {
  final scheme = Theme.of(context).colorScheme;
  final bg = error ? scheme.errorContainer : scheme.secondaryContainer;
  final fg = error ? scheme.onErrorContainer : scheme.onSecondaryContainer;
  return Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: bg,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Row(
      children: [
        Icon(icon, color: fg),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: TextStyle(color: fg))),
      ],
    ),
  );
}

void _snack(BuildContext context, String text, {bool error = false}) {
  AppToast.show(context, text, isError: error);
}

Future<bool> _confirm(
  BuildContext context, {
  required String title,
  required String body,
  required String action,
}) async {
  final result = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('إلغاء'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return result == true;
}

String _fmtDate(DateTime? d) {
  if (d == null) return '—';
  String two(int v) => v.toString().padLeft(2, '0');
  return '${d.year}-${two(d.month)}-${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
}

String _fmtBytes(int bytes) {
  if (bytes <= 0) return '0 بايت';
  if (bytes < 1024) return '$bytes بايت';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} ك.ب';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} م.ب';
}

String _typeLabel(String type) {
  switch (type) {
    case 'manual':
      return 'يدوية';
    case 'auto':
      return 'تلقائية';
    case 'safety':
      return 'نسخة أمان';
    default:
      return type;
  }
}

String _statusLabel(String status) {
  switch (status) {
    case 'ok':
      return 'سليمة';
    case 'corrupt':
      return 'تالفة';
    default:
      return 'لم تُفحص بعد';
  }
}

const _logLabels = {
  'BACKUP_CREATE': 'إنشاء نسخة',
  'BACKUP_FAILED': 'فشل النسخ الاحتياطي',
  'BACKUP_RETENTION': 'حذف نسخة قديمة تلقائياً',
  'BACKUP_RESTORE': 'استعادة',
  'BACKUP_RESTORE_FAILED': 'فشل الاستعادة',
  'BACKUP_SCHEDULE_UPDATE': 'تعديل الجدولة',
  'BACKUP_PIN': 'تثبيت أو إلغاء تثبيت نسخة',
  'BACKUP_VERIFY': 'التحقق من نسخة',
  'BACKUP_DELETE': 'حذف نسخة',
};

String _logLabel(String action) => _logLabels[action] ?? action;
