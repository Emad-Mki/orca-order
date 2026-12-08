import 'dart:async';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shimmer/shimmer.dart';

import '../services/product_image_cache.dart';
import '../services/image_load_queue.dart';

final ImageLoadQueue _webImageQueue = ImageLoadQueue();

class ProductImageWidget extends StatefulWidget {
  final String? imageUrl;
  final double? width;
  final double? height;
  final BoxFit fit;
  final BorderRadius? borderRadius;
  final IconData placeholderIcon;
  final String? heroTag;
  final String? productName;
  final int imageWidth;

  const ProductImageWidget({
    super.key,
    required this.imageUrl,
    this.width,
    this.height,
    this.fit = BoxFit.contain,
    this.borderRadius,
    this.placeholderIcon = Icons.inventory_2_outlined,
    this.heroTag,
    this.productName,
    this.imageWidth = 300,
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
    if (url.isEmpty) {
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

    if (widget.heroTag != null) {
      image = Hero(tag: widget.heroTag!, child: image);
    }
    if (widget.borderRadius != null) {
      image = ClipRRect(borderRadius: widget.borderRadius!, child: image);
    }
    return image;
  }

  Widget _placeholder(BuildContext context,
      {bool loading = false, bool isError = false}) {
    final colors = Theme.of(context).colorScheme;
    final initial = widget.productName?.trim() ?? '';
    final content = Container(
      width: widget.width,
      height: widget.height,
      alignment: Alignment.center,
      color: colors.surfaceContainerHighest.withValues(alpha: 0.5),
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
