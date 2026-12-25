import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/models/product.dart';
import 'package:orca_order/providers/products_provider.dart';
import 'package:orca_order/repositories/product_repository.dart';
import 'package:orca_order/screens/product_detail_screen.dart';
import 'package:orca_order/screens/product_favorites_screen.dart';
import 'package:orca_order/services/database_service.dart';
import 'package:orca_order/services/product_favorites_store.dart';
import 'package:orca_order/services/product_share_service.dart';
import 'package:orca_order/widgets/product_price_display.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

Product product({
  String code = 'P-1',
  double price = 10,
  bool configured = true,
  DateTime? date,
  String? imageUrl,
  String shelfLocation = '',
}) =>
    Product(
      code: code,
      name: 'مادة $code',
      category: 'محركات',
      group: 'محركات',
      origin: '',
      unit: 'قطعة',
      unit2: 'كرتونة',
      factor2: 20,
      price: price,
      priceConfigured: configured,
      wholesalePrice: 7,
      createdAt: date,
      imageUrl: imageUrl,
      shelfLocation: shelfLocation,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('newest is default and composes with group and search', () async {
    final db = AppDatabase(NativeDatabase.memory());
    final provider = ProductsProvider(ProductRepository(db));
    provider.addProduct(product(code: 'P-OLD', date: DateTime(2020)));
    provider.addProduct(product(code: 'P-NEW', date: DateTime(2025)));
    provider.addProduct(product(code: 'P-UNKNOWN'));
    expect(provider.sortOption, ProductSortOption.newest);
    expect(
        provider.products.map((p) => p.code), ['P-NEW', 'P-OLD', 'P-UNKNOWN']);
    provider.selectCategory('محركات');
    provider.setSearchQuery('P-');
    expect(
        provider.products.map((p) => p.code), ['P-NEW', 'P-OLD', 'P-UNKNOWN']);
    provider.setSortOption(ProductSortOption.name);
    expect(
        provider.products.map((p) => p.code), ['P-NEW', 'P-OLD', 'P-UNKNOWN']);
    provider.dispose();
    await db.close();
  });

  test('shelf location survives model and local-cache round trips', () async {
    final located = product(shelfLocation: 'ممر 3 - رف B - طابق 2');
    final restored = Product.fromJson(located.toJson());
    final oldRecord = Product.fromJson({
      'code': 'OLD',
      'name': 'مادة قديمة',
      'category': '',
      'origin': '',
      'unit': '',
    });

    expect(restored.shelfLocation, located.shelfLocation);
    expect(oldRecord.shelfLocation, isEmpty);
    expect(oldRecord.toJson()['shelf_location'], isEmpty);

    final db = AppDatabase(NativeDatabase.memory());
    final repository = ProductRepository(db);
    await repository.saveCachedProducts([located]);
    final reopened = ProductsProvider(repository);
    await reopened.fetchProducts();
    expect(reopened.allProducts.single.shelfLocation, located.shelfLocation);
    reopened.dispose();
    await db.close();
  });

  test('favorites persist by account and can be removed', () async {
    final first = ProductFavoritesStore({'user_id': 'first'});
    final reopened = ProductFavoritesStore({'user_id': 'first'});
    final second = ProductFavoritesStore({'user_id': 'second'});
    await first.setFavorite('P-1', true);
    expect(await reopened.load(), {'P-1'});
    expect(await second.load(), isEmpty);
    await reopened.setFavorite('P-1', false);
    expect(await first.load(), isEmpty);
  });

  testWidgets('zero and missing prices show accessible icon', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: Column(children: [
        ProductPriceDisplay(product: product(price: 0)),
        ProductPriceDisplay(product: product(configured: false)),
      ])),
    ));
    expect(find.byTooltip('السعر عند التواصل'), findsNWidgets(2));
    expect(find.textContaining('0'), findsNothing);
  });

  testWidgets('secondary units have no price and wholesale is permission gated',
      (tester) async {
    Future<void> show(String role) async {
      await tester.pumpWidget(MaterialApp(
        home: ProductDetailScreen(
          product: product(),
          session: {'role': role, 'user_id': 'test'},
        ),
      ));
      await tester.pumpAndSettle();
    }

    await show('admin');
    expect(find.text('كرتونة: 20 قطعة'), findsOneWidget);
    expect(find.textContaining('السعر (كرتونة)'), findsNothing);
    expect(find.textContaining('الجملة (كرتونة)'), findsNothing);
    expect(find.textContaining('سعر الجملة (قطعة)'), findsOneWidget);
    await show('customer');
    expect(find.text('كرتونة: 20 قطعة'), findsOneWidget);
    expect(find.textContaining('سعر الجملة'), findsNothing);
    await tester.pumpWidget(MaterialApp(
      home: ProductDetailScreen(
        product: product(),
        session: const {
          'role': 'customer',
          'user_id': 'test',
          'can_view_wholesale_price': true,
        },
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.textContaining('سعر الجملة (قطعة)'), findsOneWidget);
    expect(find.textContaining('الجملة (كرتونة)'), findsNothing);
  });

  testWidgets('shelf location is visible only to inventory staff',
      (tester) async {
    final located = product(shelfLocation: 'ممر 3 - رف B');
    await tester.pumpWidget(MaterialApp(
      home: ProductDetailScreen(
        product: located,
        session: const {'role': 'warehouse', 'user_id': 'warehouse-1'},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('ممر 3 - رف B'), findsOneWidget);

    await tester.pumpWidget(MaterialApp(
      home: ProductDetailScreen(
        product: located,
        session: const {'role': 'salesperson', 'user_id': 'sales-1'},
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('ممر 3 - رف B'), findsNothing);
  });

  testWidgets('favorites can be added, opened, removed and restored',
      (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    final provider = ProductsProvider(ProductRepository(db));
    provider.addProduct(product());
    const session = {'role': 'customer', 'user_id': 'fav-user'};
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
          home: ProductDetailScreen(product: product(), session: session)),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إضافة إلى المفضلة'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('إزالة من المفضلة'), findsOneWidget);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: const MaterialApp(home: ProductFavoritesScreen(session: session)),
    ));
    await tester.pumpAndSettle();
    expect(find.text('مادة P-1'), findsOneWidget);
    await tester.tap(find.text('مادة P-1'));
    await tester.pumpAndSettle();
    expect(find.byType(ProductDetailScreen), findsOneWidget);
    expect(find.byTooltip('إزالة من المفضلة'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('إزالة من المفضلة'));
    await tester.pumpAndSettle();
    expect(find.text('لا توجد منتجات مطابقة في المفضلة'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    provider.dispose();
    await db.close();
  });

  testWidgets('detail quick actions fade while scrolling down and return',
      (tester) async {
    tester.view.physicalSize = const Size(320, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
      home: ProductDetailScreen(
        product: product(),
        session: const {'role': 'customer', 'user_id': 'test'},
      ),
    ));
    await tester.pumpAndSettle();
    Finder opacity() => find.ancestor(
          of: find.byTooltip('مشاركة المنتج'),
          matching: find.byType(AnimatedOpacity),
        );
    expect(tester.widget<AnimatedOpacity>(opacity()).opacity, 1);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -180));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(opacity()).opacity, 0);
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 100));
    await tester.pumpAndSettle();
    expect(tester.widget<AnimatedOpacity>(opacity()).opacity, 1);
  });

  testWidgets('missing favorites remain removable and searchable',
      (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final db = AppDatabase(NativeDatabase.memory());
    final provider = ProductsProvider(ProductRepository(db));
    provider.addProduct(product());
    const session = {'role': 'customer', 'user_id': 'fav-user'};
    await ProductFavoritesStore(session).setFavorite('MISSING-1', true);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: provider,
      child: MaterialApp(
        theme: ThemeData.dark(),
        home: const MediaQuery(
          data: MediaQueryData(textScaler: TextScaler.linear(1.5)),
          child: Directionality(
            textDirection: TextDirection.rtl,
            child: ProductFavoritesScreen(session: session),
          ),
        ),
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('منتج غير موجود في القائمة الحالية'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'MISSING');
    await tester.pumpAndSettle();
    expect(find.text('MISSING-1'), findsOneWidget);
    await tester.tap(find.byTooltip('إزالة من المفضلة'));
    await tester.pumpAndSettle();
    expect(find.text('MISSING-1'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    provider.dispose();
    await db.close();
  });

  test('shares text and a watermarked image together, or text alone', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
        const Rect.fromLTWH(0, 0, 400, 300), Paint()..color = Colors.red);
    final picture = recorder.endRecording();
    final original = await (() async {
      final image = await picture.toImage(400, 300);
      try {
        return (await image.toByteData(format: ui.ImageByteFormat.png))!
            .buffer
            .asUint8List();
      } finally {
        image.dispose();
        picture.dispose();
      }
    })();
    final directory = await Directory.systemTemp.createTemp('orca-share-test-');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final calls = <ShareParams>[];
    var fileBytes = <int>[];
    final service = ProductShareService(
      download: (_) async => original,
      cachedImage: (_) async => null,
      temporaryDirectory: () async => directory,
      cleanupDelay: Duration.zero,
      share: (params) async {
        calls.add(params);
        fileBytes = await params.files!.single.readAsBytes();
      },
    );
    final shared =
        await service.share(product(imageUrl: 'https://example.com/image.png'));
    expect(shared, isTrue);
    expect(calls.single.text, 'P-1 | مادة P-1');
    expect(calls.single.files, hasLength(1));
    expect(fileBytes, isNot(equals(original)));
    final codec = await ui.instantiateImageCodec(Uint8List.fromList(fileBytes));
    final output = (await codec.getNextFrame()).image;
    final rgba = (await output.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    var changedPixels = 0;
    var minX = 400, maxX = 0, minY = 300, maxY = 0;
    for (var y = 0; y < 300; y++) {
      for (var x = 0; x < 400; x++) {
        final index = (y * 400 + x) * 4;
        if (rgba[index + 1] > 0 || rgba[index + 2] > 0) {
          changedPixels++;
          if (x < minX) minX = x;
          if (x > maxX) maxX = x;
          if (y < minY) minY = y;
          if (y > maxY) maxY = y;
        }
      }
    }
    expect(changedPixels, greaterThan(0));
    expect(maxX - minX, greaterThan(80));
    expect(maxY - minY, greaterThan(80));
    expect((minX + maxX) / 2, closeTo(200, 3));
    expect((minY + maxY) / 2, closeTo(150, 3));
    output.dispose();
    codec.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(directory.listSync(), isEmpty);

    ShareParams? textOnly;
    final noImage = ProductShareService(share: (params) async {
      textOnly = params;
    });
    final result = await noImage.share(product());
    expect(result, isFalse);
    expect(textOnly, isNull);
    await noImage.shareText(product());
    expect(textOnly?.text, 'P-1 | مادة P-1');
    expect(textOnly?.files, isNull);
    textOnly = null;
    final unavailable = ProductShareService(
      download: (_) async => throw const FormatException('unavailable'),
      cachedImage: (_) async => null,
      share: (params) async {
        textOnly = params;
      },
    );
    expect(
        await unavailable
            .share(product(imageUrl: 'https://example.com/image.png')),
        isFalse);
    expect(textOnly, isNull);
    await unavailable.shareText(product());
    expect(textOnly?.text, 'P-1 | مادة P-1');
    expect(textOnly?.files, isNull);
    final candidates = ProductShareService.imageUrls(
        'https://drive.google.com/thumbnail?id=file1&sz=w600');
    expect(candidates.first.queryParameters['id'], 'file1');
    expect(candidates.first.path, '/uc');
    expect(candidates[1].queryParameters['sz'], 'w2048');
    expect(candidates.last.queryParameters['sz'], 'w600');
  });

  testWidgets('missing image asks before sharing text', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ProductDetailScreen(
        product: product(),
        session: const {'role': 'customer', 'user_id': 'test'},
      ),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('مشاركة المنتج'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('تعذر تجهيز صورة المنتج'), findsOneWidget);
    expect(find.text('مشاركة النص فقط'), findsOneWidget);
    await tester.tap(find.text('إلغاء'));
    await tester.pumpAndSettle();
    expect(find.text('تعذر تجهيز صورة المنتج'), findsNothing);
  });

  test('indexed image and cached image are valid share sources', () async {
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
        const Rect.fromLTWH(0, 0, 20, 20), Paint()..color = Colors.blue);
    final picture = recorder.endRecording();
    final source = await picture.toImage(20, 20);
    final bytes = (await source.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    source.dispose();
    picture.dispose();
    final directory =
        await Directory.systemTemp.createTemp('orca-share-source-');
    addTearDown(() async {
      if (await directory.exists()) await directory.delete(recursive: true);
    });
    final driveProduct = product(
        imageUrl: 'https://drive.google.com/thumbnail?id=file1&sz=w600');
    var shares = 0;
    var indexedCalls = 0;
    final lookedUpCacheKeys = <String>[];
    final service = ProductShareService(
      downloadIndexed: (_) async {
        indexedCalls++;
        return bytes;
      },
      download: (_) async => throw StateError('unexpected network fallback'),
      cachedImage: (key) async {
        lookedUpCacheKeys.add(key);
        return null;
      },
      temporaryDirectory: () async => directory,
      cleanupDelay: Duration.zero,
      share: (params) async {
        shares++;
        expect(params.files!.single.mimeType, 'image/png');
        expect(await params.files!.single.length(), greaterThan(0));
      },
    );
    expect(await service.share(driveProduct), isTrue);
    expect(indexedCalls, 1);
    expect(lookedUpCacheKeys.first, driveProduct.imageUrl);
    expect(
      lookedUpCacheKeys,
      contains('https://drive.google.com/thumbnail?id=file1&sz=w300'),
    );
    var networkCalls = 0;
    final cached = ProductShareService(
      downloadIndexed: (_) async => throw const FormatException('unavailable'),
      download: (_) async {
        networkCalls++;
        throw const FormatException('network must not be used on cache hit');
      },
      cachedImage: (_) async => bytes,
      temporaryDirectory: () async => directory,
      cleanupDelay: Duration.zero,
      share: (params) async {
        shares++;
        expect(params.files, hasLength(1));
      },
    );
    expect(await cached.share(driveProduct), isTrue);
    expect(networkCalls, 0);
    expect(shares, 2);
    await Future<void>.delayed(const Duration(milliseconds: 50));
  });

  test('image preparation has a total deadline across network fallbacks',
      () async {
    final indexedRequest = Completer<Uint8List>();
    var networkCalls = 0;
    final service = ProductShareService(
      downloadIndexed: (_) => indexedRequest.future,
      download: (_) async {
        networkCalls++;
        throw const FormatException('unexpected fallback');
      },
      cachedImage: (_) async => null,
      imagePreparationTimeout: const Duration(milliseconds: 30),
    );
    final stopwatch = Stopwatch()..start();
    final shared = await service.share(product(
      imageUrl: 'https://drive.google.com/thumbnail?id=file1&sz=w600',
    ));
    stopwatch.stop();
    expect(shared, isFalse);
    expect(stopwatch.elapsed, lessThan(const Duration(milliseconds: 250)));
    expect(networkCalls, 0);
  });

  testWidgets('product toolbar uses contrasting foreground', (tester) async {
    final theme = ThemeData.light();
    await tester.pumpWidget(MaterialApp(
      theme: theme,
      home: ProductDetailScreen(product: product()),
    ));
    final bar = tester.widget<SliverAppBar>(find.byType(SliverAppBar));
    expect(bar.foregroundColor, theme.colorScheme.onSurface);
    expect(bar.titleTextStyle?.color, theme.colorScheme.onSurface);
  });
}
