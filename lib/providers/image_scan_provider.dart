import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../services/api_service.dart';
import '../services/deep_link_service.dart';
import '../utils/app_toast.dart';

typedef ImageScanPageLoader = Future<Map<String, dynamic>> Function(
  int offset,
  int limit,
);

/// مادة بلا صورة حسب نتيجة فحص الصور
class ImageMissingItem {
  const ImageMissingItem({
    required this.code,
    required this.name,
    required this.group,
    required this.subGroup,
    required this.origin,
    required this.oem,
    required this.unit,
    required this.requestedName,
    required this.reason,
    required this.suggestions,
  });

  final String code;
  final String name;
  final String group;
  final String subGroup;
  final String origin;
  final String oem;
  final String unit;
  final String requestedName;
  final String reason;
  final List<String> suggestions;

  factory ImageMissingItem.fromJson(Map<dynamic, dynamic> raw) {
    String text(String key) => raw[key]?.toString() ?? '';
    return ImageMissingItem(
      code: text('code'),
      name: text('name'),
      group: text('group'),
      subGroup: text('sub_group'),
      origin: text('origin'),
      oem: text('oem'),
      unit: text('unit'),
      requestedName: text('requested_name'),
      reason: text('reason'),
      suggestions: ((raw['suggestions'] as List?) ?? const [])
          .map((value) => value.toString())
          .toList(growable: false),
    );
  }

  Map<String, dynamic> toJson() => {
        'code': code,
        'name': name,
        'group': group,
        'sub_group': subGroup,
        'origin': origin,
        'oem': oem,
        'unit': unit,
        'requested_name': requestedName,
        'reason': reason,
        'suggestions': suggestions,
      };
}

/// لقطة فحص: كاملة (nextOffset == null) أو جزئية قابلة للاستئناف
class ImageScanSnapshot {
  const ImageScanSnapshot({
    required this.scannedAt,
    required this.withImage,
    required this.missing,
    required this.nextOffset,
    required this.expectedTotal,
    required this.scanId,
    required this.status,
    required this.startedAt,
    required this.updatedAt,
    required this.lastProcessedCode,
    required this.catalogSignature,
    required this.imageIndexSignature,
    required this.lastBatchMilliseconds,
  });

  final DateTime scannedAt;

  /// عدد المواد التي لها صورة فعلاً (ملف متاح برابط عام)
  final int withImage;

  /// المواد بلا صورة
  final List<ImageMissingItem> missing;

  /// الإزاحة التالية للاستئناف، وتكون null عند اكتمال الفحص
  final int? nextOffset;

  /// إجمالي المواد كما أعلنه الخادم في آخر صفحة
  final int? expectedTotal;
  final String scanId;
  final String status;
  final DateTime startedAt;
  final DateTime updatedAt;
  final String lastProcessedCode;
  final String catalogSignature;
  final String imageIndexSignature;
  final int lastBatchMilliseconds;

  /// الإجمالي يُحسب من نتيجة الفحص نفسها: لها صورة + بلا صورة
  int get total => withImage + missing.length;

  bool get isComplete => nextOffset == null;

  Map<String, dynamic> toJson() => {
        'scanned_at': scannedAt.toUtc().toIso8601String(),
        'with_image': withImage,
        'missing': missing.map((item) => item.toJson()).toList(),
        'next_offset': nextOffset,
        'expected_total': expectedTotal,
        'scan_id': scanId,
        'status': status,
        'started_at': startedAt.toUtc().toIso8601String(),
        'updated_at': updatedAt.toUtc().toIso8601String(),
        'last_processed_code': lastProcessedCode,
        'catalog_signature': catalogSignature,
        'image_index_signature': imageIndexSignature,
        'last_batch_milliseconds': lastBatchMilliseconds,
      };

