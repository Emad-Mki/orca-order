/// بناء روابط صور منتجات Google Drive وسلسلة الروابط البديلة.
class ProductImageUrl {
  ProductImageUrl._();

  static const int thumbnailWidth = 600;

  /// يستخرج معرّف ملف Drive من روابط `?id=` أو `/d/<id>/`.
  static String? driveFileIdFromUrl(String? url) {
    final text = url?.trim() ?? '';
    if (text.isEmpty) return null;
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final queryId = uri.queryParameters['id']?.trim();
    if (queryId != null && queryId.isNotEmpty) return queryId;
    final match = RegExp(r'/d/([A-Za-z0-9_-]+)').firstMatch(uri.path);
    return match?.group(1);
  }

  static String thumbnailUrl(
    String fileId, {
    int width = thumbnailWidth,
  }) {
    return 'https://drive.google.com/thumbnail'
        '?id=${Uri.encodeQueryComponent(fileId)}&sz=w$width';
  }

  static String exportViewUrl(String fileId) {
    return 'https://drive.google.com/uc'
        '?export=view&id=${Uri.encodeQueryComponent(fileId)}';
  }

  /// الروابط بالترتيب: رابط الخادم أولاً، ثم رابط مصغّر مبني من معرّف الملف،
  /// ثم رابط عرض مباشر. تُحذف القيم الفارغة والمكررة.
  static List<String> candidates({
    String? imageUrl,
    String? fileId,
    int width = thumbnailWidth,
  }) {
    final result = <String>[];
    void add(String? value) {
      final text = value?.trim() ?? '';
      if (text.isNotEmpty && !result.contains(text)) result.add(text);
    }

    add(imageUrl);
    final id = (fileId?.trim().isNotEmpty ?? false)
        ? fileId!.trim()
        : driveFileIdFromUrl(imageUrl);
    if (id != null && id.isNotEmpty) {
      add(thumbnailUrl(id, width: width));
      add(exportViewUrl(id));
    }
    return result;
  }
}

enum ProductImageFailureAction { tryNextCandidate, retryAfterDelay, giveUp }

/// قرار الإعادة بعد فشل تحميل صورة: بديل أولاً، ثم محاولتان بتأخير متدرج، ثم placeholder.
class ProductImageRetryPolicy {
  ProductImageRetryPolicy._();

  static const int maxRetries = 2;
  static const Duration baseDelay = Duration(milliseconds: 600);

  static Duration delayForRetry(int retry) => baseDelay * retry;

  static ProductImageFailureAction onFailure({
    required int candidateIndex,
    required int candidateCount,
    required int retriesUsed,
  }) {
    if (candidateIndex + 1 < candidateCount) {
      return ProductImageFailureAction.tryNextCandidate;
    }
    if (retriesUsed < maxRetries) {
      return ProductImageFailureAction.retryAfterDelay;
    }
    return ProductImageFailureAction.giveUp;
  }
}
