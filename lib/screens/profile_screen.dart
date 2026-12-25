import 'package:flutter/material.dart';
import '../main.dart';
import '../services/api_service.dart';
import '../settings/setting_definitions.dart';
import '../utils/guarded_navigation.dart';
import '../utils/app_toast.dart';
import '../utils/permissions.dart';

class ProfileScreen extends StatefulWidget {
  final Map<String, dynamic>? session;

  const ProfileScreen({super.key, this.session});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _currentPasswordCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _confirmPasswordCtrl = TextEditingController();
  bool _loading = false;
  bool _allowPop = false;
  bool _showCurrentPassword = false;
  bool _showNewPassword = false;
  bool _showConfirmPassword = false;
  late String _initialName;
  late String _initialPhone;

  bool get _dirty =>
      _nameCtrl.text != _initialName ||
      _phoneCtrl.text != _initialPhone ||
      _currentPasswordCtrl.text.isNotEmpty ||
      _passCtrl.text.isNotEmpty ||
      _confirmPasswordCtrl.text.isNotEmpty;

  Map<String, dynamic> get _session =>
      ApiService().currentUser ?? widget.session ?? {};

  bool get _canEditName => const {
        AppRole.admin,
        AppRole.accountant,
      }.contains(
        PermissionHelper.fromString(_session['role']?.toString() ?? ''),
      );

