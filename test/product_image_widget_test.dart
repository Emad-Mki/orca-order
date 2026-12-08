import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/widgets/product_image_widget.dart';

void main() {
  test('product image metadata survives local serialization', () {
    final product = Product.fromJson({
      'code': '001',
      'name': 'اسم',
      'quantity': 0,
      'image_url': 'https://drive.google.com/thumbnail?id=a&v=1',
      'image_name': 'خاص',
      'image_file_id': 'a',
      'image_modified_time': '1',
    });
    final restored = Product.fromJson(product.toJson());
    expect(restored.code, '001');
    expect(restored.imageFileId, 'a');
    expect(restored.imageModifiedTime, '1');
    expect(restored.imageUrl, product.imageUrl);
  });

  test('Drive thumbnail variants preserve the image version', () {
    final urls = ProductImageWidget.imageCandidates(
      'https://drive.google.com/thumbnail?id=abc&sz=w600&v=version1',
      300,
    );
    expect(Uri.parse(urls.first).queryParameters['sz'], 'w300');
    expect(Uri.parse(urls.first).queryParameters['v'], 'version1');
    expect(Uri.parse(urls.last).path, '/uc');
    expect(Uri.parse(urls.last).queryParameters['v'], 'version1');
    expect(
      ProductImageWidget.imageCandidates('https://example.test/a?id=abc', 300),
      ['https://example.test/a?id=abc'],
    );
    final updated = ProductImageWidget.imageCandidates(
      'https://drive.google.com/thumbnail?id=abc&sz=w600&v=version2',
      300,
    );
    expect(updated.first, isNot(urls.first));
  });

  testWidgets('uses CORS fallback on web and preserves native image caching',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: ProductImageWidget(
          imageUrl: 'https://images.example.test/product.png',
          width: 100,
          height: 100,
        ),
      ),
    ));

    if (kIsWeb) {
      await tester.pump();
      final image = tester.widget<Image>(find.byType(Image).first);
      expect(image.image, isA<NetworkImage>());
      expect(
        (image.image as NetworkImage).webHtmlElementStrategy,
        WebHtmlElementStrategy.fallback,
      );
    } else {
      expect(find.byType(CachedNetworkImage), findsOneWidget);
    }
  });

  testWidgets('switches to a direct link after a thumbnail failure',
      (tester) async {
    if (kIsWeb) return;
    await tester.pumpWidget(const MaterialApp(
      home: ProductImageWidget(
        imageUrl: 'https://drive.google.com/thumbnail?id=retry-test&v=1',
        productName: 'منتج',
      ),
    ));
    final first =
        tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
    expect(Uri.parse(first.imageUrl).path, '/thumbnail');
    final context = tester.element(find.byType(CachedNetworkImage));
    first.errorWidget!(context, first.imageUrl, Exception('offline'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        tester
            .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .imageUrl,
        first.imageUrl);
    await tester.pump(const Duration(milliseconds: 300));
    final next =
        tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
    expect(Uri.parse(next.imageUrl).path, '/uc');
    expect(Uri.parse(next.imageUrl).queryParameters['v'], '1');
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('handles unbounded image dimensions without throwing',
      (tester) async {
    if (kIsWeb) return;
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(
        body: ProductImageWidget(
          imageUrl: 'https://images.example.test/product.png',
          width: double.infinity,
          height: double.infinity,
        ),
      ),
    ));
    final image =
        tester.widget<CachedNetworkImage>(find.byType(CachedNetworkImage));
    expect(image.memCacheWidth, 300);
    expect(image.memCacheHeight, isNull);
    expect(tester.takeException(), isNull);
  });
}
