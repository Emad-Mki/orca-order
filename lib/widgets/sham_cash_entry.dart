import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/api_service.dart';
import '../services/sham_cash_service.dart';
import '../utils/app_toast.dart';

class ShamCashEntry extends StatefulWidget {
  const ShamCashEntry({
    super.key,
    this.menu = false,
    this.floating = false,
    this.summary = false,
    this.cacheLoader,
    this.refreshLoader,
  });

  final bool menu;
  final bool floating;
  final bool summary;
  final Future<Map<String, dynamic>?> Function()? cacheLoader;
  final Future<Map<String, dynamic>?> Function()? refreshLoader;

  @override
  State<ShamCashEntry> createState() => _ShamCashEntryState();
}

class _ShamCashEntryState extends State<ShamCashEntry> {
  Map<String, dynamic>? _settings;
  bool _loading = true;
  String? _error;
  bool _stale = false;
  int _generation = 0;
  String? _identity;
  final ValueNotifier<int> _updates = ValueNotifier<int>(0);
  bool _sheetOpen = false;
  bool _updatesDisposed = false;

  String get _sessionIdentity {
    final api = ApiService();
    return jsonEncode([
      api.token,
      api.currentUser?['user_id'],
      api.currentUser?['customer_id'],
      api.currentUser?['role'],
    ]);
  }

  void _update(VoidCallback change) {
    if (!mounted) return;
    setState(change);
    _updates.value++;
  }

