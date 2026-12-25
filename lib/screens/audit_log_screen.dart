import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/audit_log_entry.dart';
import '../providers/audit_log_provider.dart';
import '../services/api_service.dart';
import '../services/audit_export_service.dart';
import '../core/app_toast.dart';
import '../utils/permissions.dart';
import 'audit_filters_screen.dart';
import 'audit_log_detail_screen.dart';

typedef AuditVisual = ({IconData icon, Color color});

/// شاشة سجل العمليات، وتُستخدم أيضاً لعرض سجل تغييرات كيان واحد عند تمرير entity و entityId
class AuditLogScreen extends StatelessWidget {
  final Map<String, dynamic>? session;
  final String? entity;
  final String? entityId;
  final String? title;
  final AuditLogProvider? provider;

  const AuditLogScreen({
    super.key,
    this.session,
    this.entity,
    this.entityId,
    this.title,
    this.provider,
  });

  @override
  Widget build(BuildContext context) {
    final entityMode = entity != null && entityId != null;
    final view = _AuditLogView(
      session: session,
      title: title ?? 'سجل العمليات',
      entityMode: entityMode,
    );
    if (provider != null) {
      return ChangeNotifierProvider<AuditLogProvider>.value(
        value: provider!,
        child: view,
      );
    }
    return ChangeNotifierProvider<AuditLogProvider>(
      create: (_) => AuditLogProvider(
        entity: entity,
        entityId: entityId,
        persistFilters: !entityMode,
      )..init(),
      child: view,
    );
  }
}

class _AuditLogView extends StatefulWidget {
  final Map<String, dynamic>? session;
  final String title;
  final bool entityMode;

  const _AuditLogView({
    required this.session,
    required this.title,
    required this.entityMode,
  });

  @override
  State<_AuditLogView> createState() => _AuditLogViewState();
}

