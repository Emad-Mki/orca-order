import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

List<String> productImageCandidates(String? source, int width) {
  final url = source?.trim() ?? '';
  if (url.isEmpty) return [];
  final uri = Uri.tryParse(url);
  if (uri == null || uri.host != 'drive.google.com') return [url];
  final id = uri.queryParameters['id'];
  if (id == null || id.isEmpty) return [url];
  final version = uri.queryParameters['v'];
  final common = <String, String>{
    'id': id,
    if (version != null) 'v': version,
  };
  final thumbnail =
      Uri.https('drive.google.com', '/thumbnail', {...common, 'sz': 'w$width'})
          .toString();
  final direct =
      Uri.https('drive.google.com', '/uc', {...common, 'export': 'view'})
          .toString();
  return [thumbnail, direct];
}

List<String> productImageCacheLookupKeys(String? source) {
  final url = source?.trim() ?? '';
  if (url.isEmpty) return const [];
  return {
    url,
    for (final width in [300, 600, 1200, 1800, 2048])
      ...productImageCandidates(url, width),
  }.toList();
}

class ProductImageFileService extends FileService {
  final http.Client _client;
  final Duration _requestTimeout;
  final int _maxBytes;

  ProductImageFileService({
    http.Client? client,
    Duration requestTimeout = const Duration(seconds: 15),
    int maxBytes = 10 * 1024 * 1024,
  })  : _client = client ?? http.Client(),
        _requestTimeout = requestTimeout,
        _maxBytes = maxBytes {
    concurrentFetches = 4;
  }

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final abortTrigger = Completer<void>();
    final request = http.AbortableRequest(
      'GET',
      Uri.parse(url),
      abortTrigger: abortTrigger.future,
    );
    if (headers != null) request.headers.addAll(headers);
    late final http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(_requestTimeout);
    } on TimeoutException {
      abortTrigger.complete();
      rethrow;
    }
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (response.statusCode == 200 &&
        contentType.isNotEmpty &&
        !contentType.startsWith('image/') &&
        !contentType.startsWith('application/octet-stream')) {
      await response.stream.listen(null).cancel();
      throw StateError('Image response has an invalid content type');
    }

    final contentLength =
        int.tryParse(response.headers['content-length'] ?? '');
    if (contentLength != null && contentLength > _maxBytes) {
      await response.stream.listen(null).cancel();
      throw const FormatException('Image response is too large');
    }

    final output = BytesBuilder(copy: false);
    var size = 0;
    await for (final chunk in response.stream.timeout(_requestTimeout)) {
      size += chunk.length;
      if (size > _maxBytes) {
        throw const FormatException('Image response is too large');
      }
      output.add(chunk);
    }
    final bytes = output.takeBytes();
    return HttpGetResponse(http.StreamedResponse(
      Stream.value(bytes),
      response.statusCode,
      contentLength: bytes.length,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    ));
  }
}

/// مخزن كاش مستقل لصور المنتجات.
///
/// تغيير المفتاح إلى [cacheKey] يجعل المخزن الجديد فارغاً، فتُتجاهل
/// الملفات التالفة القديمة دون طلب مسح بيانات التطبيق من المستخدم.
class ProductImageCacheManager extends CacheManager {
  static const String cacheKey = 'productImagesCacheV2';

  static final ProductImageCacheManager instance = ProductImageCacheManager._();

  factory ProductImageCacheManager() => instance;

  ProductImageCacheManager._()
      : super(
          Config(
            cacheKey,
            stalePeriod: const Duration(days: 7),
            maxNrOfCacheObjects: 300,
            fileService: ProductImageFileService(),
          ),
        );
}
