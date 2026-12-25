import 'package:flutter/material.dart';
import '../core/app_toast.dart';
import '../services/api_service.dart';

class ForcePasswordChangeScreen extends StatefulWidget {
  final VoidCallback onComplete;

  const ForcePasswordChangeScreen({super.key, required this.onComplete});

  @override
  State<ForcePasswordChangeScreen> createState() =>
      _ForcePasswordChangeScreenState();
}

class _ForcePasswordChangeScreenState extends State<ForcePasswordChangeScreen> {
  final _oldPassword = TextEditingController();
  final _newPassword = TextEditingController();
  final _confirmPassword = TextEditingController();
  bool _saving = false;
  bool _passwordChanged = false;
  bool _obscureOld = true;
  bool _obscureNew = true;
  bool _obscureConfirm = true;
  String? _error;
  String? _successMessage;

  @override
  void dispose() {
    _oldPassword.dispose();
    _newPassword.dispose();
    _confirmPassword.dispose();
    super.dispose();
  }

  bool get _isPasswordValid {
    final p = _newPassword.text;
    final hasMinLength = p.length >= 10;
    final hasLetter = RegExp(r'[A-Za-z]').hasMatch(p);
    final hasDigit = RegExp(r'\d').hasMatch(p);
    final hasSpecial = RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(p);
    final isCommon = RegExp(
      r'^(password|password123|1234567890|qwerty123|admin123|welcome1)$',
      caseSensitive: false,
    ).hasMatch(p);

    return hasMinLength && hasLetter && hasDigit && hasSpecial && !isCommon;
  }

  bool get _canSubmit {
    return !_saving &&
        !_passwordChanged &&
        _oldPassword.text.isNotEmpty &&
        _isPasswordValid &&
        _newPassword.text == _confirmPassword.text &&
        _newPassword.text != _oldPassword.text;
  }

  Future<void> _submit() async {
    if (!_isPasswordValid) {
      setState(() {
        _error = 'يجب استيفاء جميع متطلبات كلمة المرور.';
      });
      return;
    }
    final nextPassword = _newPassword.text;
    if (nextPassword == _oldPassword.text) {
      setState(() => _error = 'اختر كلمة مرور مختلفة عن الحالية.');
      return;
    }
    if (nextPassword != _confirmPassword.text) {
      setState(() => _error = 'تأكيد كلمة المرور غير مطابق.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
      _successMessage = null;
    });
    try {
      await ApiService().auth.changePassword(_oldPassword.text, nextPassword);
    } catch (error) {
      // المرحلة 1: فشل تغيير كلمة المرور؛ لم تتغير الجلسة بعد
      if (mounted) {
        setState(() {
          _error = 'تعذر تغيير كلمة المرور: ${AppToast.messageForError(error)}';
          _saving = false;
        });
      }
      return;
    }

    if (!mounted) return;
    setState(() {
      _passwordChanged = true;
      _successMessage = 'تم تغيير كلمة المرور بنجاح.';
    });
    // المرحلة 2: إنهاء الجلسة المؤقتة على الخادم ومحلياً
    try {
      await ApiService().auth.logout();
      if (mounted) widget.onComplete();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = 'تم تغيير كلمة المرور بنجاح، لكن تعذر إنهاء الجلسة: '
              '${AppToast.messageForError(error)}. استخدم تسجيل الخروج لإعادة المحاولة.';
          _saving = false;
        });
      }
    }
  }

  Future<void> _logout() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await ApiService().auth.logout();
      if (mounted) widget.onComplete();
    } catch (_) {
      // المحاولة الثانية: إنهاء الجلسة محلياً فقط إذا فشل الخروج الكامل
      try {
        await ApiService().setSession(null);
        if (mounted) widget.onComplete();
      } catch (error) {
        if (mounted) {
          setState(() {
            _error = _passwordChanged
                ? 'تم تغيير كلمة المرور بنجاح، لكن تعذر إنهاء الجلسة المحلية: ${AppToast.messageForError(error)}.'
                : 'تعذر تسجيل الخروج: ${AppToast.messageForError(error)}';
            _saving = false;
          });
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: false,
        title: const Text('تغيير كلمة المرور'),
        actions: [
          TextButton(
            onPressed: _saving ? null : _logout,
            child: const Text('تسجيل الخروج'),
          ),
        ],
      ),
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.lock_reset, size: 48),
                    const SizedBox(height: 12),
                    Text(
                      'كلمة المرور مؤقتة. غيّرها قبل متابعة استخدام التطبيق.',
                      style: Theme.of(context).textTheme.titleMedium,
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: _oldPassword,
                      obscureText: _obscureOld,
                      enabled: !_saving && !_passwordChanged,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور الحالية',
                        suffixIcon: IconButton(
                          icon: Icon(_obscureOld
                              ? Icons.visibility
                              : Icons.visibility_off),
                          onPressed: () =>
                              setState(() => _obscureOld = !_obscureOld),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _newPassword,
                      obscureText: _obscureNew,
                      enabled: !_saving && !_passwordChanged,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'كلمة المرور الجديدة',
                        suffixIcon: IconButton(
                          icon: Icon(_obscureNew
                              ? Icons.visibility
                              : Icons.visibility_off),
                          onPressed: () =>
                              setState(() => _obscureNew = !_obscureNew),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    _buildRequirementList(_newPassword.text),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _confirmPassword,
                      obscureText: _obscureConfirm,
                      enabled: !_saving && !_passwordChanged,
                      onChanged: (_) => setState(() {}),
                      decoration: InputDecoration(
                        labelText: 'تأكيد كلمة المرور',
                        suffixIcon: IconButton(
                          icon: Icon(_obscureConfirm
                              ? Icons.visibility
                              : Icons.visibility_off),
                          onPressed: () => setState(
                              () => _obscureConfirm = !_obscureConfirm),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (_successMessage != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _successMessage!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _canSubmit ? _submit : null,
                        child: _saving
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Text('تغيير كلمة المرور'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRequirementList(String password) {
    final requirements = [
      (text: '10 محارف على الأقل', met: password.length >= 10),
      (text: 'أحرف كبيرة وصغيرة', met: RegExp(r'[A-Za-z]').hasMatch(password)),
      (text: 'أرقام (0-9)', met: RegExp(r'\d').hasMatch(password)),
      (
        text: 'رموز خاصة (!@#\$...)',
        met: RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(password)
      ),
    ];

    return Column(
      children: requirements.map((req) {
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            children: [
              Icon(
                req.met ? Icons.check_circle : Icons.circle_outlined,
                size: 14,
                color: req.met ? Colors.green : Colors.grey,
              ),
              const SizedBox(width: 8),
              Text(
                req.text,
                style: TextStyle(
                  fontSize: 12,
                  color: req.met ? Colors.green : Colors.grey[700],
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }
}