class _AuditLogViewState extends State<_AuditLogView> {
  final ScrollController _scroll = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    if (_scroll.position.extentAfter < 300) {
      context.read<AuditLogProvider>().loadMore();
    }
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 400), () {
      if (!mounted) return;
      context.read<AuditLogProvider>().setSearch(value);
    });
  }

  Future<void> _openFilters() async {
    final provider = context.read<AuditLogProvider>();
    final result = await Navigator.push<AuditFilters>(
      context,
      MaterialPageRoute(
        builder: (_) => AuditFiltersScreen(initial: provider.filters),
      ),
    );
    if (result != null && mounted) {
      await provider.applyFilters(result);
    }
  }

  void _openDetail(AuditLogEntry entry) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) =>
            AuditLogDetailScreen(entry: entry, session: widget.session),
      ),
    );
  }

  Future<void> _exportCsv(AuditLogProvider provider) async {
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box != null ? box.localToGlobal(Offset.zero) & box.size : null;
    try {
      final result = await provider.exportFiltered();
      if (!mounted) return;
      if (result.logs.isEmpty) {
        AppToast.info('لا توجد سجلات للتصدير');
        return;
      }
      await shareAuditCsv(buildAuditCsv(result.logs), origin: origin);
      if (!mounted) return;
      if (result.truncated) {
        AppToast.warning(
            'تم تصدير أول ${result.logs.length} سجل فقط (الحد الأقصى)');
      }
    } catch (e) {
      if (mounted) AppToast.showError(e);
    }
  }

  Future<void> _verifyIntegrity() async {
    try {
      final res = await ApiService().admin.verifyAuditIntegrity();
      if (!mounted) return;
      final checked = res['checked'];
      final archiveChecked = res['archive_checked'];
      final brokenCount = res['broken_count'];
      final archiveBroken = res['archive_broken_rows'];
      final validResponse = res['ok'] is bool &&
          checked is num &&
          checked.isFinite &&
          checked >= 0 &&
          archiveChecked is num &&
          archiveChecked.isFinite &&
          archiveChecked >= 0 &&
          brokenCount is num &&
          brokenCount.isFinite &&
          brokenCount >= 0 &&
          res['broken_rows'] is List &&
          archiveBroken is List;
      if (!validResponse) {
        AppToast.warning(
          'تعذر تأكيد نتيجة فحص السلامة',
          'استجابة الخادم ناقصة أو غير مطابقة؛ لم يتم تأكيد سلامة السجل أو وجود تلاعب.',
        );
        return;
      }
      final totalBroken = brokenCount.toInt();
      final ok = res['ok'] == true && totalBroken == 0 && archiveBroken.isEmpty;
      final details = 'تم فحص ${res['checked'] ?? 0} سجل في الورقة الحالية '
          'و${res['archive_checked'] ?? 0} سجل في الأرشيف.\n'
          'السجلات المتلفة: ${brokenCount.toInt()} (الأرشيف: ${archiveBroken.length})';
      if (ok) {
        AppToast.success('سلامة السجل سليمة', details);
      } else if (totalBroken > 0) {
        AppToast.warning('تم اكتشاف تلاعب في السجل', details);
      } else {
        AppToast.warning(
          'لم تكتمل نتيجة فحص السلامة',
          'لم يثبت الفحص سلامة السجل أو وجود تلاعب.\n$details',
        );
      }
    } catch (e) {
      if (mounted) AppToast.showError(e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AuditLogProvider>();
    final role = PermissionHelper.fromString(
      widget.session?['role']?.toString() ?? 'user',
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        actions: [
          if (widget.entityMode && provider.isSessionCurrent)
            IconButton(
              tooltip: 'سجل العمليات العام',
              onPressed: () => Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => AuditLogScreen(session: widget.session),
                ),
              ),
              icon: const Icon(Icons.list_alt_outlined),
            ),
          if (!widget.entityMode &&
              provider.isSessionCurrent &&
              PermissionHelper.hasPermission(
                  role, AppPermission.verifyAuditIntegrity))
            IconButton(
              tooltip: 'فحص سلامة السجل',
              onPressed: _verifyIntegrity,
              icon: const Icon(Icons.verified_user_outlined),
            ),
          if (!widget.entityMode && provider.isSessionCurrent)
            IconButton(
              tooltip: 'تصدير CSV',
              onPressed: () => _exportCsv(provider),
              icon: const Icon(Icons.ios_share),
            ),
          if (!widget.entityMode && provider.isSessionCurrent)
            IconButton(
              tooltip: 'الفلاتر',
              onPressed: _openFilters,
              icon: Badge(
                isLabelVisible: _hasActiveFilters(provider.filters),
                child: const Icon(Icons.filter_list),
              ),
            ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => provider.refresh(),
        child: ListView(
          controller: _scroll,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
          children: _buildChildren(provider),
        ),
      ),
    );
  }

  List<Widget> _buildChildren(AuditLogProvider provider) {
    if (!provider.isSessionCurrent) {
      return [
        const Padding(
          padding: EdgeInsets.all(24),
          child: Text('تغيّرت الجلسة، يرجى إعادة فتح سجل العمليات'),
        ),
      ];
    }
    final children = <Widget>[];
    if (!widget.entityMode) {
      children
        ..add(_SummaryCard(
          summary: provider.summary,
          available: provider.hasSummary,
          isOffline: provider.isOffline,
        ))
        ..add(const SizedBox(height: 10))
        ..add(_SearchField(
            controller: _searchController, onChanged: _onSearchChanged))
        ..add(const SizedBox(height: 8))
        ..add(_QuickFilters(provider: provider))
        ..add(const SizedBox(height: 8));
    }
    if (provider.isOffline) {
      children.add(_OfflineBanner(cachedAt: provider.cachedAt));
    }
    if (provider.isLoading && provider.logs.isEmpty) {
      children.addAll(List.generate(6, (_) => const _SkeletonTile()));
    } else if (provider.error != null && provider.logs.isEmpty) {
      children.add(_ErrorState(
        message: provider.error!,
        onRetry: () => provider.refresh(),
      ));
    } else if (provider.logs.isEmpty) {
      children.add(const _EmptyState());
    } else {
      for (final entry in provider.logs) {
        children.add(_AuditTile(entry: entry, onTap: () => _openDetail(entry)));
      }
    }
    if (provider.isLoadingMore) {
      children.add(const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      ));
    } else if (provider.error != null && provider.logs.isNotEmpty) {
      children.add(
        Card(
          child: ListTile(
            leading: const Icon(Icons.error_outline, color: Colors.red),
            title: Text(provider.error!),
            trailing: TextButton(
              onPressed: provider.hasMore ? provider.loadMore : null,
              child: const Text('إعادة المحاولة'),
            ),
          ),
        ),
      );
    }
    return children;
  }
}

bool _hasActiveFilters(AuditFilters filters) {
  return filters.datePreset != AuditDatePreset.last7Days ||
      filters.userId != null ||
      filters.role != null ||
      filters.module != null ||
      filters.actionType != null ||
      filters.status != null ||
      filters.sensitiveOnly;
}