  static ImageScanSnapshot? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final scannedAt = DateTime.tryParse(raw['scanned_at']?.toString() ?? '');
    if (scannedAt == null) return null;
    final startedAt =
        DateTime.tryParse(raw['started_at']?.toString() ?? '') ?? scannedAt;
    final updatedAt =
        DateTime.tryParse(raw['updated_at']?.toString() ?? '') ?? scannedAt;
    final missingRaw = (raw['missing'] as List?) ?? const [];
    return ImageScanSnapshot(
      scannedAt: scannedAt.toLocal(),
      withImage: (raw['with_image'] as num?)?.toInt() ?? 0,
      missing: missingRaw
          .whereType<Map>()
          .map(ImageMissingItem.fromJson)
          .toList(growable: false),
      nextOffset: (raw['next_offset'] as num?)?.toInt(),
      expectedTotal: (raw['expected_total'] as num?)?.toInt(),
      scanId: raw['scan_id']?.toString() ?? '',
      status: raw['status']?.toString() ??
          ((raw['next_offset'] as num?)?.toInt() == null
              ? 'completed'
              : 'paused'),
      startedAt: startedAt.toLocal(),
      updatedAt: updatedAt.toLocal(),
      lastProcessedCode: raw['last_processed_code']?.toString() ?? '',
      catalogSignature: raw['catalog_signature']?.toString() ?? '',
      imageIndexSignature: raw['image_index_signature']?.toString() ?? '',
      lastBatchMilliseconds:
          (raw['last_batch_milliseconds'] as num?)?.toInt() ?? 0,
    );
  }
}

/// مزود فحص الصور على مستوى التطبيق.
/// يعمل بعد مغادرة الصفحة، ويستأنف من آخر صفحة محفوظة عند إعادة تشغيل التطبيق.
class ImageScanProvider extends ChangeNotifier {
  ImageScanProvider({
    ImageScanPageLoader? pageLoader,
    Future<File> Function()? stateFileProvider,
  })  : _pageLoader = pageLoader,
        _stateFileProvider = stateFileProvider;

  static const int _pageSize = 250;
  static const int _maxAttempts = 3;
  static const Duration _staleAfter = Duration(hours: 24);
  static const String _fileName = 'image_scan_state.json';
  static const int _schemaVersion = 2;

  final ImageScanPageLoader? _pageLoader;
  final Future<File> Function()? _stateFileProvider;
  bool _running = false;
  bool _stopRequested = false;
  bool _screenVisible = false;
  bool _disposed = false;
  bool _loaded = false;
  int _generation = 0;
  Future<void>? _loadFuture;
  Future<void> _writeChain = Future<void>.value();
  String? _persistenceError;

  ImageScanSnapshot? _lastComplete;
  ImageScanSnapshot? _partial;
  String? _lastError;
  bool _sourceChanged = false;

  bool get isRunning => _running;
  bool get isStopping => _running && _stopRequested;
  bool get isLoaded => _loaded;

  /// آخر نتيجة مكتملة فقط، وهي التي تُعرض للمستخدم
  ImageScanSnapshot? get lastComplete => _lastComplete;

  /// تقدم الفحص الجاري أو المتوقف، ولا يُعرض كنتيجة نهائية
  ImageScanSnapshot? get partial => _partial;

  /// إجمالي المواد المتوقع للتقدم
  int? get expectedTotal =>
      _partial?.expectedTotal ?? _lastComplete?.expectedTotal;

  /// هل يوجد فحص متوقف يمكن استئنافه
  bool get canResume =>
      !_running && _partial != null && _partial!.nextOffset != null;

  String? get lastError => _lastError;
  bool get sourceChanged => _sourceChanged;

  Duration get elapsed {
    final current = _partial;
    if (current == null) return Duration.zero;
    return DateTime.now().difference(current.startedAt);
  }

  bool get isStale {
    final last = _lastComplete;
    if (last == null) return false;
    return DateTime.now().difference(last.scannedAt) > _staleAfter;
  }

  /// يُستدعى من الصفحة عند الظهور والاختفاء لتحديد إشعار الاكتمال
  void setScreenVisible(bool visible) {
    _screenVisible = visible;
  }

  /// تحميل النتيجة المحفوظة محلياً مرة واحدة
  Future<void> ensureLoaded() => _loadFuture ??= _load();

