import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../models/product.dart';
import 'api_service.dart';
import 'product_image_cache.dart';

class ProductShareService {
  ProductShareService({
    Future<Uint8List> Function(Uri)? download,
    Future<Uint8List> Function(Product)? downloadIndexed,
    Future<Uint8List?> Function(String)? cachedImage,
    Future<void> Function(ShareParams)? share,
    Future<Directory> Function()? temporaryDirectory,
    Duration cleanupDelay = const Duration(minutes: 15),
    Duration imagePreparationTimeout = const Duration(seconds: 25),
  })  : _download = download ?? _downloadImage,
        _downloadIndexed = downloadIndexed ?? _downloadIndexedImage,
        _cachedImage = cachedImage ?? _readCachedImage,
        _share = share ?? _shareWithPlatform,
        _temporaryDirectory = temporaryDirectory ?? getTemporaryDirectory,
        _cleanupDelay = cleanupDelay,
        _imagePreparationTimeout = imagePreparationTimeout;

  final Future<Uint8List> Function(Uri) _download;
  final Future<Uint8List> Function(Product) _downloadIndexed;
  final Future<Uint8List?> Function(String) _cachedImage;
  final Future<void> Function(ShareParams) _share;
  final Future<Directory> Function() _temporaryDirectory;
  final Duration _cleanupDelay;
  final Duration _imagePreparationTimeout;
  static const _prefix = 'orca_product_share_';
  static const _maxBytes = 10 * 1024 * 1024;
  static const _lifetime = Duration(minutes: 15);
  static final Set<String> _activeFiles = {};

  static Future<void> _shareWithPlatform(ShareParams params) async {
    await SharePlus.instance.share(params);
  }

  static Future<Uint8List> _downloadImage(Uri uri) async {
    if (uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      throw const FormatException('رابط الصورة غير صالح');
    }
    final client = http.Client();
    try {
      final response = await client
          .send(http.Request('GET', uri))
          .timeout(const Duration(seconds: 15));
      if (response.statusCode != 200 ||
          (response.headers['content-type'] ?? '')
              .toLowerCase()
              .startsWith('text/html') ||
          (response.contentLength != null &&
              response.contentLength! > _maxBytes)) {
        throw const FormatException('تعذر تحميل صورة المنتج');
      }
      final buffer = BytesBuilder(copy: false);
      var length = 0;
      await for (final chunk
          in response.stream.timeout(const Duration(seconds: 15))) {
        length += chunk.length;
        if (length > _maxBytes) {
          throw const FormatException('صورة المنتج كبيرة جدًا');
        }
        buffer.add(chunk);
      }
      return buffer.takeBytes();
    } finally {
      client.close();
    }
  }

  static Future<Uint8List> _downloadIndexedImage(Product product) async {
    final result = await ApiService().post({
      'action': 'product_share_image',
      'code': product.code,
      'image_url': product.imageUrl,
    }, useCache: false);
    final data = result['image_base64'];
    if (data is! String || data.isEmpty || data.length > 13981016) {
      throw const FormatException('صورة المنتج غير صالحة');
    }
    return compute(base64Decode, data);
  }

  static Future<Uint8List?> _readCachedImage(String url) async {
    if (kIsWeb) return null;
    final cached =
        await ProductImageCacheManager.instance.getFileFromCache(url);
    if (cached == null ||
        !cached.validTill.isAfter(DateTime.now()) ||
        await cached.file.length() > _maxBytes) {
      return null;
    }
    return cached.file.readAsBytes();
  }