  @override
  void initState() {
    super.initState();
    ShamCashService.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ShamCashService.changes.removeListener(_load);
    _generation++;
    _settings = null;
    if (_sheetOpen) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_updatesDisposed) _updates.value++;
      });
    } else {
      _disposeUpdates();
    }
    super.dispose();
  }

  void _disposeUpdates() {
    if (_updatesDisposed) return;
    _updatesDisposed = true;
    _updates.dispose();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    final identity = _sessionIdentity;
    final identityChanged = _identity != null && _identity != identity;
    bool active() =>
        mounted && generation == _generation && identity == _sessionIdentity;
    _update(() {
      if (_identity != identity) {
        _settings = null;
        _stale = false;
      }
      _identity = identity;
      _loading = true;
      _error = null;
    });
    if (!ShamCashService.canView) {
      _update(() {
        _settings = null;
        _loading = false;
        _error = 'سجّل الدخول لعرض شام كاش';
      });
      return;
    }
    try {
      final cached = identityChanged
          ? null
          : await (widget.cacheLoader?.call() ?? ShamCashService.readCache());
      if (!active()) return;
      if (cached != null && _settings == null) {
        _update(() {
          _settings = cached;
          _stale = true;
        });
      }
      final current =
          await (widget.refreshLoader?.call() ?? ShamCashService.refresh());
      if (!active()) return;
      _update(() {
        _settings = current;
        _stale = false;
        _error = current == null ? 'خدمة شام كاش معطّلة حاليًا' : null;
      });
    } on ApiException catch (error) {
      if (!active()) return;
      _update(() {
        if (error.transportFailure) {
          _stale = _settings != null;
          _error = 'تعذر الاتصال؛ تحقق من الإنترنت';
        } else {
          _settings = null;
          _stale = false;
          _error = const {
            'SHAM_CASH_FORBIDDEN',
            'ROLE_NOT_ALLOWED',
            'AUTH_REQUIRED',
          }.contains(error.code.toUpperCase())
              ? 'ليست لديك صلاحية عرض شام كاش'
              : 'تعذر تحميل شام كاش من الخادم: ${error.message}';
        }
      });
    } catch (error) {
      if (!active()) return;
      _update(() {
        _settings = null;
        _stale = false;
        _error = 'تعذر تحميل بيانات شام كاش من الخادم';
      });
    } finally {
      if (active()) _update(() => _loading = false);
    }
  }

  void _open() {
    if (_sheetOpen) return;
    _load();
    _sheetOpen = true;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => ValueListenableBuilder<int>(
        valueListenable: _updates,
        builder: (context, _, __) {
          if (!mounted) {
            return const SafeArea(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('صفحة شام كاش مغلقة', textAlign: TextAlign.center),
              ),
            );
          }
          final current = _settings;
          if (current == null) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                        _loading
                            ? 'جارٍ تحميل شام كاش'
                            : _error ?? 'تعذر التحميل',
                        textAlign: TextAlign.center),
                    if (!_loading)
                      TextButton(
                          onPressed: _load,
                          child: const Text('إعادة المحاولة')),
                  ],
                ),
              ),
            );
          }
          return ShamCashSheet(
              settings: current, stale: _stale, status: _error);
        },
      ),
    ).whenComplete(() {
      _sheetOpen = false;
      if (!mounted) _disposeUpdates();
    });
  }

  @override
  Widget build(BuildContext context) {
    final available = _settings != null;
    if (widget.summary) {
      final theme = Theme.of(context);
      return Card(
        margin: EdgeInsets.zero,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: _open,
          borderRadius: BorderRadius.circular(12),
          child: SizedBox(
            height: 94,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    Icons.qr_code_2,
                    color: available
                        ? theme.colorScheme.primary
                        : theme.colorScheme.onSurfaceVariant,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'شام كاش',
                    style: theme.textTheme.titleSmall
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  Text(
                    available
                        ? _stale
                            ? 'بيانات محفوظة قد تكون قديمة'
                            : 'عرض QR ومعلومات الدفع'
                        : _loading
                            ? 'جارٍ التحميل'
                            : _error ?? 'تعذر التحميل',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    if (widget.menu) {
      return ListTile(
        leading: const Icon(Icons.qr_code_2),
        title: const Text('شام كاش'),
        subtitle: !available
            ? Text(_loading ? 'جارٍ التحميل' : _error ?? 'غير متاح حاليًا')
            : null,
        onTap: _open,
      );
    }
    if (widget.floating) {
      return FloatingActionButton.extended(
        onPressed: _open,
        icon: const Icon(Icons.qr_code_2),
        label: const Text('شام كاش'),
      );
    }
    return TextButton.icon(
      onPressed: _open,
      icon: _loading && !available
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.qr_code_2),
      label: const Text('شام كاش'),
    );
  }
}

class ShamCashSheet extends StatelessWidget {
  const ShamCashSheet({
    super.key,
    required this.settings,
    this.stale = false,
    this.status,
  });
  final Map<String, dynamic> settings;
  final bool stale;
  final String? status;

  Widget _missingImage() => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.image_not_supported_outlined,
                color: Colors.grey, size: 64),
            SizedBox(height: 8),
            Text('الصورة غير متاحة',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black87)),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final id = settings['identifier']?.toString() ?? '';
    Uint8List? bytes;
    try {
      final encoded = settings['image_base64'];
      if (encoded is String && encoded.isNotEmpty) {
        bytes = base64Decode(encoded);
      }
    } on FormatException {
      bytes = null;
    }
    final groups = <String>[];
    for (var i = 0; i < id.length; i += 4) {
      groups.add(id.substring(i, (i + 4).clamp(0, id.length)));
    }
    Future<void> copy() async {
      await Clipboard.setData(ClipboardData(text: id));
      if (context.mounted) {
        AppToast.show(context, 'تم نسخ المعرّف');
      }
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('شام كاش', style: Theme.of(context).textTheme.titleLarge),
            if (stale)
              const Text(
                'بيانات محفوظة قد تكون قديمة؛ تحقق من وجهة الدفع قبل التحويل.',
                textAlign: TextAlign.center,
              ),
            if (status != null) Text(status!, textAlign: TextAlign.center),
            Text(
              'آخر تحديث: ${settings['_verified_at']?.toString() ?? 'غير معروف'}',
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                  color: Colors.white, borderRadius: BorderRadius.circular(20)),
              child: SizedBox(
                width: 240,
                height: 240,
                child: bytes == null
                    ? _missingImage()
                    : Image.memory(bytes,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => _missingImage()),
              ),
            ),
            const SizedBox(height: 16),
            Text(settings['account_name']?.toString() ?? '',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 8),
            Semantics(
              button: true,
              label: 'نسخ معرّف شام كاش',
              child: InkWell(
                onTap: copy,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Directionality(
                      textDirection: TextDirection.ltr,
                      child: Text(
                        groups.join(' '),
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            TextButton.icon(
                onPressed: copy,
                icon: const Icon(Icons.copy),
                label: const Text('نسخ المعرّف')),
            const SizedBox(height: 8),
            const Text(
                'بعد التحويل، يرجى إرسال إشعار الدفع أو الإيصال إلى المحاسب.',
                textAlign: TextAlign.center),
            const Text(
              'بيانات الدفع عامة وغير مرتبطة بطلب أو مبلغ محدد.',
              textAlign: TextAlign.center,
            ),
            const Text(
              'لم يتحقق التطبيق من تطابق صورة QR مع المعرّف؛ تأكد منهما قبل التحويل.',
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}
