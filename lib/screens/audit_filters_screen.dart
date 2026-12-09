import 'package:flutter/material.dart';

import '../models/audit_log_entry.dart';
import '../services/api_service.dart';
import 'audit_log_screen.dart';

const List<String> _auditRoles = ['admin', 'manager', 'accountant', 'warehouse'];

const List<String> _auditModules = [
  'orders',
  'pricing',
  'invoices',
  'payments',
  'inventory',
  'shipping',
  'accounts',
  'auth',
  'system',
];

String _ymd(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

/// شاشة فلترة سجل العمليات، تُعيد AuditFilters عند التطبيق
class AuditFiltersScreen extends StatefulWidget {
  final AuditFilters initial;

  const AuditFiltersScreen({super.key, required this.initial});

  @override
  State<AuditFiltersScreen> createState() => _AuditFiltersScreenState();
}

class _AuditFiltersScreenState extends State<AuditFiltersScreen> {
  late AuditDatePreset _preset;
  late DateTime? _customFrom;
  late DateTime? _customTo;
  String? _userId;
  String? _role;
  String? _module;
  String? _status;
  late bool _sensitiveOnly;
  late final TextEditingController _actionController;

  List<({String id, String name})> _users = [];
  bool _loadingUsers = true;
  String? _usersError;

  @override
  void initState() {
    super.initState();
    final f = widget.initial;
    _preset = f.datePreset;
    _customFrom = f.customFrom;
    _customTo = f.customTo;
    _userId = f.userId;
    _role = f.role;
    _module = f.module;
    _status = f.status;
    _sensitiveOnly = f.sensitiveOnly;
    _actionController = TextEditingController(text: f.actionType ?? '');
    _loadUsers();
  }

  @override
  void dispose() {
    _actionController.dispose();
    super.dispose();
  }

  Future<void> _loadUsers() async {
    setState(() {
      _loadingUsers = true;
      _usersError = null;
    });
    try {
      final response = await ApiService().post({'action': 'users_list'});
      final raw = response['users'];
      final users = <({String id, String name})>[];
      if (raw is List) {
        for (final row in raw) {
          if (row is! Map) continue;
          final id = row['user_id']?.toString() ?? '';
          if (id.isEmpty) continue;
          final name = (row['full_name'] ?? row['username'] ?? id).toString();
          users.add((id: id, name: name));
        }
      }
      if (!mounted) return;
      setState(() {
        _users = users;
        _loadingUsers = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _usersError = 'تعذر تحميل قائمة المستخدمين';
        _loadingUsers = false;
      });
    }
  }

  Future<void> _pickDate({required bool isFrom}) async {
    final now = DateTime.now();
    final initial = (isFrom ? _customFrom : _customTo) ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(2020),
      lastDate: now.add(const Duration(days: 1)),
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (isFrom) {
        _customFrom = picked;
        if (_customTo != null && _customTo!.isBefore(picked)) _customTo = picked;
      } else {
        _customTo = picked;
        if (_customFrom != null && _customFrom!.isAfter(picked)) _customFrom = picked;
      }
    });
  }

  void _reset() {
    const defaults = AuditFilters();
    setState(() {
      _preset = defaults.datePreset;
      _customFrom = null;
      _customTo = null;
      _userId = null;
      _role = null;
      _module = null;
      _status = null;
      _sensitiveOnly = false;
      _actionController.clear();
    });
  }

  void _apply() {
    final actionType = _actionController.text.trim();
    final isCustom = _preset == AuditDatePreset.custom;
    Navigator.pop(
      context,
      AuditFilters(
        datePreset: _preset,
        customFrom: isCustom ? _customFrom : null,
        customTo: isCustom ? _customTo : null,
        userId: _userId,
        role: _role,
        module: _module,
        actionType: actionType.isEmpty ? null : actionType,
        status: _status,
        sensitiveOnly: _sensitiveOnly,
      ),
    );
  }

  Widget _section(String title) => Padding(
        padding: const EdgeInsets.only(top: 16, bottom: 8),
        child: Text(
          title,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  Widget _dropdown({
    required String label,
    required String? value,
    required List<({String value, String label})> options,
    required ValueChanged<String?> onChanged,
    bool enabled = true,
  }) {
    final items = <DropdownMenuItem<String?>>[
      const DropdownMenuItem<String?>(value: null, child: Text('الكل')),
      for (final o in options)
        DropdownMenuItem<String?>(value: o.value, child: Text(o.label)),
    ];
    if (value != null && !options.any((o) => o.value == value)) {
      items.add(DropdownMenuItem<String?>(value: value, child: Text(value)));
    }
    return InputDecorator(
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
        isDense: true,
      ),
      child: DropdownButtonHideUnderline(
        child: DropdownButton<String?>(
          value: value,
          isExpanded: true,
          items: items,
          onChanged: enabled ? onChanged : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isCustom = _preset == AuditDatePreset.custom;

    final userOptions = [for (final u in _users) (value: u.id, label: u.name)];
    final roleOptions = [for (final r in _auditRoles) (value: r, label: auditRoleLabel(r))];
    final moduleOptions = [for (final m in _auditModules) (value: m, label: auditModuleLabel(m))];

    return Scaffold(
      appBar: AppBar(title: const Text('فلترة السجل')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _section('الفترة'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final p in AuditDatePreset.values)
                ChoiceChip(
                  label: Text(p.label),
                  selected: _preset == p,
                  onSelected: (_) => setState(() => _preset = p),
                ),
            ],
          ),
          if (isCustom) ...[
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isFrom: true),
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text(_customFrom == null ? 'من تاريخ' : _ymd(_customFrom!)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _pickDate(isFrom: false),
                    icon: const Icon(Icons.calendar_today, size: 18),
                    label: Text(_customTo == null ? 'إلى تاريخ' : _ymd(_customTo!)),
                  ),
                ),
              ],
            ),
          ],
          _section('المستخدم'),
          _dropdown(
            label: 'المستخدم',
            value: _userId,
            options: userOptions,
            enabled: !_loadingUsers,
            onChanged: (v) => setState(() => _userId = v),
          ),
          if (_loadingUsers)
            const Padding(
              padding: EdgeInsets.only(top: 8),
              child: LinearProgressIndicator(minHeight: 2),
            ),
          if (_usersError != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _usersError!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ),
          _section('الدور'),
          _dropdown(
            label: 'الدور',
            value: _role,
            options: roleOptions,
            onChanged: (v) => setState(() => _role = v),
          ),
          _section('الوحدة'),
          _dropdown(
            label: 'الوحدة',
            value: _module,
            options: moduleOptions,
            onChanged: (v) => setState(() => _module = v),
          ),
          _section('نوع العملية'),
          TextField(
            controller: _actionController,
            decoration: const InputDecoration(
              labelText: 'نوع العملية',
              hintText: 'مثال: UPDATE_PRICE',
              border: OutlineInputBorder(),
              isDense: true,
            ),
          ),
          _section('الحالة'),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ChoiceChip(
                label: const Text('الكل'),
                selected: _status == null,
                onSelected: (_) => setState(() => _status = null),
              ),
              ChoiceChip(
                label: const Text('نجاح'),
                selected: _status == 'success',
                onSelected: (_) => setState(() => _status = 'success'),
              ),
              ChoiceChip(
                label: const Text('فشل'),
                selected: _status == 'failed',
                onSelected: (_) => setState(() => _status = 'failed'),
              ),
            ],
          ),
          _section('خيارات إضافية'),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('العمليات الحساسة فقط'),
            value: _sensitiveOnly,
            onChanged: (v) => setState(() => _sensitiveOnly = v),
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: _reset,
                  child: const Text('إعادة الضبط'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  onPressed: _apply,
                  child: const Text('تطبيق'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
