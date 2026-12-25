import 'dart:async';

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' hide TextDirection;
import 'package:provider/provider.dart';

import '../providers/image_scan_provider.dart';
import '../services/api_service.dart';
import '../services/csv_export.dart';
import '../services/product_image_cache.dart';
import '../utils/app_toast.dart';
import '../utils/number_utils.dart';

class ImageDiagnosticsScreen extends StatefulWidget {
  const ImageDiagnosticsScreen({super.key});

  @override
  State<ImageDiagnosticsScreen> createState() => _ImageDiagnosticsScreenState();
}

class _ImageDiagnosticsScreenState extends State<ImageDiagnosticsScreen> {
  final TextEditingController _searchController = TextEditingController();
  late final ImageScanProvider _scan;
  Timer? _indexStatusTimer;
  Future<String>? _indexStatusRequest;
  String _query = '';
  bool _busy = false;
  bool _indexBuilding = false;
  String? _indexStatusError;
  String? _indexStatus;

  static const _activeIndexStatuses = {
    'pending',
    'running',
    'continuing',
  };

  @override
  void initState() {
    super.initState();
    // الفحص لا يبدأ عند الدخول، بل بالضغط على زر «فحص الصور» فقط
    _scan = context.read<ImageScanProvider>();
    _scan.setScreenVisible(true);
    unawaited(_refreshIndexStatus());
    _indexStatusTimer = Timer.periodic(
      const Duration(seconds: 15),
      (_) => _refreshIndexStatus(),
    );
  }