  static Future<T> _withinDeadline<T>(
    Future<T> Function() operation,
    DateTime deadline,
  ) {
    final remaining = deadline.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      return Future<T>.error(TimeoutException('Image preparation timed out'));
    }
    return operation().timeout(remaining);
  }

  static List<Uri> imageUrls(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.userInfo.isNotEmpty) {
      return [];
    }
    if (uri.host == 'drive.google.com' &&
        uri.path == '/thumbnail' &&
        (uri.queryParameters['id']?.isNotEmpty ?? false)) {
      final id = uri.queryParameters['id']!;
      return [
        Uri.https('drive.google.com', '/uc', {'export': 'download', 'id': id}),
        uri.replace(queryParameters: {...uri.queryParameters, 'sz': 'w2048'}),
        uri,
      ];
    }
    return [uri];
  }

  Future<Uint8List> _watermark(Uint8List bytes) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Codec? logoCodec;
    ui.Image? image;
    ui.Image? logo;
    ui.Image? result;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width < 1 ||
          descriptor.height < 1 ||
          descriptor.width > 12000 ||
          descriptor.height > 12000 ||
          descriptor.width * descriptor.height > 40000000) {
        throw const FormatException('أبعاد الصورة غير مدعومة');
      }
      final scale = (4096 / math.max(descriptor.width, descriptor.height))
          .clamp(0.0, 1.0);
      codec = await descriptor.instantiateCodec(
        targetWidth: math.max(1, (descriptor.width * scale).round()),
      );
      image = (await codec.getNextFrame()).image;
      final logoData = await rootBundle.load('assets/images/logo.png');
      logoCodec = await ui.instantiateImageCodec(logoData.buffer.asUint8List());
      logo = (await logoCodec.getNextFrame()).image;
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImage(image, ui.Offset.zero, ui.Paint());
      final shorterSide = math.min(image.width, image.height).toDouble();
      final size = shorterSide * 1.0;
      final rect = ui.Rect.fromCenter(
        center: ui.Offset(image.width / 2, image.height / 2),
        width: size,
        height: size,
      );
      canvas.drawImageRect(
        logo,
        ui.Rect.fromLTWH(0, 0, logo.width.toDouble(), logo.height.toDouble()),
        rect,
        ui.Paint()..color = const ui.Color.fromRGBO(255, 255, 255, 0.5),
      );
      final picture = recorder.endRecording();
      try {
        result = await picture.toImage(image.width, image.height);
      } finally {
        picture.dispose();
      }
      final output = await result.toByteData(format: ui.ImageByteFormat.png);
      if (output == null) throw StateError('تعذر تجهيز الصورة للمشاركة');
      return output.buffer.asUint8List();
    } finally {
      result?.dispose();
      image?.dispose();
      logo?.dispose();
      codec?.dispose();
      logoCodec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<bool> share(Product product, {ui.Rect? origin}) async {
    final text = '${product.code.trim()} | ${product.name.trim()}';
    Uint8List? image;
    final originalUrl = product.imageUrl?.trim() ?? '';
    final parsed = Uri.tryParse(originalUrl);
    final deadline = DateTime.now().add(_imagePreparationTimeout);

    for (final cacheKey in productImageCacheLookupKeys(originalUrl)) {
      try {
        final cached =
            await _withinDeadline(() => _cachedImage(cacheKey), deadline);
        if (cached != null) {
          image = await _withinDeadline(() => _watermark(cached), deadline);
          break;
        }
      } catch (error) {
        debugPrint('Cached product image unavailable: ${error.runtimeType}');
        if (error is TimeoutException) break;
      }
    }

    if (image == null &&
        parsed?.host == 'drive.google.com' &&
        product.code.trim().isNotEmpty) {
      try {
        final downloaded =
            await _withinDeadline(() => _downloadIndexed(product), deadline);
        image = await _withinDeadline(() => _watermark(downloaded), deadline);
      } catch (error) {
        debugPrint('Indexed product image unavailable: ${error.runtimeType}');
      }
    }
    for (final url in imageUrls(product.imageUrl ?? '')) {
      if (image != null) break;
      try {
        final downloaded =
            await _withinDeadline(() => _download(url), deadline);
        image = await _withinDeadline(() => _watermark(downloaded), deadline);
      } catch (error) {
        debugPrint('Product share image unavailable: ${error.runtimeType}');
      }
    }
    if (image == null || image.isEmpty) return false;
    XFile? attachment;
    File? file;
    {
      if (kIsWeb) {
        attachment =
            XFile.fromData(image, mimeType: 'image/png', name: 'product.png');
      } else {
        try {
          final directory =
              await _withinDeadline(_temporaryDirectory, deadline);
          unawaited(_cleanOldFiles(directory).catchError((Object error) {
            debugPrint('Product share cleanup failed: ${error.runtimeType}');
          }));
          if (Platform.isAndroid) {
            unawaited(
              _cleanOldFiles(Directory(
                '${directory.path}${Platform.pathSeparator}share_plus',
              )).catchError((Object error) {
                debugPrint(
                    'Product share cleanup failed: ${error.runtimeType}');
              }),
            );
          }
          file = File(
              '${directory.path}${Platform.pathSeparator}$_prefix${DateTime.now().microsecondsSinceEpoch}.png');
          await _withinDeadline(
              () => file!.writeAsBytes(image!, flush: true), deadline);
          if (!await _withinDeadline(() => file!.exists(), deadline) ||
              await _withinDeadline(() => file!.length(), deadline) == 0) {
            throw const FileSystemException('تعذر تجهيز صورة المشاركة');
          }
        } catch (error) {
          debugPrint('Product share file unavailable: ${error.runtimeType}');
          if (file != null && await file.exists()) await file.delete();
          return false;
        }
        _activeFiles.add(file.path);
        attachment = XFile(file.path, mimeType: 'image/png');
      }
    }
    try {
      await _share(ShareParams(
        text: text,
        files: [attachment],
        sharePositionOrigin: origin,
      ));
    } finally {
      if (file != null) {
        final temporaryFile = file;
        Timer(_cleanupDelay, () async {
          try {
            if (await temporaryFile.exists()) await temporaryFile.delete();
            if (Platform.isAndroid) {
              final name = temporaryFile.uri.pathSegments.last;
              final copy = File(
                  '${temporaryFile.parent.path}${Platform.pathSeparator}share_plus${Platform.pathSeparator}$name');
              if (await copy.exists()) await copy.delete();
            }
          } catch (error) {
            debugPrint('Product share cleanup failed: ${error.runtimeType}');
          } finally {
            _activeFiles.remove(temporaryFile.path);
          }
        });
      }
    }
    return true;
  }

  Future<void> shareText(Product product, {ui.Rect? origin}) => _share(
        ShareParams(
          text: '${product.code.trim()} | ${product.name.trim()}',
          sharePositionOrigin: origin,
        ),
      );

  Future<void> _cleanOldFiles(Directory directory) async {
    if (!await directory.exists()) return;
    await for (final entry in directory.list(followLinks: false)) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      if (!name.startsWith(_prefix) || !name.endsWith('.png')) continue;
      final active = _activeFiles.any((file) =>
          entry.path == file ||
          entry.path ==
              '${File(file).parent.path}${Platform.pathSeparator}share_plus${Platform.pathSeparator}${File(file).uri.pathSegments.last}');
      if (active) continue;
      final modified = await entry.lastModified();
      if (DateTime.now().difference(modified) > _lifetime) await entry.delete();
    }
  }
}