  Future<void> _load() async {
    final generation = _generation;
    try {
      final file = await _stateFile();
      if (!await file.exists()) return;
      final decoded = jsonDecode(await file.readAsString());
      if (generation != _generation) return;
      if (decoded is Map &&
          (decoded['schema_version'] == 1 ||
              decoded['schema_version'] == _schemaVersion)) {
        _lastComplete = ImageScanSnapshot.fromJson(decoded['last_complete']);
        _partial = ImageScanSnapshot.fromJson(decoded['partial']);
        _sourceChanged = decoded['source_changed'] == true;
        if (_partial != null &&
            (_partial!.nextOffset ?? 0) > 0 &&
            (_partial!.catalogSignature.isEmpty ||
                _partial!.imageIndexSignature.isEmpty)) {
          _sourceChanged = true;
          _lastError =
              'الفحص المحفوظ أقدم من التحقق من تغيّر البيانات؛ اختر مطابقة كاملة قبل المتابعة.';
        }
      } else {
        _lastError = 'تعذر التعرّف على ملف تقدم الفحص؛ لم يتم حذفه.';
      }
    } catch (error, stack) {
      debugPrint('Image scan state load failed: $error\n$stack');
      _lastError = 'تعذر قراءة تقدم فحص الصور المحفوظ.';
    } finally {
      _loaded = true;
      _notify();
    }
  }

