import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

class ProductImageFileService extends FileService {
  final http.Client _client;

  ProductImageFileService({http.Client? client})
      : _client = client ?? http.Client() {
    concurrentFetches = 4;
  }

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final request = http.Request('GET', Uri.parse(url));
    if (headers != null) request.headers.addAll(headers);
    final response = await _client.send(request);
    final contentType = response.headers['content-type']?.toLowerCase() ?? '';
    if (response.statusCode == 200 &&
        contentType.isNotEmpty &&
        !contentType.startsWith('image/') &&
        !contentType.startsWith('application/octet-stream')) {
      await response.stream.drain<void>();
      throw StateError('Image response has an invalid content type');
    }
    return HttpGetResponse(response);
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
