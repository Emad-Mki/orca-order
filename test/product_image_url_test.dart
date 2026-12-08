import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/utils/product_image_url.dart';

void main() {
  group('ProductImageUrl.driveFileIdFromUrl', () {
    test('extracts id from query parameter', () {
      expect(
        ProductImageUrl.driveFileIdFromUrl(
          'https://drive.google.com/uc?export=view&id=abc_123-XYZ',
        ),
        'abc_123-XYZ',
      );
    });

    test('extracts id from /d/<id>/ path', () {
      expect(
        ProductImageUrl.driveFileIdFromUrl(
          'https://drive.google.com/file/d/abc123/view?usp=sharing',
        ),
        'abc123',
      );
    });

    test('returns null for empty or unrelated urls', () {
      expect(ProductImageUrl.driveFileIdFromUrl(null), isNull);
      expect(ProductImageUrl.driveFileIdFromUrl('   '), isNull);
      expect(
        ProductImageUrl.driveFileIdFromUrl('https://example.test/a.png'),
        isNull,
      );
    });
  });

  group('ProductImageUrl.thumbnailUrl', () {
    test('builds thumbnail url with default width 600', () {
      expect(
        ProductImageUrl.thumbnailUrl('file-1'),
        'https://drive.google.com/thumbnail?id=file-1&sz=w600',
      );
    });

    test('honours custom width', () {
      expect(
        ProductImageUrl.thumbnailUrl('file-1', width: 400),
        'https://drive.google.com/thumbnail?id=file-1&sz=w400',
      );
    });

    test('encodes unsafe characters in the file id', () {
      expect(
        ProductImageUrl.thumbnailUrl('a b&c'),
        'https://drive.google.com/thumbnail?id=a+b%26c&sz=w600',
      );
    });
  });

  group('ProductImageUrl.candidates', () {
    test('primary url comes first, then thumbnail, then uc export', () {
      expect(
        ProductImageUrl.candidates(
          imageUrl: 'https://example.test/product.png',
          fileId: 'file-1',
        ),
        [
          'https://example.test/product.png',
          'https://drive.google.com/thumbnail?id=file-1&sz=w600',
          'https://drive.google.com/uc?export=view&id=file-1',
        ],
      );
    });

    test('uses file id when image url is empty', () {
      expect(
        ProductImageUrl.candidates(imageUrl: '', fileId: 'file-1'),
        [
          'https://drive.google.com/thumbnail?id=file-1&sz=w600',
          'https://drive.google.com/uc?export=view&id=file-1',
        ],
      );
    });

    test('derives file id from a drive url when file id is missing', () {
      expect(
        ProductImageUrl.candidates(
          imageUrl: 'https://drive.google.com/uc?export=download&id=file-9',
        ),
        [
          'https://drive.google.com/uc?export=download&id=file-9',
          'https://drive.google.com/thumbnail?id=file-9&sz=w600',
          'https://drive.google.com/uc?export=view&id=file-9',
        ],
      );
    });

    test('deduplicates when primary url equals the generated thumbnail', () {
      final result = ProductImageUrl.candidates(
        imageUrl: 'https://drive.google.com/thumbnail?id=file-1&sz=w600',
        fileId: 'file-1',
      );
      expect(result.length, 2);
      expect(result.first,
          'https://drive.google.com/thumbnail?id=file-1&sz=w600');
    });

    test('returns empty list when nothing is available', () {
      expect(ProductImageUrl.candidates(imageUrl: null, fileId: null), isEmpty);
      expect(ProductImageUrl.candidates(imageUrl: ' ', fileId: ' '), isEmpty);
    });

    test('url without any id yields only the primary url', () {
      expect(
        ProductImageUrl.candidates(imageUrl: 'https://example.test/a.png'),
        ['https://example.test/a.png'],
      );
    });
  });

  group('ProductImageRetryPolicy', () {
    test('moves to the next candidate before retrying', () {
      expect(
        ProductImageRetryPolicy.onFailure(
          candidateIndex: 0,
          candidateCount: 3,
          retriesUsed: 0,
        ),
        ProductImageFailureAction.tryNextCandidate,
      );
    });

    test('retries after delay once all candidates failed', () {
      expect(
        ProductImageRetryPolicy.onFailure(
          candidateIndex: 2,
          candidateCount: 3,
          retriesUsed: 0,
        ),
        ProductImageFailureAction.retryAfterDelay,
      );
      expect(
        ProductImageRetryPolicy.onFailure(
          candidateIndex: 2,
          candidateCount: 3,
          retriesUsed: 1,
        ),
        ProductImageFailureAction.retryAfterDelay,
      );
    });

    test('gives up after maxRetries retries', () {
      expect(
        ProductImageRetryPolicy.onFailure(
          candidateIndex: 0,
          candidateCount: 1,
          retriesUsed: ProductImageRetryPolicy.maxRetries,
        ),
        ProductImageFailureAction.giveUp,
      );
    });

    test('delay grows linearly per retry', () {
      expect(ProductImageRetryPolicy.delayForRetry(1),
          const Duration(milliseconds: 600));
      expect(ProductImageRetryPolicy.delayForRetry(2),
          const Duration(milliseconds: 1200));
    });
  });
}
