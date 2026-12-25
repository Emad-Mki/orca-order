import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:orca_order/models/product.dart';
import 'package:orca_order/theme/app_theme.dart';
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
      expect(
        tester
            .widget<CachedNetworkImage>(find.byType(CachedNetworkImage))
            .cacheKey,
        'https://images.example.test/product.png',
      );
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

  testWidgets('image remains tappable without an inline zoom icon',
      (tester) async {
    var taps = 0;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProductImageWidget(
          imageUrl: 'https://images.example.test/product.png',
          productName: 'قطعة اختبار',
          productCode: 'P-123',
          width: 120,
          height: 100,
          onTapImage: () => taps++,
        ),
      ),
    ));

    expect(find.bySemanticsLabel(RegExp('قطعة اختبار')), findsOneWidget);
    expect(find.byIcon(Icons.zoom_in), findsNothing);
    expect(find.byTooltip('تكبير صورة قطعة اختبار'), findsNothing);
    await tester.tap(find.byType(ProductImageWidget));
    expect(taps, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opened product image supports pinch zoom', (tester) async {
    final png = Uint8List.fromList(
      img.encodePng(img.Image(width: 1, height: 1, numChannels: 4)),
    );
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    showProductImageViewer(
      tester.element(find.byType(Scaffold)),
      imageUrl: null,
      imageBytes: png,
      productName: 'قطعة اختبار',
    );
    await tester.pumpAndSettle();

    final viewerFinder = find.byType(InteractiveViewer);
    final viewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(viewer.minScale, 1);
    expect(viewer.maxScale, greaterThan(1));
    final bounds = tester.getRect(viewerFinder);
    final center = bounds.center;
    final first = await tester.startGesture(
      Offset(center.dx - 40, center.dy),
      pointer: 1,
    );
    final second = await tester.startGesture(
      Offset(center.dx + 40, center.dy),
      pointer: 2,
    );
    await first.moveTo(Offset(center.dx - 90, center.dy));
    await second.moveTo(Offset(center.dx + 90, center.dy));
    await tester.pump();

    final transformedViewer = tester.widget<InteractiveViewer>(viewerFinder);
    expect(
      transformedViewer.transformationController!.value.getMaxScaleOnAxis(),
      greaterThan(1),
    );
    await first.up();
    await second.up();
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('uploaded image bytes display without a zoom icon',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: ProductImageWidget(
          imageUrl: null,
          imageBytes: Uint8List.fromList([0]),
          productName: 'صورة مؤقتة',
          width: 120,
          height: 100,
        ),
      ),
    ));

    expect(find.byIcon(Icons.zoom_in), findsNothing);
    expect(find.byTooltip('تكبير صورة صورة مؤقتة'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('transparent image pixels use opaque adaptive image surfaces',
      (tester) async {
    final transparent = img.Image(width: 1, height: 1, numChannels: 4)
      ..setPixelRgba(0, 0, 0, 0, 0, 0);
    final png = Uint8List.fromList(img.encodePng(transparent));
    final actualBackgrounds = <Color>[];

    for (final brightness in [Brightness.light, Brightness.dark]) {
      final theme = brightness == Brightness.light
          ? AppTheme.lightTheme
          : AppTheme.darkTheme;
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(brightness),
          home: Theme(
            data: theme,
            child: Scaffold(
              body: Center(
                child: RepaintBoundary(
                  key: const ValueKey('transparent-image'),
                  child: SizedBox(
                    width: 80,
                    height: 80,
                    child: ProductImageWidget(
                      imageUrl: null,
                      imageBytes: png,
                      width: 80,
                      height: 80,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final background = AppTheme.imageSurface(brightness);
      final surface = tester.widget<ColoredBox>(
        find.descendant(
          of: find.byKey(const ValueKey('transparent-image')),
          matching: find.byType(ColoredBox),
        ),
      );
      expect(surface.color, background);
      expect(surface.color.a, 1);
      expect(surface.color.computeLuminance(), greaterThan(0.5));
      actualBackgrounds.add(surface.color);
    }
    expect(actualBackgrounds[0], isNot(actualBackgrounds[1]));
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
