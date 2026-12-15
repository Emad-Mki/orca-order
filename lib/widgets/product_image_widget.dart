import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../services/product_image_cache.dart';
import '../services/image_load_queue.dart';
import '../theme/app_theme.dart';

final ImageLoadQueue _webImageQueue = ImageLoadQueue();

class ProductImageWidget extends StatefulWidget {
  final String? imageUrl;
  final Uint8List? imageBytes;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final IconData placeholderIcon;
  final String? heroTag;
  final String? productName;
  final String? productCode;
  final int imageWidth;
  final VoidCallback? onTapImage;
  final VoidCallback? onShare;

  const ProductImageWidget({
    super.key,
    required this.imageUrl,
    this.imageBytes,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.borderRadius,
    this.placeholderIcon = Icons.inventory_2_outlined,
    this.heroTag,
    this.productName,
    this.productCode,
    this.imageWidth = 300,
    this.onTapImage,
    this.onShare,
  });

  static List<String> imageCandidates(String? source, int width) {
    final url = source?.trim() ?? '';
    if (url.isEmpty) return [];
    final uri = Uri.tryParse(url);
    if (uri == null || uri.host != 'drive.google.com') return [url];
    final id = uri.queryParameters['id'];
    if (id == null || id.isEmpty) return [url];
    final version = uri.queryParameters['v'];
    final common = <String, String>{
      'id': id,
      if (version != null) 'v': version
    };
    final thumbnail = Uri.https(
            'drive.google.com', '/thumbnail', {...common, 'sz': 'w$width'})
        .toString();
    final direct =
        Uri.https('drive.google.com', '/uc', {...common, 'export': 'view'})
            .toString();
    return [thumbnail, direct];
  }

  @override
  State<ProductImageWidget> createState() => _ProductImageWidgetState();
}

class _ProductImageWidgetState extends State<ProductImageWidget> {
  Timer? _retryTimer;
  int _retries = 0;
  int _candidate = 0;
  bool _failed = false;
  bool _exhausted = false;
  bool _webReady = false;
  ImageLoadTicket? _webTicket;

  @override
  void initState() {
    super.initState();
    _queueWebLoad();
  }

  void _queueWebLoad() {
    if (!kIsWeb || (widget.imageUrl?.trim().isEmpty ?? true)) return;
    _webTicket = _webImageQueue.enqueue(() {
      if (mounted) setState(() => _webReady = true);
    });
  }

  void _finishWebLoad() {
    _webTicket?.finish();
    _webTicket = null;
  }