  @override
  void dispose() {
    _scan.setScreenVisible(false);
    _indexStatusTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  Future<String> _queryIndexStatus({bool fresh = false}) {
    final pending = _indexStatusRequest;
    if (!fresh && pending != null) return pending;
    late final Future<String> request;
    request = () async {
      final response = await ApiService().post(
        {'action': 'image_index_status'},
        useCache: false,
      );
      final status = response['status'];
      if (response['success'] != true ||
          status is! String ||
          !{
            'idle',
            'pending',
            'running',
            'continuing',
            'completed',
            'completed_with_errors',
            'failed',
            'cancelled',
          }.contains(status)) {
        throw const FormatException('استجابة حالة فهرس الصور غير صالحة.');
      }
      if (mounted) {
        setState(() {
          _indexStatus = status;
          _indexBuilding = _activeIndexStatuses.contains(status);
          _indexStatusError = null;
        });
      }
      return status;
    }();
    _indexStatusRequest = request;
    return request.whenComplete(() {
      if (identical(_indexStatusRequest, request)) {
        _indexStatusRequest = null;
      }
    });
  }

  Future<void> _refreshIndexStatus() async {
    if (!mounted || _busy) return;
    try {
      await _queryIndexStatus();
    } catch (error, stack) {
      debugPrint('Image index status check failed: $error\n$stack');
      if (mounted) {
        setState(() => _indexStatusError =
            'تعذر التحقق من حالة فهرس الصور. لن يبدأ الفحص قبل التحقق.');
      }
    }
  }

  Future<void> _runScan(Future<void> Function() run) async {
    if (_busy || _scan.isRunning) return;
    setState(() => _busy = true);
    try {
      final status = await _queryIndexStatus(fresh: true);
      if (_activeIndexStatuses.contains(status)) {
        if (mounted) {
          AppToast.show(
              context, 'فهرس الصور قيد البناء؛ لا يمكن بدء الفحص الآن',
              isError: true);
        }
        return;
      }
      await run();
    } catch (error, stack) {
      debugPrint('Image scan start check failed: $error\n$stack');
      if (mounted) {
        setState(() => _indexStatusError =
            'تعذر التحقق من حالة فهرس الصور. لن يبدأ الفحص قبل التحقق.');
        AppToast.show(context, 'تعذر التحقق من جاهزية فهرس الصور',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _rebuild() async {
    if (_busy) return;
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
      final status = await _queryIndexStatus(fresh: true);
      if (_activeIndexStatuses.contains(status)) {
        if (mounted) {
          AppToast.show(context, 'فهرس الصور قيد البناء بالفعل');
        }
        return;
      }
      final response = await ApiService().post(
        {'action': 'image_index_restart', 'confirmed': true},
        useCache: false,
      );
      final newStatus = response['status'];
      if (response['success'] != true ||
          newStatus is! String ||
          !_activeIndexStatuses.contains(newStatus)) {
        throw const FormatException('تعذر تأكيد بدء إعادة بناء فهرس الصور.');
      }
      if (mounted) {
        setState(() {
          _indexStatus = newStatus;
          _indexBuilding = true;
          _indexStatusError = null;
        });
      }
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
    if (_busy) return;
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

  /// تصدير CSV من النتيجة المكتملة المحفوظة محلياً (لا طلبات إضافية للخادم)
  Future<void> _exportCsv() async {
    if (_busy) return;
    final missing = _scan.lastComplete?.missing ?? const <ImageMissingItem>[];
    if (missing.isEmpty) {
      AppToast.show(context, 'لا توجد مواد بلا صور لتصديرها');
      return;
    }
    final box = context.findRenderObject() as RenderBox?;
    final origin =
        box != null ? box.localToGlobal(Offset.zero) & box.size : null;
    setState(() => _busy = true);
    try {
      final rows = missing
          .map((item) => [
                item.code,
                item.name,
                item.group,
                item.subGroup,
                item.origin,
                item.oem,
                item.unit,
                item.requestedName,
                item.reason,
                item.suggestions.join('، '),
              ])
          .toList(growable: false);
      final stamp = DateFormat('yyyy-MM-dd_HHmm').format(DateTime.now());
      await shareCsvFile(
        buildCsv(
          const [
            'رمز المادة',
            'اسم المادة',
            'المجموعة',
            'المجموعة الفرعية',
            'المنشأ',
            'OEM',
            'الوحدة',
            'الاسم المطلوب',
            'السبب',
            'أسماء مقترحة',
          ],
          rows,
          textColumns: const {0, 5},
        ),
        fileName: 'image_missing_$stamp.csv',
        origin: origin,
      );
    } catch (error, stack) {
      debugPrint('Image missing CSV export failed: $error\n$stack');
      if (mounted) {
        AppToast.show(context, 'تعذر تصدير الملف، يرجى المحاولة مرة أخرى',
            isError: true);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  bool _matchesQuery(ImageMissingItem item, String query) =>
      item.name.toLowerCase().contains(query) ||
      item.code.toLowerCase().contains(query) ||
      item.requestedName.toLowerCase().contains(query);

  String _durationLabel(Duration duration) {
    final seconds = duration.inSeconds;
    if (seconds < 60) return '$seconds ث';
    final minutes = seconds ~/ 60;
    return '$minutes د ${seconds % 60} ث';
  }

  Future<void> _cancelScan() async {
    if (_busy) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('إلغاء الفحص؟'),
        content: const Text(
            'سيُحذف التقدم الجزئي فقط، وستبقى آخر نتيجة مكتملة محفوظة.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('رجوع'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('إلغاء الفحص'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      setState(() => _busy = true);
      try {
        await _scan.cancelScan();
      } finally {
        if (mounted) setState(() => _busy = false);
      }
    }
  }

  Widget _buildStatusCard(ImageScanProvider scan, ThemeData theme) {
    final partial = scan.partial;
    final last = scan.lastComplete;
    final expected = scan.expectedTotal;
    final String title;
    if (scan.isRunning) {
      title = scan.isStopping ? 'جارٍ إيقاف الفحص…' : 'جارٍ فحص الصور…';
    } else if (scan.sourceChanged) {
      title = 'تغيّرت بيانات المنتجات أو فهرس الصور';
    } else if (scan.canResume) {
      title = partial?.status == 'failed'
          ? 'توقف الفحص بسبب خطأ عند ${formatGroupedNumber(partial?.total ?? 0)} مادة'
          : 'الفحص متوقف عند ${formatGroupedNumber(partial?.total ?? 0)} مادة';
    } else if (last != null) {
      title = 'نتيجة آخر فحص مكتمل';
    } else {
      title = 'لم يُجرَ فحص بعد';
    }
    double? progress;
    if (scan.isRunning && expected != null && expected > 0) {
      final processed = partial?.total ?? 0;
      progress = (processed / expected).clamp(0.0, 1.0).toDouble();
    }
    final processed = partial?.total ?? 0;
    final estimatedRemaining =
        expected != null && processed > 0 && processed < expected
            ? Duration(
                milliseconds: (scan.elapsed.inMilliseconds *
                        (expected - processed) /
                        processed)
                    .round(),
              )
            : null;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.bold)),
            if (last != null) ...[
              const SizedBox(height: 4),
              Text(
                'تاريخ آخر فحص مكتمل: ${DateFormat('yyyy-MM-dd HH:mm').format(last.scannedAt)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (scan.isRunning) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: progress),
              const SizedBox(height: 6),
              Text(
                progress == null
                    ? 'جارٍ تجهيز الصفحة الأولى…'
                    : 'تمت معالجة ${formatGroupedNumber(partial?.total ?? 0)} من ${formatGroupedNumber(expected ?? 0)} مادة',
                style: theme.textTheme.bodySmall,
              ),
              const SizedBox(height: 4),
              Text(
                'الزمن المنقضي: ${_durationLabel(scan.elapsed)}'
                '${estimatedRemaining == null ? '' : ' • المتبقي تقريباً: ${_durationLabel(estimatedRemaining)}'}',
                style: theme.textTheme.bodySmall,
              ),
            ],
            if (partial != null && !scan.isRunning) ...[
              const SizedBox(height: 6),
              Text(
                'آخر مادة: ${partial.lastProcessedCode.isEmpty ? '—' : partial.lastProcessedCode}'
                ' • آخر تحديث: ${DateFormat('yyyy-MM-dd HH:mm').format(partial.updatedAt)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildActions(
      ImageScanProvider scan, bool busy, ImageScanSnapshot? result) {
    final canExport = result != null && result.missing.isNotEmpty && !busy;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        FilledButton.icon(
          onPressed:
              busy || scan.isRunning || scan.sourceChanged || _indexBuilding
                  ? null
                  : () => _runScan(scan.startNewScan),
          icon: scan.isRunning
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2))
              : const Icon(Icons.image_search),
          label: Text(
            scan.isRunning
                ? 'جارٍ الفحص…'
                : scan.canResume
                    ? 'بدء فحص جديد'
                    : 'فحص الصور',
          ),
        ),
        if (scan.isRunning)
          OutlinedButton.icon(
            onPressed: scan.isStopping ? null : scan.requestStop,
            icon: const Icon(Icons.stop),
            label: Text(scan.isStopping ? 'جارٍ الإيقاف…' : 'إيقاف'),
          ),
        if (scan.canResume && !scan.sourceChanged)
          OutlinedButton.icon(
            onPressed: busy || _indexBuilding
                ? null
                : () => _runScan(() => scan.start(resume: true)),
            icon: const Icon(Icons.play_arrow),
            label: const Text('متابعة الفحص السابق'),
          ),
        if (scan.sourceChanged) ...[
          FilledButton.icon(
            onPressed: busy || scan.isRunning || _indexBuilding
                ? null
                : () => _runScan(scan.continueIncludingChanges),
            icon: const Icon(Icons.sync),
            label: const Text('متابعة ومطابقة التغييرات'),
          ),
          OutlinedButton.icon(
            onPressed: busy || scan.isRunning || _indexBuilding
                ? null
                : () => _runScan(scan.startNewScan),
            icon: const Icon(Icons.restart_alt),
            label: const Text('بدء فحص جديد'),
          ),
        ],
        if (scan.canResume)
          OutlinedButton.icon(
            onPressed: busy ? null : _cancelScan,
            icon: const Icon(Icons.delete_outline),
            label: const Text('إلغاء الفحص'),
          ),
        OutlinedButton.icon(
          onPressed: canExport ? _exportCsv : null,
          icon: const Icon(Icons.table_chart_outlined),
          label: const Text('تصدير نتيجة الفحص كاملة'),
        ),
        OutlinedButton(
            onPressed: busy || _indexBuilding ? null : _rebuild,
            child: const Text('إعادة بناء فهرس الصور')),
        OutlinedButton(
            onPressed: _busy ? null : _clearCache,
            child: const Text('مسح كاش الصور')),
      ],
    );
  }

  Widget _buildStats(ImageScanSnapshot result, ThemeData theme) {
    final errorColor = theme.colorScheme.error;
    final okColor = Colors.green.shade700;
    return Row(
      children: [
        Expanded(
          child: _statCard('إجمالي المواد', formatGroupedNumber(result.total),
              Icons.inventory_2_outlined, theme.colorScheme.primary, theme),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _statCard('لها صور', formatGroupedNumber(result.withImage),
              Icons.photo_library_outlined, okColor, theme),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _statCard(
              'بلا صور',
              formatGroupedNumber(result.missing.length),
              Icons.image_not_supported_outlined,
              errorColor,
              theme),
        ),
      ],
    );
  }

  Widget _statCard(
      String label, String value, IconData icon, Color color, ThemeData theme) {
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Column(
          children: [
            Icon(icon, color: color),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.bold, color: color),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  Widget _notice(String text,
      {required bool isError, required ThemeData theme}) {
    final color = isError ? theme.colorScheme.error : Colors.orange.shade700;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          Icon(isError ? Icons.error_outline : Icons.info_outline,
              color: color),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: TextStyle(color: color))),
        ],
      ),
    );
  }

  Widget _emptyText(String text, ThemeData theme) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(text,
            textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
      );

  Widget _buildMissingTile(ImageMissingItem item, ThemeData theme) {
    final title = item.name.isEmpty ? item.requestedName : item.name;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: theme.colorScheme.error.withValues(alpha: 0.12),
          child: Icon(Icons.image_not_supported_outlined,
              color: theme.colorScheme.error),
        ),
        title: Text(title.isEmpty ? '—' : title,
            maxLines: 2, overflow: TextOverflow.ellipsis),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Directionality(
              textDirection: TextDirection.ltr,
              child: Text(item.code.isEmpty ? '—' : item.code,
                  style: theme.textTheme.bodySmall),
            ),
            if (item.reason.isNotEmpty)
              Text(item.reason,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodySmall),
          ],
        ),
        onTap: () => _showDetails(item),
      ),
    );
  }

  void _showDetails(ImageMissingItem item) {
    showDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(item.name.isEmpty ? item.requestedName : item.name),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _detailRow('رمز المادة', item.code),
              _detailRow('المجموعة', item.group),
              _detailRow('المجموعة الفرعية', item.subGroup),
              _detailRow('المنشأ', item.origin),
              _detailRow('OEM', item.oem),
              _detailRow('الوحدة', item.unit),
              _detailRow('الاسم المطلوب', item.requestedName),
              _detailRow('السبب', item.reason),
              _detailRow('أسماء مقترحة', item.suggestions.join('، ')),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('إغلاق')),
        ],
      ),
    );
  }

  Widget _detailRow(String label, String value) {
    if (value.trim().isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: Theme.of(context).textTheme.labelSmall),
          Text(value),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scan = context.watch<ImageScanProvider>();
    final theme = Theme.of(context);
    final result = scan.lastComplete;
    final missing = result?.missing ?? const <ImageMissingItem>[];
    final query = _query.trim().toLowerCase();
    final filtered = query.isEmpty
        ? missing
        : missing
            .where((item) => _matchesQuery(item, query))
            .toList(growable: false);
    final busy = _busy || scan.isRunning;
    final hasList = result != null && missing.isNotEmpty;
    final countLabel = query.isEmpty
        ? formatGroupedNumber(missing.length)
        : '${formatGroupedNumber(filtered.length)} من أصل ${formatGroupedNumber(missing.length)}';

    final children = <Widget>[
      _buildStatusCard(scan, theme),
      const SizedBox(height: 12),
      if (_indexBuilding)
        _notice(
          'فهرس الصور قيد البناء (${_indexStatus ?? 'غير معروف'}). لن يبدأ الفحص حتى اكتمال العملية.',
          isError: false,
          theme: theme,
        ),
      if (_indexStatusError != null)
        _notice(_indexStatusError!, isError: true, theme: theme),
      _buildActions(scan, busy, result),
      const SizedBox(height: 12),
      if (scan.lastError != null)
        _notice(scan.lastError!, isError: true, theme: theme),
      if (scan.sourceChanged && scan.lastError == null)
        _notice(
          'اختلفت المنتجات أو فهرس الصور عن وقت آخر دفعة. المتابعة ستعيد مطابقة الكتالوج الحالي بالكامل مع إبقاء النتيجة المكتملة السابقة حتى النجاح.',
          isError: false,
          theme: theme,
        ),
      if (scan.partial?.status == 'failed' && scan.lastError == null)
        _notice(
          'توقف الفحص بسبب خطأ مؤقت. التقدم محفوظ ويمكن استئنافه من آخر دفعة.',
          isError: true,
          theme: theme,
        ),
      if (result != null && scan.isStale && !scan.isRunning)
        _notice('النتيجة المحفوظة أقدم من 24 ساعة، يُنصح بإعادة الفحص.',
            isError: false, theme: theme),
      if (result != null) ...[
        _buildStats(result, theme),
        const SizedBox(height: 12),
      ],
      if (result == null && !scan.isRunning && scan.partial == null)
        _emptyText(
            'لا توجد نتيجة محفوظة بعد. اضغط «فحص الصور» لبدء الفحص.', theme),
      if (result != null && missing.isEmpty)
        _emptyText('جميع المواد لها صور ✓', theme),
      if (hasList) ...[
        _notice(
          'التصدير يشمل جميع المواد بلا صور في آخر فحص مكتمل، ولا يتأثر ببحث هذه القائمة.',
          isError: false,
          theme: theme,
        ),
        TextField(
          controller: _searchController,
          onChanged: (value) => setState(() => _query = value),
          decoration: InputDecoration(
            hintText: 'ابحث بالاسم أو الرمز',
            prefixIcon: const Icon(Icons.search),
            isDense: true,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
            suffixIcon: _query.isEmpty
                ? null
                : IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _searchController.clear();
                      setState(() => _query = '');
                    },
                  ),
          ),
        ),
        const SizedBox(height: 12),
        Text('المواد بلا صور ($countLabel)', style: theme.textTheme.titleSmall),
        const SizedBox(height: 8),
      ],
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('فحص الصور')),
      body: !scan.isLoaded
          ? const Center(child: CircularProgressIndicator())
          : CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate(children),
                  ),
                ),
                if (hasList)
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    sliver: filtered.isEmpty
                        ? SliverToBoxAdapter(
                            child:
                                _emptyText('لا توجد نتائج مطابقة للبحث', theme))
                        : SliverList(
                            delegate: SliverChildBuilderDelegate(
                              (context, index) =>
                                  _buildMissingTile(filtered[index], theme),
                              childCount: filtered.length,
                            ),
                          ),
                  ),
              ],
            ),
    );
  }
}