  /// بدء الفحص. يعمل مرة واحدة فقط في كل لحظة.
  /// [resume] يستأنف من آخر صفحة محفوظة بدلاً من البدء من الصفر.
  Future<void> start({
    bool resume = false,
    bool includeChanges = false,
  }) async {
    if (_running) return;
    _running = true;
    _stopRequested = false;
    _notify();
    await ensureLoaded();
    final savedPartial = resume ? _partial : null;
    if (resume && (savedPartial == null || savedPartial.nextOffset == null)) {
      _running = false;
      _notify();
      return;
    }

    final generation = _generation;
    _lastError = null;
    _sourceChanged = false;

    var offset = 0;
    var withImage = 0;
    final missing = <ImageMissingItem>[];
    final previous = includeChanges ? _partial : null;
    var startedAt = previous?.startedAt ?? DateTime.now();
    var scanId =
        previous?.scanId.isNotEmpty == true ? previous!.scanId : _newScanId();
    var catalogSignature = '';
    var imageIndexSignature = '';

    if (resume && savedPartial != null) {
      final saved = savedPartial;
      offset = saved.nextOffset!;
      startedAt = saved.startedAt;
      withImage = saved.withImage;
      missing.addAll(saved.missing);
      scanId = saved.scanId.isEmpty ? scanId : saved.scanId;
      catalogSignature = saved.catalogSignature;
      imageIndexSignature = saved.imageIndexSignature;
      _partial = _copySnapshot(saved, status: 'running');
    } else {
      _partial = ImageScanSnapshot(
        scannedAt: startedAt,
        withImage: 0,
        missing: const [],
        nextOffset: 0,
        expectedTotal: null,
        scanId: scanId,
        status: 'running',
        startedAt: startedAt,
        updatedAt: startedAt,
        lastProcessedCode: '',
        catalogSignature: '',
        imageIndexSignature: '',
        lastBatchMilliseconds: 0,
      );
    }
    _notify();

    try {
      while (true) {
        final batchStarted = DateTime.now();
        final page = await _fetchPageWithRetry(offset);
        if (generation != _generation) return;

        final pageData = _validatePage(page, offset);
        final pageCatalogSignature = pageData.catalogSignature;
        final pageImageSignature = pageData.imageIndexSignature;
        if (offset > 0 &&
            ((catalogSignature.isNotEmpty &&
                    pageCatalogSignature != catalogSignature) ||
                (imageIndexSignature.isNotEmpty &&
                    pageImageSignature != imageIndexSignature))) {
          _sourceChanged = true;
          _lastError =
              'تغيّرت المنتجات أو صورها منذ آخر دفعة. اختر متابعة بمطابقة البيانات الحالية أو ابدأ فحصاً جديداً.';
          _partial = _copySnapshot(_partial!,
              status: 'paused', updatedAt: DateTime.now());
          await _persist(generation);
          _notify();
          return;
        }
        catalogSignature = pageCatalogSignature;
        imageIndexSignature = pageImageSignature;
        withImage += pageData.withImage;
        missing.addAll(pageData.missing);
        final expectedTotal = pageData.total;
        final nextOffset = pageData.nextOffset;
        final processed = pageData.offset;
        final pageCount = pageData.pageTotal;
        if (_partial?.expectedTotal != null &&
            _partial!.expectedTotal != expectedTotal) {
          throw const FormatException(
            'تغيّر إجمالي المواد أثناء صفحات فحص الصور.',
          );
        }
        final lastProcessedCode = pageData.lastCode.isNotEmpty
            ? pageData.lastCode
            : _partial?.lastProcessedCode ?? '';
        final batchMs = DateTime.now().difference(batchStarted).inMilliseconds;

        if (nextOffset == null) {
          final completed = ImageScanSnapshot(
            scannedAt: DateTime.now(),
            withImage: withImage,
            missing: List.unmodifiable(missing),
            nextOffset: null,
            expectedTotal: expectedTotal,
            scanId: scanId,
            status: 'completed',
            startedAt: startedAt,
            updatedAt: DateTime.now(),
            lastProcessedCode: lastProcessedCode,
            catalogSignature: catalogSignature,
            imageIndexSignature: imageIndexSignature,
            lastBatchMilliseconds: batchMs,
          );
          if (completed.total != expectedTotal ||
              processed + pageCount != expectedTotal) {
            throw FormatException(
              'نتيجة الفحص غير مكتملة: المتوقع $expectedTotal مادة، وتم احتساب ${completed.total}.',
            );
          }
          await _persistSnapshot(
            generation,
            lastComplete: completed,
            partial: null,
            sourceChanged: false,
          );
          if (generation != _generation) return;
          _lastComplete = completed;
          _partial = null;
          _sourceChanged = false;
          _persistenceError = null;
          _notifyCompletion();
          return;
        }

        if (withImage + missing.length != nextOffset) {
          throw const FormatException(
            'عدد المواد المعالجة لا يطابق إزاحة صفحة فحص الصور.',
          );
        }
        _partial = ImageScanSnapshot(
          scannedAt: startedAt,
          withImage: withImage,
          missing: List.unmodifiable(missing),
          nextOffset: nextOffset,
          expectedTotal: expectedTotal,
          scanId: scanId,
          status: _stopRequested ? 'paused' : 'running',
          startedAt: startedAt,
          updatedAt: DateTime.now(),
          lastProcessedCode: lastProcessedCode.isEmpty
              ? 'offset:${processed + pageCount}'
              : lastProcessedCode,
          catalogSignature: catalogSignature,
          imageIndexSignature: imageIndexSignature,
          lastBatchMilliseconds: batchMs,
        );
        await _persist(generation);
        _notify();

        if (_stopRequested) return;
        offset = nextOffset;
      }
    } catch (error, stack) {
      debugPrint('Image scan failed: $error\n$stack');
      if (generation == _generation) {
        _lastError = _persistenceError == null
            ? 'تعذر إكمال الفحص. يمكنك إعادة المحاولة أو متابعة آخر تقدم محفوظ.'
            : 'تعذر حفظ تقدم فحص الصور على الجهاز. تحقق من مساحة التخزين ثم أعد المحاولة.';
        if (_partial != null) {
          _partial = _copySnapshot(
            _partial!,
            status: 'failed',
            updatedAt: DateTime.now(),
          );
          try {
            await _persist(generation);
          } catch (persistError, persistStack) {
            debugPrint(
                'Image scan failure state save failed: $persistError\n$persistStack');
            _lastError =
                'تعذر حفظ تقدم الفحص على الجهاز. تحقق من مساحة التخزين.';
          }
        }
      }
    } finally {
      _running = false;
      _stopRequested = false;
      _notify();
    }
  }

  /// طلب إيقاف آمن: يتوقف الفحص بعد انتهاء الصفحة الحالية ويُحفظ التقدم
  void requestStop() {
    if (!_running) return;
    _stopRequested = true;
    _notify();
  }

  /// عند تغيّر المصدر، أعد المطابقة على الكتالوج الحالي تحت معرّف الفحص ذاته.
  Future<void> continueIncludingChanges() async {
    if (!_sourceChanged || _running) return;
    _sourceChanged = false;
    await start(includeChanges: true);
  }

  /// إلغاء الفحص الجزئي مع إبقاء آخر نتيجة مكتملة.
  Future<void> cancelScan() async {
    if (_running) return;
    _partial = null;
    _sourceChanged = false;
    _lastError = null;
    await _persist(_generation);
    _notify();
  }