  @override
  void didUpdateWidget(ProductImageWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.imageUrl != widget.imageUrl ||
        oldWidget.imageWidth != widget.imageWidth) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _retries = 0;
      _candidate = 0;
      _failed = false;
      _exhausted = false;
      _finishWebLoad();
      _webReady = false;
      _queueWebLoad();
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    _finishWebLoad();
    super.dispose();
  }

  void _scheduleRetry(List<String> candidates, String failedUrl) {
    if (_retryTimer != null || _exhausted) return;
    if (kIsWeb) _finishWebLoad();
    if (!kIsWeb) {
      unawaited(
          ProductImageCacheManager.instance.removeFile(failedUrl).catchError(
        (Object error, StackTrace stack) {
          debugPrint('Failed to remove invalid image cache entry: $error');
        },
      ));
    }
    final nextCandidate = _candidate + 1 < candidates.length;
    if (!nextCandidate && _retries >= 2) {
      _exhausted = true;
      return;
    }
    final nextRetry = nextCandidate ? _retries : _retries + 1;
    _retryTimer = Timer(Duration(milliseconds: 600 * (nextRetry + 1)), () {
      _retryTimer = null;
      if (mounted) {
        setState(() {
          _candidate = nextCandidate ? _candidate + 1 : 0;
          _retries = nextRetry;
          _failed = false;
          if (kIsWeb) {
            _webReady = false;
            _queueWebLoad();
          }
        });
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final candidates =
        ProductImageWidget.imageCandidates(widget.imageUrl, widget.imageWidth);
    final url = candidates.isEmpty ? '' : candidates[_candidate];
    final ratio = MediaQuery.devicePixelRatioOf(context);
    int? cacheDimension(double? dimension) {
      if (dimension == null || !dimension.isFinite || dimension <= 0) {
        return null;
      }
      return (dimension * ratio).clamp(1.0, 1200.0).ceil();
    }

    final cacheWidth = cacheDimension(widget.width) ?? widget.imageWidth;
    final cacheHeight = cacheDimension(widget.height);
    Widget image;
    if (widget.imageBytes != null) {
      image = Image.memory(
        widget.imageBytes!,
        width: widget.width,
        height: widget.height,
        cacheWidth: cacheWidth.clamp(1, 1200),
        cacheHeight: cacheHeight?.clamp(1, 1200),
        fit: widget.fit,
        errorBuilder: (context, error, stackTrace) =>
            _placeholder(context, isError: true),
      );
    } else if (url.isEmpty) {
      image = _placeholder(context);
    } else if (kIsWeb && !_webReady) {
      image = _placeholder(context, loading: true);
    } else if (kIsWeb) {
      image = Image.network(
        url,
        key: ValueKey('$url:$_retries'),
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        webHtmlElementStrategy: WebHtmlElementStrategy.fallback,
        frameBuilder: (context, child, frame, synchronous) {
          if (frame != null || synchronous) _finishWebLoad();
          return child;
        },
        loadingBuilder: (context, child, progress) =>
            progress == null ? child : _placeholder(context, loading: true),
        errorBuilder: (context, error, stackTrace) {
          _failed = true;
          _scheduleRetry(candidates, url);
          return _placeholder(context, isError: true);
        },
      );
    } else {
      image = CachedNetworkImage(
        key: ValueKey('$url:$_retries'),
        imageUrl: url,
        cacheManager: ProductImageCacheManager.instance,
        width: widget.width,
        height: widget.height,
        memCacheWidth: cacheWidth.clamp(1, 1200),
        memCacheHeight: cacheHeight?.clamp(1, 1200),
        fadeInDuration: const Duration(milliseconds: 180),
        fit: widget.fit,
        placeholder: (context, url) => _placeholder(context, loading: true),
        errorWidget: (context, url, error) {
          _failed = true;
          _scheduleRetry(candidates, url);
          return _placeholder(context, isError: true);
        },
      );
    }

    image = Center(child: image);
    if (widget.heroTag != null) {
      image = Hero(tag: widget.heroTag!, child: image);
    }
    if (widget.borderRadius != null) {
      image = ClipRRect(borderRadius: widget.borderRadius!, child: image);
    }

    final theme = Theme.of(context);
    final hasImage = url.isNotEmpty || widget.imageBytes != null;
    Widget result = ColoredBox(
      color: AppTheme.imageSurface(theme.brightness),
      child: image,
    );
    if (widget.onTapImage != null && hasImage) {
      result = GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTapImage,
        child: result,
      );
    }
    return Semantics(
      image: true,
      label: [
        'صورة المنتج',
        if (widget.productName?.trim().isNotEmpty == true)
          widget.productName!.trim(),
        if (widget.productCode?.trim().isNotEmpty == true)
          'رمز ${widget.productCode!.trim()}',
      ].join('، '),
      child: result,
    );
  }

  Widget _placeholder(BuildContext context,
      {bool loading = false, bool isError = false}) {
    final colors = Theme.of(context).colorScheme;
    final initial = widget.productName?.trim() ?? '';
    final content = Container(
      width: widget.width,
      height: widget.height,
      alignment: Alignment.center,
      color: AppTheme.imageSurface(Theme.of(context).brightness),
      child: loading
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                    isError || _failed
                        ? Icons.broken_image_outlined
                        : widget.placeholderIcon,
                    color: colors.onSurfaceVariant.withValues(alpha: 0.5),
                    size: widget.width != null && widget.width! < 50 ? 20 : 32),
                if (initial.isNotEmpty &&
                    (widget.width == null || widget.width! >= 50) &&
                    (widget.height == null || widget.height! >= 60))
                  Text(initial.characters.first,
                      style: TextStyle(color: colors.onSurfaceVariant)),
              ],
            ),
    );
    return loading
        ? Shimmer.fromColors(
            baseColor: colors.surfaceContainerHighest,
            highlightColor: colors.surface,
            child: content,
          )
        : content;
  }
}