/// أيقونة ولون حسب نوع العملية
AuditVisual auditVisualFor(AuditLogEntry entry) {
  if (entry.isFailed) {
    return (icon: Icons.error_outline, color: Colors.red);
  }
  final action = entry.action.toUpperCase();
  if (action.contains('DELETE') || action.contains('REMOVE')) {
    return (icon: Icons.delete_outline, color: Colors.red);
  }
  if (action.contains('LOGOUT')) {
    return (icon: Icons.logout, color: Colors.blueGrey);
  }
  if (action.contains('LOGIN')) {
    return (icon: Icons.login, color: Colors.teal);
  }
  if (action.contains('PASSWORD') ||
      action.contains('PERMISSION') ||
      action.contains('ROLE')) {
    return (icon: Icons.admin_panel_settings_outlined, color: Colors.purple);
  }
  if (action.contains('PAYMENT')) {
    return (icon: Icons.payments_outlined, color: Colors.green);
  }
  if (action.contains('PRICE') ||
      action.contains('PRICING') ||
      action.contains('DISCOUNT')) {
    return (icon: Icons.sell_outlined, color: Colors.orange);
  }
  if (action.contains('INVOICE')) {
    return (icon: Icons.receipt_long_outlined, color: Colors.indigo);
  }
  if (action.contains('STATUS')) {
    return (icon: Icons.sync_alt, color: Colors.blue);
  }
  if (action.contains('CREATE') ||
      action.contains('ADD') ||
      action.contains('NEW')) {
    return (icon: Icons.add_circle_outline, color: Colors.green);
  }
  if (action.contains('BACKUP') || action.contains('RESTORE')) {
    return (icon: Icons.backup_outlined, color: Colors.brown);
  }
  if (action.contains('UPDATE') || action.contains('EDIT')) {
    return (icon: Icons.edit_outlined, color: Colors.amber.shade800);
  }
  return (icon: Icons.history, color: Colors.grey);
}

String auditRoleLabel(String role) {
  switch (role.toLowerCase()) {
    case 'admin':
      return 'المدير العام';
    case 'manager':
      return 'المدير';
    case 'accountant':
      return 'المحاسب';
    case 'warehouse':
      return 'مدير المستودع';
    case 'customer':
      return 'الزبون';
    default:
      return role;
  }
}

String auditModuleLabel(String module) {
  switch (module.toLowerCase()) {
    case 'orders':
      return 'الطلبات';
    case 'pricing':
      return 'الأسعار';
    case 'invoices':
      return 'الفواتير';
    case 'payments':
      return 'الدفعات';
    case 'inventory':
      return 'المخزون';
    case 'shipping':
      return 'الشحن';
    case 'accounts':
      return 'الحسابات';
    case 'auth':
      return 'الدخول';
    case 'system':
      return 'النظام';
    default:
      return module;
  }
}

class _SummaryCard extends StatelessWidget {
  final AuditLogSummary summary;
  final bool available;
  final bool isOffline;