  Future<void> startNewScan() => start();

  /// مسح النتيجة المحفوظة (عند تسجيل الخروج أو تبديل الحساب)
  Future<void> clearAll() async {
    _generation++;
    _stopRequested = true;
    _lastComplete = null;
    _partial = null;
    _lastError = null;
    _notify();
    final operation = _enqueueWrite(() async {
      try {
        final file = await _stateFile();
        if (await file.exists()) await file.delete();
        final temp = File('${file.path}.tmp');
        if (await temp.exists()) await temp.delete();
      } catch (error, stack) {
        debugPrint('Image scan state clear failed: $error\n$stack');
      }
    });
    await operation;
  }

  Future<Map<String, dynamic>> _fetchPageWithRetry(int offset) async {
    for (var attempt = 1;; attempt++) {
      try {
        final loader = _pageLoader;
        if (loader != null) return await loader(offset, _pageSize);
        return await ApiService().post({
          'action': 'diagnoseImages',
          'offset': offset,
          'limit': _pageSize,
        }, useCache: false);
      } catch (error) {
        final retryable = (error is ApiException &&
                (error.retryable || error.transportFailure)) ||
            error is TimeoutException;
        if (!retryable || attempt >= _maxAttempts) rethrow;
        await Future<void>.delayed(Duration(seconds: 2 * attempt));
      }
    }
  }

