import 'package:flutter/material.dart';

import '../screens/backup_settings_screen.dart';
import '../services/backup_service.dart';

/// تنبيه للمدير عند مرور أكثر من 48 ساعة دون نسخة احتياطية ناجحة.
/// يختفي تلقائياً عند فشل التحميل حتى لا يعطّل الصفحة الرئيسية.
class BackupStaleBanner extends StatefulWidget {
  final Map<String, dynamic> session;

  const BackupStaleBanner({super.key, required this.session});

  @override
  State<BackupStaleBanner> createState() => _BackupStaleBannerState();
}

class _BackupStaleBannerState extends State<BackupStaleBanner> {
  bool _stale = false;

  @override
  void initState() {
    super.initState();
    _check();
  }

  Future<void> _check() async {
    try {
      final res = await BackupService().getStatus();
      if (mounted) setState(() => _stale = res.status.isStale);
    } catch (_) {
      // تجاهل الخطأ: التنبيه اختياري ولا يجب أن يعطل الصفحة.
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_stale) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.errorContainer,
      child: InkWell(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => BackupSettingsScreen(session: widget.session),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: scheme.onErrorContainer),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'لا توجد نسخة احتياطية ناجحة منذ أكثر من 48 ساعة. اضغط لإنشاء نسخة.',
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
              Icon(Icons.chevron_left, color: scheme.onErrorContainer),
            ],
          ),
        ),
      ),
    );
  }
}