void showProductImageViewer(
  BuildContext context, {
  required String? imageUrl,
  Uint8List? imageBytes,
  required String productName,
  String productCode = '',
  String? heroTag,
  VoidCallback? onShare,
}) {
  if (imageUrl?.trim().isNotEmpty != true && imageBytes == null) return;
  Navigator.of(context).push<void>(
    PageRouteBuilder<void>(
      opaque: false,
      transitionDuration: const Duration(milliseconds: 280),
      reverseTransitionDuration: const Duration(milliseconds: 220),
      pageBuilder: (context, animation, secondaryAnimation) =>
          _ProductImageViewer(
        imageUrl: imageUrl,
        imageBytes: imageBytes,
        productName: productName,
        productCode: productCode,
        heroTag: heroTag,
        onShare: onShare,
      ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class _ProductImageViewer extends StatefulWidget {
  const _ProductImageViewer({
    required this.imageUrl,
    required this.imageBytes,
    required this.productName,
    required this.productCode,
    required this.heroTag,
    required this.onShare,
  });

  final String? imageUrl;
  final Uint8List? imageBytes;
  final String productName;
  final String productCode;
  final String? heroTag;
  final VoidCallback? onShare;

  @override
  State<_ProductImageViewer> createState() => _ProductImageViewerState();
}

class _ProductImageViewerState extends State<_ProductImageViewer> {
  double _dragOffset = 0;

  void _closeIfDragged(DragEndDetails details) {
    if (_dragOffset > 100 && mounted) {
      Navigator.of(context).maybePop();
      return;
    }
    setState(() => _dragOffset = 0);
  }

  @override
  Widget build(BuildContext context) {
    final tag = widget.heroTag ??
        'product_image_preview_${widget.imageUrl.hashCode}_${widget.imageBytes.hashCode}';
    return Scaffold(
      backgroundColor: Colors.black.withValues(
        alpha: (1 - (_dragOffset / 500).clamp(0, 0.65)).toDouble(),
      ),
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        foregroundColor: Colors.white,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.productName.isNotEmpty)
              Text(
                widget.productName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            if (widget.productCode.isNotEmpty)
              Text(
                widget.productCode,
                textDirection: TextDirection.ltr,
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Colors.white70,
                    ),
              ),
          ],
        ),
        actions: [
          if (widget.onShare != null)
            IconButton(
              tooltip: 'مشاركة الصورة',
              onPressed: widget.onShare,
              icon: const Icon(Icons.share_outlined),
            ),
          IconButton(
            tooltip: 'إغلاق',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close),
          ),
        ],
      ),
      body: GestureDetector(
        onVerticalDragUpdate: (details) {
          if (details.delta.dy > 0) {
            setState(() => _dragOffset += details.delta.dy);
          }
        },
        onVerticalDragEnd: _closeIfDragged,
        child: Transform.translate(
          offset: Offset(0, _dragOffset),
          child: Center(
            child: InteractiveViewer(
              minScale: 0.8,
              maxScale: 5,
              boundaryMargin: const EdgeInsets.all(48),
              child: SizedBox.expand(
                child: ProductImageWidget(
                  imageUrl: widget.imageUrl,
                  imageBytes: widget.imageBytes,
                  productName: widget.productName,
                  productCode: widget.productCode,
                  imageWidth: 1800,
                  fit: BoxFit.contain,
                  heroTag: tag,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
