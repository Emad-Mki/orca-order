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
  });

  final bool menu;
  final bool floating;
  final bool summary;

  @override
  State<ShamCashEntry> createState() => _ShamCashEntryState();
}

class _ShamCashEntryState extends State<ShamCashEntry> {
  Map<String, dynamic>? _settings;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    ShamCashService.changes.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ShamCashService.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    if (!ShamCashService.canView) {
      if (mounted) {
        setState(() {
          _settings = null;
          _loading = false;
        });
      }
      return;
    }
    try {
      final api = ApiService();
      final token = api.token;
      final userId = api.currentUser?['user_id'];
      final customerId = api.currentUser?['customer_id'];
      final role = api.currentUser?['role'];
      final cached = await ShamCashService.readCache();
      if (mounted &&
          cached != null &&
          ShamCashService.canView &&
          api.token == token &&
          api.currentUser?['user_id'] == userId &&
          api.currentUser?['customer_id'] == customerId &&
          api.currentUser?['role'] == role) {
        setState(() => _settings = cached);
      }
      final current = await ShamCashService.refresh();
      if (mounted) {
        setState(() {
          _settings = current;
          _error = null;
        });
      }
    } on ApiException catch (error) {
      if (mounted) {
        setState(() {
          if (!error.transportFailure) _settings = null;
          _error = error.transportFailure ? null : error.message;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _settings = null;
          _error = 'تعذر تحميل بيانات شام كاش';
        });
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _open() {
    final settings = _settings;
    if (settings == null) return;
    final request = ShamCashService.refresh();
    request.then((current) {
      if (mounted) setState(() => _settings = current);
    }, onError: (Object error, StackTrace stack) {
      if (mounted && (error is! ApiException || !error.transportFailure)) {
        setState(() => _settings = null);
      }
    });
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => FutureBuilder<Map<String, dynamic>?>(
        future: request,
        initialData: settings,
        builder: (context, snapshot) {
          final error = snapshot.error;
          if (error != null &&
              (error is! ApiException || !error.transportFailure)) {
            return const SafeArea(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('تعذر تحميل بيانات شام كاش',
                    textAlign: TextAlign.center),
              ),
            );
          }
          final current = snapshot.data;
          if (current == null) {
            return const SafeArea(
              child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('غير متاح حاليًا', textAlign: TextAlign.center),
              ),
            );
          }
          return ShamCashSheet(settings: current);
        },
      ),
    );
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
          onTap: available ? _open : null,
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
                        ? 'عرض QR ومعلومات الدفع'
                        : _loading
                            ? 'جارٍ التحميل'
                            : 'غير متاح حاليًا',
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
        enabled: available,
        onTap: available ? _open : null,
      );
    }
    if (!available && !_loading) return const SizedBox.shrink();
    if (widget.floating) {
      if (!available) {
        return const SizedBox.shrink();
      }
      return FloatingActionButton.extended(
        onPressed: _open,
        icon: const Icon(Icons.qr_code_2),
        label: const Text('شام كاش'),
      );
    }
    return TextButton.icon(
      onPressed: available ? _open : null,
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
  const ShamCashSheet({super.key, required this.settings});
  final Map<String, dynamic> settings;

  Widget _missingImage() => const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.image_not_supported_outlined,
                color: Colors.grey, size: 64),
            SizedBox(height: 8),
            Text('تعذر تحميل صورة QR',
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
                      child: Text(groups.join(' '),
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontFamily: 'monospace')),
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
          ],
        ),
      ),
    );
  }
}
