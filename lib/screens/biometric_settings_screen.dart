import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';

import '../services/api_service.dart';

class BiometricSettingsScreen extends StatefulWidget {
  const BiometricSettingsScreen({super.key});

  @override
  State<BiometricSettingsScreen> createState() =>
      _BiometricSettingsScreenState();
}

class _BiometricSettingsScreenState extends State<BiometricSettingsScreen> {
  bool _enabled = false;
  bool _available = false;
  bool _loading = true;
  String? _message;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _loading = true);
    try {
      final biometric = await ApiService().auth.biometricEnabled();
      final types = await LocalAuthentication().getAvailableBiometrics();
      if (!mounted) return;
      setState(() {
        _enabled = biometric;
        _available = types.isNotEmpty;
        _loading = false;
      });
    } on PlatformException {
      await ApiService().auth.forgetBiometricData();
      if (mounted) {
        setState(() {
          _enabled = false;
          _available = false;
          _loading = false;
          _message = 'تعذر الوصول للتخزين الآمن؛ أعد تفعيل البصمة يدويًا.';
        });
      }
    } on LocalAuthException {
      if (mounted) {
        setState(() {
          _enabled = false;
          _available = false;
          _loading = false;
          _message = 'تعذر التحقق من البصمة؛ يظل الدخول اليدوي متاحًا.';
        });
      }
    }
  }

  Future<void> _enable() async {
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      final types = await LocalAuthentication().getAvailableBiometrics();
      if (types.isEmpty) {
        setState(() {
          _available = false;
          _loading = false;
          _message = 'لا توجد بصمة مسجلة على هذا الجهاز.';
        });
        return;
      }
      final authenticated = await LocalAuthentication().authenticate(
        localizedReason: 'تأكيد تفعيل الدخول إلى Orca Order بالبصمة',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      if (!authenticated) {
        setState(() => _loading = false);
        return;
      }
      await ApiService().auth.enableBiometricLogin();
      if (mounted) {
        setState(() {
          _enabled = true;
          _available = true;
          _loading = false;
          _message = 'تم تفعيل الدخول بالبصمة لهذا الجهاز.';
        });
      }
    } on LocalAuthException catch (error) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _message = error.code == LocalAuthExceptionCode.biometricLockout ||
                error.code == LocalAuthExceptionCode.temporaryLockout
            ? 'البصمة مقفلة مؤقتًا. استخدم كلمة المرور ثم أعد المحاولة.'
            : 'تعذر التحقق بالبصمة؛ يمكنك استخدام كلمة المرور.';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _message = 'تعذر تفعيل الدخول بالبصمة: $error';
        });
      }
    }
  }

  Future<void> _forget() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('نسيان هذا الجهاز'),
        content: const Text(
          'سيتم إلغاء بيانات الدخول بالبصمة لهذا الجهاز. لن يتم إنهاء الجلسة الحالية.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('إلغاء'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('نسيان الجهاز'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    setState(() {
      _loading = true;
      _message = null;
    });
    try {
      await ApiService().auth.forgetBiometricCredential();
      if (mounted) {
        setState(() {
          _enabled = false;
          _loading = false;
          _message = 'تم حذف بيانات البصمة وإبطالها على الخادم.';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _loading = false;
          _message = 'تعذر إبطال بيانات هذا الجهاز: $error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الأمان والدخول بالبصمة')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Card(
            child: ListTile(
              leading: Icon(
                _enabled ? Icons.fingerprint : Icons.security,
                color: _enabled
                    ? Theme.of(context).colorScheme.primary
                    : Theme.of(context).colorScheme.onSurfaceVariant,
              ),
              title: const Text('الدخول بالبصمة'),
              subtitle: Text(
                _enabled
                    ? 'مفعّل على هذا الجهاز'
                    : 'غير مفعّل؛ يتطلب بصمة مسجلة',
              ),
            ),
          ),
          if (_message != null) ...[
            const SizedBox(height: 12),
            Text(_message!, textAlign: TextAlign.center),
          ],
          const SizedBox(height: 16),
          if (!_enabled)
            FilledButton.icon(
              onPressed: _loading || !_available ? null : _enable,
              icon: const Icon(Icons.fingerprint),
              label: const Text('تفعيل الدخول بالبصمة'),
            )
          else
            OutlinedButton.icon(
              onPressed: _loading ? null : _forget,
              icon: const Icon(Icons.phonelink_erase),
              label: const Text('نسيان هذا الجهاز'),
            ),
          if (_loading) ...[
            const SizedBox(height: 18),
            const Center(child: CircularProgressIndicator()),
          ],
          if (!_available && !_loading)
            const Padding(
              padding: EdgeInsets.only(top: 12),
              child: Text(
                'لا تتوفر بصمة مسجلة. يظل الدخول باسم المستخدم وكلمة المرور متاحًا.',
                textAlign: TextAlign.center,
              ),
            ),
        ],
      ),
    );
  }
}
