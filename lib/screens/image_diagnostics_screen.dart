import 'package:flutter/material.dart';

import '../services/api_service.dart';
import '../services/product_image_cache.dart';
import '../utils/app_toast.dart';

class ImageDiagnosticsScreen extends StatefulWidget {
  const ImageDiagnosticsScreen({super.key});

  @override
  State<ImageDiagnosticsScreen> createState() => _ImageDiagnosticsScreenState();
}

class _ImageDiagnosticsScreenState extends State<ImageDiagnosticsScreen> {
  Map<String, dynamic>? _report;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _diagnose();
  }

  Future<void> _diagnose([int offset = 0]) async {
    setState(() => _busy = true);
    try {
      final result = await ApiService()
          .post({'action': 'diagnoseImages', 'offset': offset});
      if (mounted) setState(() => _report = result);
    } catch (error, stack) {
      debugPrint('Image diagnostics failed: $error\n$stack');
      if (mounted) {
        AppToast.show(context, 'تعذر فحص الصور، يرجى المحاولة لاحقاً',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rebuild() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إعادة بناء فهرس الصور؟'),
        content: const Text(
            'قد تستغرق الفهرسة بعض الوقت، وقد تختفي الصور مؤقتاً أثناء إعادة البناء.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('إلغاء')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('إعادة البناء')),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await ApiService()
          .post({'action': 'image_index_restart', 'confirmed': true});
      ApiService().products.clearCachedResponses();
      if (mounted) {
        AppToast.show(
            context, 'بدأت إعادة بناء الفهرس. تحقق من حالتها في الإعدادات.');
      }
    } catch (error, stack) {
      debugPrint('Image index rebuild failed: $error\n$stack');
      if (mounted) {
        AppToast.show(context, 'تعذر إعادة بناء الفهرس', isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clearCache() async {
    setState(() => _busy = true);
    try {
      await ProductImageCacheManager.instance.emptyCache();
      PaintingBinding.instance.imageCache.clear();
      PaintingBinding.instance.imageCache.clearLiveImages();
      if (mounted) AppToast.show(context, 'تم مسح كاش الصور من هذا الجهاز');
    } catch (error, stack) {
      debugPrint('Image cache clear failed: $error\n$stack');
      if (mounted) AppToast.show(context, 'تعذر مسح كاش الصور', isError: true);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final missing = (_report?['missing'] as List?) ?? const [];
    return Scaffold(
      appBar: AppBar(title: const Text('فحص الصور')),
      body: Column(
        children: [
          if (_busy) const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                FilledButton(
                    onPressed: _busy ? null : () => _diagnose(),
                    child: const Text('فحص الصور')),
                OutlinedButton(
                    onPressed: _busy ? null : _rebuild,
                    child: const Text('إعادة بناء فهرس الصور')),
                OutlinedButton(
                    onPressed: _busy ? null : _clearCache,
                    child: const Text('مسح كاش الصور')),
              ],
            ),
          ),
          if (_report != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Text(
                  'المنتجات: ${_report!['total']} · لها صورة مفهرسة: ${_report!['with_image']} · بلا صورة مفهرسة: ${_report!['without_indexed_image']}\n${_report!['message']}'),
            ),
          if (_report != null)
            Wrap(
              spacing: 8,
              children: [
                TextButton(
                  onPressed: _busy || (_report!['offset'] as int) == 0
                      ? null
                      : () => _diagnose(
                          ((_report!['offset'] as int) - 20).clamp(0, 1 << 30)),
                  child: const Text('الصفحة السابقة'),
                ),
                TextButton(
                  onPressed: _busy || _report!['next_offset'] == null
                      ? null
                      : () => _diagnose(_report!['next_offset'] as int),
                  child: const Text('الصفحة التالية'),
                ),
              ],
            ),
          Expanded(
            child: ListView.builder(
              itemCount: missing.length,
              itemBuilder: (context, index) {
                final item = missing[index] as Map;
                final suggestions = (item['suggestions'] as List).join('، ');
                return ListTile(
                  title: Text('${item['name']} (${item['code']})'),
                  subtitle: Text(
                      '${item['reason']} — ${item['requested_name']}${suggestions.isEmpty ? '' : '\nأسماء مقترحة: $suggestions'}'),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