  const _SummaryCard({
    required this.summary,
    required this.available,
    required this.isOffline,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final topUser = !available || isOffline
        ? 'غير متاح'
        : summary.topUsers.isEmpty
            ? '—'
            : summary.topUsers.first.user;
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        child: Column(
          children: [
            if (isOffline)
              Text(available
                  ? 'ملخص محفوظ وقت آخر تحديث، وليس أرقام اليوم الحالية'
                  : 'الملخص غير متاح في النسخة المحفوظة'),
            Row(
              children: [
                _StatTile(
                    label: 'عمليات اليوم',
                    value: available ? '${summary.todayCount}' : 'غير متاح',
                    color: scheme.primary),
                _StatTile(
                    label: 'فاشلة اليوم',
                    value: available ? '${summary.todayFailed}' : 'غير متاح',
                    color: scheme.error),
                _StatTile(
                    label: 'الأكثر نشاطاً',
                    value: topUser,
                    color: scheme.onSurface),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  final String label;
  final String value;
  final Color color;

  const _StatTile(
      {required this.label, required this.value, required this.color});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Column(
        children: [
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 18, fontWeight: FontWeight.bold, color: color),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _SearchField extends StatelessWidget {
  final TextEditingController controller;
  final ValueChanged<String> onChanged;

  const _SearchField({required this.controller, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      onChanged: onChanged,
      textInputAction: TextInputAction.search,
      decoration: const InputDecoration(
        prefixIcon: Icon(Icons.search),
        hintText: 'ابحث برقم الطلب، اسم العميل، رمز المادة، اسم المستخدم',
        border: OutlineInputBorder(),
        isDense: true,
      ),
    );
  }
}

class _QuickFilters extends StatelessWidget {
  final AuditLogProvider provider;

  const _QuickFilters({required this.provider});

  @override
  Widget build(BuildContext context) {
    final filters = provider.filters;
    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        FilterChip(
          label: const Text('حساسة فقط'),
          selected: filters.sensitiveOnly,
          onSelected: (_) => provider.toggleSensitiveOnly(),
        ),
        Chip(
          avatar: const Icon(Icons.date_range, size: 18),
          label: Text(filters.datePreset.label),
        ),
        if (_hasActiveFilters(filters))
          ActionChip(
            avatar: const Icon(Icons.restart_alt, size: 18),
            label: const Text('إعادة الضبط'),
            onPressed: () => provider.resetFilters(),
          ),
      ],
    );
  }
}

class _AuditTile extends StatefulWidget {
  final AuditLogEntry entry;
  final VoidCallback onTap;

  const _AuditTile({required this.entry, required this.onTap});

  @override
  State<_AuditTile> createState() => _AuditTileState();
}

class _AuditTileState extends State<_AuditTile> {
  bool _showFullDate = false;

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final scheme = Theme.of(context).colorScheme;
    final visual = auditVisualFor(entry);
    final title =
        entry.safeDescription.isNotEmpty ? entry.safeDescription : entry.action;
    final who = [
      if (entry.module.isNotEmpty) auditModuleLabel(entry.module),
      if (entry.role.isNotEmpty) auditRoleLabel(entry.role),
      if (entry.safeUserName.isNotEmpty) entry.safeUserName,
    ].join(' · ');
    final relative = auditRelativeTime(entry.timestamp, entry.timestampDisplay);

    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                backgroundColor: visual.color.withValues(alpha: 0.15),
                child: Icon(visual.icon, color: visual.color, size: 20),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                          fontWeight: FontWeight.w600, height: 1.4),
                    ),
                    const SizedBox(height: 4),
                    if (who.isNotEmpty)
                      Text(
                        who,
                        style: TextStyle(
                            fontSize: 12, color: scheme.onSurfaceVariant),
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (entry.isSensitive)
                          _TagChip(text: 'حساسة', color: Colors.orange),
                        if (entry.isFailed)
                          _TagChip(text: 'فشل', color: scheme.error),
                        GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () =>
                              setState(() => _showFullDate = !_showFullDate),
                          child: Text(
                            _showFullDate ? entry.timestampDisplay : relative,
                            style:
                                TextStyle(fontSize: 12, color: scheme.primary),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TagChip extends StatelessWidget {
  final String text;
  final Color color;

  const _TagChip({required this.text, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        text,
        style:
            TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color),
      ),
    );
  }
}

class _SkeletonTile extends StatelessWidget {
  const _SkeletonTile();

  @override
  Widget build(BuildContext context) {
    final color =
        Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.08);
    return Container(
      height: 72,
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(12),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(Icons.inbox_outlined,
              size: 56, color: Theme.of(context).colorScheme.onSurfaceVariant),
          const SizedBox(height: 12),
          const Text('لا توجد عمليات مطابقة للفلاتر الحالية'),
        ],
      ),
    );
  }
}

class _ErrorState extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;

  const _ErrorState({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 48),
      child: Column(
        children: [
          Icon(Icons.error_outline,
              size: 56, color: Theme.of(context).colorScheme.error),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: onRetry,
            icon: const Icon(Icons.refresh),
            label: const Text('إعادة المحاولة'),
          ),
        ],
      ),
    );
  }
}

class _OfflineBanner extends StatelessWidget {
  const _OfflineBanner({this.cachedAt});

  final DateTime? cachedAt;

  @override
  Widget build(BuildContext context) {
    final loadedAt = cachedAt?.toLocal();
    final timestamp = loadedAt == null
        ? ''
        : ' (آخر تحميل: ${loadedAt.year.toString().padLeft(4, '0')}-'
            '${loadedAt.month.toString().padLeft(2, '0')}-'
            '${loadedAt.day.toString().padLeft(2, '0')} '
            '${loadedAt.hour.toString().padLeft(2, '0')}:'
            '${loadedAt.minute.toString().padLeft(2, '0')})';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.orange.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          const Icon(Icons.cloud_off, color: Colors.orange, size: 20),
          const SizedBox(width: 8),
          Expanded(
            child: Text('أنت غير متصل، تعرض آخر بيانات محفوظة$timestamp'),
          ),
        ],
      ),
    );
  }
}