  Future<File> _stateFile() async {
    final stateFileProvider = _stateFileProvider;
    if (stateFileProvider != null) return stateFileProvider();
    final directory = await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}$_fileName');
  }

  /// كتابة ذرّية: ملف مؤقت ثم إعادة تسمية. الكتابات متسلسلة ولا تُنفَّذ بعد مسح الجلسة.
  Future<void> _persist(int generation) {
    return _persistSnapshot(
      generation,
      lastComplete: _lastComplete,
      partial: _partial,
      sourceChanged: _sourceChanged,
    );
  }

  Future<void> _persistSnapshot(
    int generation, {
    required ImageScanSnapshot? lastComplete,
    required ImageScanSnapshot? partial,
    required bool sourceChanged,
  }) {
    final payload = jsonEncode({
      'schema_version': _schemaVersion,
      'last_complete': lastComplete?.toJson(),
      'partial': partial?.toJson(),
      'source_changed': sourceChanged,
    });
    return _enqueueWrite(() async {
      if (generation != _generation) return;
      try {
        final file = await _stateFile();
        final temp = File('${file.path}.tmp');
        await temp.writeAsString(payload, flush: true);
        await temp.rename(file.path);
        _persistenceError = null;
      } catch (error, stack) {
        _persistenceError = error.toString();
        debugPrint('Image scan state save failed: $error\n$stack');
        rethrow;
      }
    });
  }

  Future<void> _enqueueWrite(Future<void> Function() write) {
    final operation = _writeChain.then((_) => write());
    _writeChain = operation.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    return operation;
  }

  _ValidatedImageScanPage _validatePage(
    Map<String, dynamic> page,
    int requestedOffset,
  ) {
    int requiredInt(String key) {
      final value = page[key];
      if (value is! num ||
          !value.isFinite ||
          value != value.truncateToDouble()) {
        throw FormatException(
            'استجابة فحص الصور لا تحتوي قيمة صالحة للحقل $key.');
      }
      return value.toInt();
    }

    final offset = requiredInt('offset');
    final total = requiredInt('total');
    final limit = requiredInt('limit');
    final pageTotal = requiredInt('page_total');
    final withImage = requiredInt('page_with_image');
    final withoutImage = requiredInt('page_without_image');
    final rawNextOffset = page['next_offset'];
    if (!page.containsKey('next_offset') ||
        (rawNextOffset != null &&
            (rawNextOffset is! num ||
                !rawNextOffset.isFinite ||
                rawNextOffset != rawNextOffset.truncateToDouble()))) {
      throw const FormatException(
        'استجابة فحص الصور لا تحتوي إزاحة تالية صالحة.',
      );
    }
    final nextOffset = rawNextOffset?.toInt();
    final rawMissing = page['missing'];
    if (rawMissing is! List) {
      throw const FormatException(
        'استجابة فحص الصور لا تحتوي قائمة المواد بلا صور.',
      );
    }
    final missing = <ImageMissingItem>[];
    for (final raw in rawMissing) {
      if (raw is! Map ||
          raw['code'] == null ||
          raw['code'].toString().trim().isEmpty ||
          raw['suggestions'] is! List) {
        throw const FormatException(
          'تحتوي استجابة فحص الصور على مادة بلا صور غير صالحة.',
        );
      }
      missing.add(ImageMissingItem.fromJson(raw));
    }
    final catalogSignature = page['catalog_signature'];
    final imageSignature = page['image_index_signature'];
    if (catalogSignature is! String ||
        catalogSignature.isEmpty ||
        imageSignature is! String ||
        imageSignature.isEmpty) {
      throw const FormatException(
        'بصمات مصدر فحص الصور مفقودة أو غير صالحة.',
      );
    }
    final lastCode = page['last_code'];
    if (lastCode is! String || (pageTotal > 0 && lastCode.trim().isEmpty)) {
      throw const FormatException(
        'رمز آخر مادة في صفحة الفحص مفقود أو غير صالح.',
      );
    }

    if (offset != requestedOffset ||
        total < 0 ||
        pageTotal < 0 ||
        limit != _pageSize ||
        pageTotal > limit ||
        withImage < 0 ||
        withoutImage < 0 ||
        pageTotal != withImage + withoutImage ||
        missing.length != withoutImage ||
        offset > total ||
        pageTotal > total - offset) {
      throw const FormatException(
        'أعداد صفحة فحص الصور غير متسقة مع الإزاحة أو الإجمالي.',
      );
    }
    final expectedNextOffset = offset + pageTotal;
    if (nextOffset == null) {
      if (expectedNextOffset != total) {
        throw const FormatException(
          'انتهت صفحات فحص الصور قبل معالجة إجمالي المواد.',
        );
      }
    } else if (nextOffset <= offset ||
        nextOffset != offset + limit ||
        pageTotal != limit ||
        nextOffset >= total) {
      throw const FormatException(
        'إزاحة صفحة فحص الصور لا تتقدم بصورة صحيحة.',
      );
    }

    return _ValidatedImageScanPage(
      offset: offset,
      total: total,
      pageTotal: pageTotal,
      withImage: withImage,
      missing: missing,
      nextOffset: nextOffset,
      lastCode: lastCode,
      catalogSignature: catalogSignature,
      imageIndexSignature: imageSignature,
    );
  }

  ImageScanSnapshot _copySnapshot(
    ImageScanSnapshot source, {
    String? status,
    DateTime? updatedAt,
  }) =>
      ImageScanSnapshot(
        scannedAt: source.scannedAt,
        withImage: source.withImage,
        missing: source.missing,
        nextOffset: source.nextOffset,
        expectedTotal: source.expectedTotal,
        scanId: source.scanId,
        status: status ?? source.status,
        startedAt: source.startedAt,
        updatedAt: updatedAt ?? DateTime.now(),
        lastProcessedCode: source.lastProcessedCode,
        catalogSignature: source.catalogSignature,
        imageIndexSignature: source.imageIndexSignature,
        lastBatchMilliseconds: source.lastBatchMilliseconds,
      );

  String _newScanId() =>
      '${DateTime.now().microsecondsSinceEpoch}-${DateTime.now().millisecondsSinceEpoch}';

  void _notifyCompletion() {
    _notify();
    if (_screenVisible) return;
    final context = DeepLinkService.navigatorKey.currentContext;
    final result = _lastComplete;
    if (context == null || !context.mounted || result == null) return;
    AppToast.show(
      context,
      'اكتمل فحص الصور: بلا صورة ${result.missing.length} من ${result.total}',
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopRequested = true;
    super.dispose();
  }
}

class _ValidatedImageScanPage {
  const _ValidatedImageScanPage({
    required this.offset,
    required this.total,
    required this.pageTotal,
    required this.withImage,
    required this.missing,
    required this.nextOffset,
    required this.lastCode,
    required this.catalogSignature,
    required this.imageIndexSignature,
  });

  final int offset;
  final int total;
  final int pageTotal;
  final int withImage;
  final List<ImageMissingItem> missing;
  final int? nextOffset;
  final String lastCode;
  final String catalogSignature;
  final String imageIndexSignature;
}