  int get _passwordStrength {
    final value = _passCtrl.text;
    if (value.isEmpty) return 0;
    var score = 0;
    if (value.length >= 10) score++;
    if (RegExp(r'[A-Z]').hasMatch(value) && RegExp(r'[a-z]').hasMatch(value)) {
      score++;
    }
    if (RegExp(r'\d').hasMatch(value)) score++;
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(value)) score++;
    return score;
  }

  @override
  void initState() {
    super.initState();
    final session = ApiService().currentUser ?? widget.session ?? {};
    _nameCtrl.text =
        (session[SettingDefinitions.accountName.key] ?? session['name'] ?? '')
            .toString();
    _phoneCtrl.text =
        _normalizePhone(session[SettingDefinitions.accountPhone.key]);
    _initialName = _nameCtrl.text;
    _initialPhone = _phoneCtrl.text;
    _nameCtrl.addListener(_onProfileFieldChanged);
    _phoneCtrl.addListener(_onProfileFieldChanged);
    _refreshPhone();
  }

  void _onProfileFieldChanged() {
    if (mounted) setState(() {});
  }

  bool _isSameSession(String? token, String? userId) {
    final api = ApiService();
    return token != null &&
        api.token == token &&
        api.currentUser?['user_id']?.toString() == userId;
  }

  static String _normalizePhone(Object? value) {
    const arabic = '٠١٢٣٤٥٦٧٨٩';
    const persian = '۰۱۲۳۴۵۶۷۸۹';
    final buffer = StringBuffer();
    for (final rune in (value ?? '').toString().trim().runes) {
      final char = String.fromCharCode(rune);
      final a = arabic.indexOf(char);
      final p = persian.indexOf(char);
      buffer.write(a >= 0 ? a : (p >= 0 ? p : char));
    }
    return buffer.toString();
  }

  // Refreshes the phone from the account row; the cached value stays if offline.
  Future<void> _refreshPhone() async {
    final api = ApiService();
    final requestToken = api.token;
    final currentUserSnapshot = api.currentUser;
    final requestUserId = currentUserSnapshot?['user_id']?.toString();
    if (requestToken == null || requestUserId == null) return;

    try {
      final response = await api.post({'action': 'validate_session'});

      // 1. التثبت من هوية الجلسة التي بدأ بها الطلب لمنع خلط البيانات
      if (!_isSameSession(requestToken, requestUserId)) return;

      final user = response['user'];
      if (user is! Map) return;

      // 2. مطابقة هوية المستخدم المعاد من السيرفر بالحساب الحالي
      final responseUserId = (user['user_id'] ?? user['id'])?.toString();
      if (responseUserId != requestUserId) return;

      final phone = _normalizePhone(user['phone']);

      // 3. تحديث الجلسة العالمية إذا لزم الأمر (قبل فحص mounted لأنها حالة عالمية)
      final current = api.currentUser;
      if (current != null && _isSameSession(requestToken, requestUserId)) {
        if (_normalizePhone(current['phone']) != phone) {
          final updated = Map<String, dynamic>.from(current)..['phone'] = phone;
          await api.setSession(requestToken, updated);
        }
      }

      // 4. تحديث واجهة المستخدم بعد التأكد من الحالة والجلسة
      if (!mounted) return;
      if (!_isSameSession(requestToken, requestUserId) ||
          _loading ||
          _phoneCtrl.text != _initialPhone) {
        return;
      }

      setState(() {
        _initialPhone = phone;
        _phoneCtrl.text = phone;
      });
    } catch (_) {
      // فشل الشبكة أو الجلسة منتهية: الحفاظ على البيانات المحلية المخبأة
    }
  }

  @override
  void dispose() {
    _nameCtrl.removeListener(_onProfileFieldChanged);
    _phoneCtrl.removeListener(_onProfileFieldChanged);
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    _currentPasswordCtrl.dispose();
    _passCtrl.dispose();
    _confirmPasswordCtrl.dispose();
    super.dispose();
  }

  Future<void> _updateProfile() async {
    final api = ApiService();
    final requestToken = api.token;
    final snapshotSession = api.currentUser;
    final requestUserId = snapshotSession?['user_id']?.toString();

    // تثبيت لقطة كاملة للطلب (Snapshot) لضمان اتساق البيانات
    final snapshotNameText = _nameCtrl.text;
    final snapshotPhoneText = _phoneCtrl.text;
    final snapshotName = snapshotNameText.trim();
    final snapshotPhone = _normalizePhone(snapshotPhoneText);

    final initialNameSnapshot = _initialName;
    final initialPhoneSnapshot = _initialPhone;

    final phoneChanged = snapshotPhone != _normalizePhone(initialPhoneSnapshot);
    final nameChanged = snapshotName != initialNameSnapshot;
    final canEditName = _canEditName;

    final changingPassword = _passCtrl.text.isNotEmpty ||
        _currentPasswordCtrl.text.isNotEmpty ||
        _confirmPasswordCtrl.text.isNotEmpty;
    final currentPassword = _currentPasswordCtrl.text;
    final newPassword = _passCtrl.text;
    final confirmPassword = _confirmPasswordCtrl.text;

    if (changingPassword) {
      if (currentPassword.isEmpty ||
          newPassword.isEmpty ||
          confirmPassword.isEmpty) {
        _showMessage('أدخل كلمة المرور الحالية والجديدة وتأكيدها.');
        return;
      }
      if (newPassword != confirmPassword) {
        _showMessage('تأكيد كلمة المرور الجديدة غير مطابق.');
        return;
      }
      if (newPassword.length < 10 ||
          !RegExp(r'[A-Za-z]').hasMatch(newPassword) ||
          !RegExp(r'\d').hasMatch(newPassword) ||
          !RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(newPassword) ||
          newPassword == currentPassword ||
          RegExp(
            r'^(password|password123|1234567890|qwerty123|admin123|welcome1)$',
            caseSensitive: false,
          ).hasMatch(_passCtrl.text)) {
        _showMessage(
          'استخدم 10 محارف على الأقل، مع أحرف وأرقام ورمز خاص، واختر كلمة مختلفة عن الحالية وغير شائعة.',
        );
        return;
      }
    }

    setState(() => _loading = true);
    try {
      final response = await api.post({
        'action': 'user_update',
        if (canEditName && nameChanged)
          SettingDefinitions.accountName.key: snapshotName,
        if (phoneChanged) SettingDefinitions.accountPhone.key: snapshotPhone,
        if (changingPassword) ...{
          'old_password': currentPassword,
          'new_password': newPassword,
        },
      });

      if (!_isSameSession(requestToken, requestUserId)) return;

      final serverUser = response['user'];

      // تحديث الجلسة من بيانات الخادم أو اللقطة المرسلة (Snapshot) وليس من الحقول الحالية
      if (snapshotSession != null && requestToken != null) {
        final Map<String, dynamic> updatedSession;
        if (serverUser is Map<String, dynamic>) {
          updatedSession = Map<String, dynamic>.from(serverUser);
          updatedSession['token'] ??= requestToken;
        } else {
          updatedSession = Map<String, dynamic>.from(snapshotSession);
          if (canEditName && nameChanged) {
            updatedSession['full_name'] = snapshotName;
            updatedSession['name'] = snapshotName;
          }
          if (phoneChanged) {
            updatedSession['phone'] = snapshotPhone;
          }
        }

        await api.setSession(requestToken, updatedSession);

        if (mounted && _isSameSession(requestToken, requestUserId)) {
          context
              .findAncestorStateOfType<OrcaAppState>()
              ?.updateSession(updatedSession);
        }
      }

      if (mounted && _isSameSession(requestToken, requestUserId)) {
        setState(() {
          // تحديث القيم الابتدائية للحقول التي حُفظت فعلًا فقط
          if (serverUser is Map<String, dynamic>) {
            _initialName = (serverUser['full_name'] ??
                    serverUser['name'] ??
                    snapshotNameText)
                .toString();
            _initialPhone =
                _normalizePhone(serverUser['phone'] ?? snapshotPhoneText);
          } else {
            _initialName = snapshotNameText;
            _initialPhone = snapshotPhoneText;
          }

          // مزامنة نصوص الحقول مع القيم المحفوظة رسمياً
          _nameCtrl.text = _initialName;
          _phoneCtrl.text = _initialPhone;

          _currentPasswordCtrl.clear();
          _passCtrl.clear();
          _confirmPasswordCtrl.clear();
        });
        AppToast.show(
          context,
          response['message'] ?? 'تم تحديث البيانات بنجاح',
        );
      }
    } catch (e) {
      if (mounted) {
        AppToast.show(context, 'خطأ: $e', isError: true);
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _showMessage(String message) {
    AppToast.show(context, message);
  }

  Future<void> _back() async {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (_loading) return;
    if (!_dirty) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تعديلات غير محفوظة'),
        content: const Text('احفظ التعديلات أولاً أو تجاهلها للعودة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('متابعة التحرير'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تجاهل التعديلات'),
          ),
        ],
      ),
    );
    if (discard == true && mounted) {
      popAfterGuard(context, allowPop: () => setState(() => _allowPop = true));
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _allowPop,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) _back();
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('الملف الشخصي')),
        body: ListView(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 32),
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('الحساب',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _nameCtrl,
                      enabled: !_loading,
                      readOnly: !_canEditName,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'الاسم الكامل',
                        border: const OutlineInputBorder(),
                        helperText: _canEditName
                            ? 'متاح للتعديل للحسابات المخولة'
                            : 'للتعديل، راجع المدير أو المحاسب',
                        suffixIcon: Icon(
                          _canEditName
                              ? Icons.edit_outlined
                              : Icons.lock_outline,
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _phoneCtrl,
                      enabled: !_loading,
                      onChanged: (_) => setState(() {}),
                      keyboardType: TextInputType.phone,
                      textDirection: TextDirection.ltr,
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(
                        labelText: 'رقم الهاتف',
                        hintText: 'غير مُسجّل',
                        hintTextDirection: TextDirection.rtl,
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _readOnlyDetail('الدور', _roleLabel(_session['role'])),
                    _readOnlyDetail(
                      'رقم الحساب',
                      (_session['user_id'] ?? _session['customer_id'] ?? '—')
                          .toString(),
                    ),
                    if ((_session['last_login'] ?? '').toString().isNotEmpty)
                      _readOnlyDetail(
                        'آخر تسجيل دخول',
                        _formatDate(_session['last_login']),
                      ),
                    if ((_session['groups'] ??
                            _session['group'] ??
                            _session['customer_type'] ??
                            '')
                        .toString()
                        .trim()
                        .isNotEmpty)
                      _readOnlyDetail(
                        'الفئة / المجموعة',
                        (_session['groups'] ??
                                _session['group'] ??
                                _session['customer_type'])
                            .toString(),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 12),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('الأمان',
                        style: Theme.of(context).textTheme.titleMedium),
                    const SizedBox(height: 6),
                    const Text('استخدم كلمة مرور فريدة لا تقل عن 10 محارف.'),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _currentPasswordCtrl,
                      enabled: !_loading,
                      obscureText: !_showCurrentPassword,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور الحالية',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showCurrentPassword ? 'إخفاء' : 'إظهار',
                          onPressed: () => setState(
                            () => _showCurrentPassword = !_showCurrentPassword,
                          ),
                          icon: Icon(_showCurrentPassword
                              ? Icons.visibility_off
                              : Icons.visibility),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _passCtrl,
                      enabled: !_loading,
                      obscureText: !_showNewPassword,
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور الجديدة',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showNewPassword ? 'إخفاء' : 'إظهار',
                          onPressed: () => setState(
                              () => _showNewPassword = !_showNewPassword),
                          icon: Icon(_showNewPassword
                              ? Icons.visibility_off
                              : Icons.visibility),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 8),
                    _buildStrengthIndicator(),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmPasswordCtrl,
                      enabled: !_loading,
                      obscureText: !_showConfirmPassword,
                      decoration: InputDecoration(
                        labelText: 'تأكيد كلمة المرور الجديدة',
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          tooltip: _showConfirmPassword ? 'إخفاء' : 'إظهار',
                          onPressed: () => setState(
                            () => _showConfirmPassword = !_showConfirmPassword,
                          ),
                          icon: Icon(_showConfirmPassword
                              ? Icons.visibility_off
                              : Icons.visibility),
                        ),
                      ),
                      onChanged: (_) => setState(() {}),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: FilledButton(
                onPressed: _loading || !_dirty ? null : _updateProfile,
                child: _loading
                    ? const CircularProgressIndicator(color: Colors.white)
                    : const Text('حفظ التغييرات'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _readOnlyDetail(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(width: 128, child: Text(label)),
            Expanded(child: Text(value, textAlign: TextAlign.end)),
          ],
        ),
      );

  Widget _buildStrengthIndicator() {
    final strength = _passwordStrength;
    final labels = ['أدخل كلمة مرور', 'ضعيفة', 'مقبولة', 'جيدة', 'قوية'];
    final colors = [
      Theme.of(context).colorScheme.outline,
      Colors.red,
      Colors.orange,
      Colors.lightGreen,
      Colors.green,
    ];
    return Semantics(
      label: 'قوة كلمة المرور: ${labels[strength]}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          LinearProgressIndicator(
            value: strength / 4,
            color: colors[strength],
            backgroundColor:
                Theme.of(context).colorScheme.surfaceContainerHighest,
          ),
          const SizedBox(height: 4),
          Text(labels[strength], style: Theme.of(context).textTheme.bodySmall),
        ],
      ),
    );
  }

  String _roleLabel(Object? role) =>
      switch (PermissionHelper.fromString(role?.toString() ?? '')) {
        AppRole.admin => 'مدير',
        AppRole.manager => 'مدير فرع',
        AppRole.accountant => 'محاسب',
        AppRole.warehouse => 'مستودع',
        AppRole.salesperson => 'مندوب مبيعات',
        AppRole.customer => 'زبون',
        _ => role?.toString() ?? '—',
      };

  String _formatDate(Object? value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return value.toString();
    final local = parsed.toLocal();
    return '${local.year}/${local.month.toString().padLeft(2, '0')}/${local.day.toString().padLeft(2, '0')}';
  }
}

// ============================================================
// شاشات المدير (Admin Screens)
// ============================================================

// --- إدارة المستخدمين ---
