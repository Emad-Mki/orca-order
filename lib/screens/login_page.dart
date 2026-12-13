import 'package:flutter/material.dart';
import 'dart:ui';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import '../core/app_toast.dart';
import '../services/api_service.dart';

/// شاشة تسجيل الدخول
class LoginPage extends StatefulWidget {
  final Function(Map<String, dynamic>) onLoginSuccess;
  final String? initialNotice;

  const LoginPage({
    super.key,
    required this.onLoginSuccess,
    this.initialNotice,
  });

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false;
  bool _obscurePassword = true;
  bool _biometricReady = false;
  String? _error;
  Timer? _lockTimer;
  Timer? _statusDebounce;
  Stopwatch? _lockStopwatch;
  int _lockDurationSeconds = 0;
  int _lockSeconds = 0;
  bool get _locked => _lockSeconds > 0;

  @override
  void initState() {
    super.initState();
    _error = widget.initialNotice;
    if (widget.initialNotice != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          AppToast.show(context, widget.initialNotice!, isError: true);
        }
      });
    }
    _restoreLoginState();
    _checkBiometrics();
  }

  Future<void> _checkBiometrics() async {
    try {
      final enabled = await ApiService().auth.biometricEnabled();
      final available = await LocalAuthentication().getAvailableBiometrics();
      if (!mounted) return;
      setState(() => _biometricReady = enabled && available.isNotEmpty);
    } on PlatformException {
      await ApiService().auth.forgetBiometricData();
      if (mounted) setState(() => _biometricReady = false);
    } on LocalAuthException {
      if (mounted) setState(() => _biometricReady = false);
    }
  }

  Future<void> _restoreLoginState() async {
    try {
      final username = await ApiService().auth.savedLoginUsername();
      if (!mounted) return;
      if (username != null && username.isNotEmpty) {
        _userCtrl.text = username;
      }
      await _refreshLockStatus(username ?? '');
    } catch (_) {
      // Manual login remains available if secure storage or status lookup fails.
    }
  }

  Future<void> _refreshLockStatus(String username) async {
    try {
      final status = await ApiService().auth.loginStatus(username);
      if (!mounted) return;
      if (username.trim() != _userCtrl.text.trim()) return;
      final remaining = status['remaining_seconds'];
      if (status['locked'] == true && remaining is num) {
        _startLockCountdown(remaining.ceil());
      } else {
        _stopLockCountdown();
      }
    } catch (_) {
      // The server will enforce the lock on the next login attempt.
    }
  }

  void _startLockCountdown(int seconds) {
    _lockTimer?.cancel();
    _lockDurationSeconds = seconds.clamp(0, 3600).toInt();
    _lockSeconds = _lockDurationSeconds;
    _lockStopwatch = Stopwatch()..start();
    _lockTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      if (!mounted) return;
      final elapsed = _lockStopwatch?.elapsed.inSeconds ?? 0;
      final remaining = (_lockDurationSeconds - elapsed).clamp(0, 3600).toInt();
      setState(() => _lockSeconds = remaining);
      if (remaining == 0) _stopLockCountdown();
    });
    setState(() {});
  }

  void _stopLockCountdown() {
    _lockTimer?.cancel();
    _lockTimer = null;
    _lockStopwatch?.stop();
    _lockStopwatch = null;
    if (_lockSeconds != 0 && mounted) {
      setState(() => _lockSeconds = 0);
    } else {
      _lockSeconds = 0;
    }
  }

  void _onUsernameChanged(String value) {
    if (_error != null) setState(() => _error = null);
    _statusDebounce?.cancel();
    _statusDebounce = Timer(const Duration(milliseconds: 500), () {
      _refreshLockStatus(value.trim());
    });
  }

  void _login() async {
    if (_loading || _locked) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final username = _userCtrl.text.trim();
      final password = _passCtrl.text;

      final data = await ApiService().auth.login(username, password);

      if (!mounted) return;

      Map<String, dynamic>? sessionData = data['session'];

      if (sessionData == null) {
        throw Exception('فشل في استلام بيانات الجلسة');
      }

      try {
        await _prepareBiometricLogin();
      } catch (_) {
        if (mounted) {
          setState(() {
            _error =
                'تم تسجيل الدخول، لكن تعذر تفعيل البصمة. يمكنك تفعيلها من إعدادات الأمان.';
          });
        }
      }
      if (data['previous_sessions_revoked'] == true && mounted) {
        AppToast.warning('تم إنهاء الجلسات السابقة لهذا الحساب.');
      }
      if (!mounted) return;
      AppToast.success('تم تسجيل الدخول بنجاح');
      widget.onLoginSuccess(sessionData);
    } catch (e) {
      if (mounted) {
        if (e is ApiException && e.code == 'LOCKED') {
          final seconds = e.details?['remaining_seconds'];
          if (seconds is num) _startLockCountdown(seconds.ceil());
          setState(() => _error = e.message);
          AppToast.warning(
            'الحساب مقفل مؤقتًا',
            seconds is num ? 'حاول مجددًا بعد ${seconds.ceil()} ثانية.' : null,
          );
        } else {
          setState(() => _error = AppToast.messageForError(e));
          AppToast.show(context, AppToast.messageForError(e), isError: true);
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _prepareBiometricLogin() async {
    final auth = ApiService().auth;
    if (_biometricReady) {
      await auth.enableBiometricLogin();
      return;
    }
    final available = await LocalAuthentication().getAvailableBiometrics();
    final prompted = await auth.biometricPrompted();
    if (!mounted || available.isEmpty || prompted) return;
    final enable = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('تفعيل الدخول بالبصمة'),
        content: const Text(
          'يمكنك استخدام بصمة الجهاز للدخول لاحقًا. سيظل الخادم يتحقق من جلسة الدخول.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('لاحقًا'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('تفعيل'),
          ),
        ],
      ),
    );
    await auth.markBiometricPrompted();
    if (enable == true) {
      await auth.enableBiometricLogin();
      if (mounted) setState(() => _biometricReady = true);
    }
  }

  Future<void> _loginWithBiometrics() async {
    if (_loading || !_biometricReady) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final authenticated = await LocalAuthentication().authenticate(
        localizedReason: 'تحقق من هويتك للدخول إلى Orca Order',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      if (!authenticated) return;
      final data = await ApiService().auth.biometricLogin();
      if (!mounted) return;
      final session = data['session'];
      if (session is! Map<String, dynamic>) {
        throw const ApiException(
          code: 'INVALID_RESPONSE',
          message: 'استجابة الدخول بالبصمة غير صالحة',
        );
      }
      if (data['previous_sessions_revoked'] == true) {
        AppToast.warning('تم إنهاء الجلسات السابقة لهذا الحساب.');
      }
      if (!mounted) return;
      AppToast.success('تم تسجيل الدخول بنجاح');
      widget.onLoginSuccess(session);
    } on ApiException catch (error) {
      if (error.code == 'LOCKED') {
        final seconds = error.details?['remaining_seconds'];
        if (mounted && seconds is num) _startLockCountdown(seconds.ceil());
      }
      if (mounted) {
        setState(() {
          _error = error.code == 'SESSION_REVOKED'
              ? 'تم تسجيل الدخول بحسابك من جهاز آخر. أدخل كلمة المرور للمتابعة.'
              : AppToast.messageForError(error);
          if (error.code == 'SESSION_REVOKED') _biometricReady = false;
        });
        if (error.code == 'LOCKED') {
          final seconds = error.details?['remaining_seconds'];
          AppToast.warning(
            'الحساب مقفل مؤقتًا',
            seconds is num ? 'حاول مجددًا بعد ${seconds.ceil()} ثانية.' : null,
          );
        } else {
          AppToast.show(context, AppToast.messageForError(error),
              isError: true);
        }
      }
    } on PlatformException {
      await ApiService().auth.forgetBiometricData();
      if (mounted) {
        setState(() {
          _biometricReady = false;
          _error = 'تعذر استخدام البصمة. أدخل اسم المستخدم وكلمة المرور.';
        });
      }
    } on LocalAuthException catch (error) {
      if (mounted) {
        setState(() {
          _error = error.code == LocalAuthExceptionCode.biometricLockout ||
                  error.code == LocalAuthExceptionCode.temporaryLockout
              ? 'تم قفل البصمة مؤقتًا. استخدم كلمة المرور.'
              : 'تعذر التحقق بالبصمة. استخدم كلمة المرور.';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = 'تعذر استخدام البصمة: $error. يمكنك الدخول يدويًا.';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [
                    colors.surface,
                    colors.surfaceContainerLow,
                    colors.surfaceContainerHighest,
                  ]
                : [
                    colors.surface,
                    colors.surfaceContainerLow,
                    colors.surface,
                  ],
          ),
        ),
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(24),
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: Container(
                    decoration: BoxDecoration(
                      color: colors.surface
                          .withValues(alpha: isDark ? 0.82 : 0.72),
                      borderRadius: BorderRadius.circular(24),
                      border: Border.all(
                        color: colors.outlineVariant.withValues(alpha: 0.7),
                        width: 1.5,
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          // الشعار
                          Image.asset(
                            'assets/images/logo.png',
                            width: 100,
                            height: 100,
                            errorBuilder: (context, error, stackTrace) => Icon(
                                Icons.waves,
                                size: 80,
                                color: colors.primary),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'أوركا أوردر',
                            style: TextStyle(
                              fontSize: 28,
                              fontWeight: FontWeight.bold,
                              color: colors.primary,
                            ),
                          ),
                          Text(
                            'ORCA ORDER',
                            style: TextStyle(
                              fontSize: 14,
                              letterSpacing: 2,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 32),
                          TextField(
                            controller: _userCtrl,
                            enabled: !_loading && !_locked,
                            onChanged: _onUsernameChanged,
                            style: TextStyle(color: colors.onSurface),
                            decoration: InputDecoration(
                              labelText: 'اسم المستخدم',
                              prefixIcon: Icon(Icons.person_outline,
                                  color: colors.primary),
                            ),
                          ),
                          const SizedBox(height: 16),
                          TextField(
                            controller: _passCtrl,
                            obscureText: _obscurePassword,
                            enabled: !_loading && !_locked,
                            style: TextStyle(color: colors.onSurface),
                            decoration: InputDecoration(
                              labelText: 'كلمة المرور',
                              prefixIcon: Icon(Icons.lock_outline,
                                  color: colors.primary),
                              suffixIcon: IconButton(
                                onPressed: () => setState(
                                    () => _obscurePassword = !_obscurePassword),
                                icon: Icon(_obscurePassword
                                    ? Icons.visibility
                                    : Icons.visibility_off),
                              ),
                            ),
                          ),
                          if (_error != null) ...[
                            const SizedBox(height: 16),
                            Text(
                              _error!,
                              style: TextStyle(
                                color: colors.error,
                                fontSize: 12,
                              ),
                            ),
                          ],
                          if (_locked) ...[
                            const SizedBox(height: 12),
                            Text(
                              'تم إيقاف المحاولات مؤقتًا. حاول بعد '
                              '${(_lockSeconds ~/ 60).toString().padLeft(2, '0')}:'
                              '${(_lockSeconds % 60).toString().padLeft(2, '0')}',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: colors.error,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                          const SizedBox(height: 24),
                          SizedBox(
                            width: double.infinity,
                            height: 50,
                            child: FilledButton(
                              onPressed: _loading || _locked ? null : _login,
                              child: _loading
                                  ? const CircularProgressIndicator(
                                      color: Colors.white)
                                  : const Text('دخول'),
                            ),
                          ),
                          if (_biometricReady) ...[
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: _loading || _locked
                                  ? null
                                  : _loginWithBiometrics,
                              icon: const Icon(Icons.fingerprint),
                              label: const Text('الدخول بالبصمة'),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _statusDebounce?.cancel();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }
}
