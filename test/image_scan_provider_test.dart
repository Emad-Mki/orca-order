import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/providers/image_scan_provider.dart';

Map<String, dynamic> page({
  required int offset,
  required int count,
  required int? next,
  required String signature,
  int total = 4,
}) =>
    {
      'offset': offset,
      'total': total,
      'limit': 250,
      'page_total': count,
      'page_with_image': count,
      'page_without_image': 0,
      'next_offset': next,
      'last_code': 'P-${offset + count - 1}',
      'catalog_signature': signature,
      'image_index_signature': 'index-$signature',
      'missing': const [],
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDirectory;
  late File stateFile;

  setUp(() async {
    tempDirectory = await Directory.systemTemp.createTemp('image-scan-test-');
    stateFile =
        File('${tempDirectory.path}${Platform.pathSeparator}state.json');
  });

  tearDown(() async {
    if (await tempDirectory.exists()) {
      await tempDirectory.delete(recursive: true);
    }
  });

  test(
      'resume continues from the saved page without reprocessing earlier items',
      () async {
    final firstPage = Completer<Map<String, dynamic>>();
    final requestStarted = Completer<void>();
    var firstCalls = 0;
    final scan = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async {
        expect(offset, 0);
        firstCalls++;
        if (!requestStarted.isCompleted) requestStarted.complete();
        return firstPage.future;
      },
    );

    final running = scan.startNewScan();
    await requestStarted.future;
    await scan.startNewScan();
    expect(firstCalls, 1);
    scan.requestStop();
    firstPage.complete(page(
      offset: 0,
      count: 250,
      next: 250,
      signature: 'catalog-v1',
      total: 252,
    ));
    await running;

    expect(firstCalls, 1);
    expect(scan.canResume, isTrue);
    expect(scan.partial?.total, 250);
    expect(scan.partial?.lastProcessedCode, 'P-249');
    expect(scan.partial?.status, 'paused');
    expect(await stateFile.exists(), isTrue);

    final resumedOffsets = <int>[];
    final resumed = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async {
        resumedOffsets.add(offset);
        return page(
          offset: offset,
          count: 2,
          next: null,
          signature: 'catalog-v1',
          total: 252,
        );
      },
    );
    await resumed.ensureLoaded();
    expect(resumed.canResume, isTrue);
    await resumed.start(resume: true);

    expect(resumedOffsets, [250]);
    expect(resumed.lastComplete?.total, 252);
    expect(resumed.lastComplete?.withImage, 252);
    expect(resumed.lastComplete?.status, 'completed');
    expect(resumed.partial, isNull);
    scan.dispose();
    resumed.dispose();
  });

  test(
      'source changes pause resume and offer a full current-catalog reconciliation',
      () async {
    final firstPage = Completer<Map<String, dynamic>>();
    final requestStarted = Completer<void>();
    final initial = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (_, __) {
        if (!requestStarted.isCompleted) requestStarted.complete();
        return firstPage.future;
      },
    );
    final running = initial.startNewScan();
    await requestStarted.future;
    initial.requestStop();
    firstPage.complete(page(
      offset: 0,
      count: 250,
      next: 250,
      signature: 'catalog-v1',
      total: 252,
    ));
    await running;
    initial.dispose();

    final offsets = <int>[];
    final resumed = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async {
        offsets.add(offset);
        return page(
          offset: offset,
          count: offset == 0 ? 250 : 2,
          next: offset == 0 ? 250 : null,
          signature: 'catalog-v2',
          total: 252,
        );
      },
    );
    await resumed.ensureLoaded();
    await resumed.start(resume: true);
    expect(resumed.sourceChanged, isTrue);
    expect(resumed.canResume, isTrue);
    expect(offsets, [250]);

    offsets.clear();
    await resumed.continueIncludingChanges();
    expect(offsets, [0, 250]);
    expect(resumed.lastComplete?.total, 252);
    expect(resumed.lastComplete?.catalogSignature, 'catalog-v2');
    resumed.dispose();
  });

  test('cancel removes only the partial scan and preserves the last completion',
      () async {
    var scanNumber = 0;
    final firstPage = Completer<Map<String, dynamic>>();
    final requestStarted = Completer<void>();
    final scan = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async {
        scanNumber++;
        if (scanNumber == 1) {
          return page(
            offset: 0,
            count: 2,
            next: null,
            signature: 'catalog-v1',
            total: 2,
          );
        }
        if (!requestStarted.isCompleted) requestStarted.complete();
        return firstPage.future;
      },
    );
    await scan.startNewScan();
    final completed = scan.lastComplete;
    expect(completed?.total, 2);

    final running = scan.startNewScan();
    await requestStarted.future;
    scan.requestStop();
    firstPage.complete(page(
      offset: 0,
      count: 250,
      next: 250,
      signature: 'catalog-v2',
      total: 252,
    ));
    await running;
    expect(scan.canResume, isTrue);

    await scan.cancelScan();
    expect(scan.partial, isNull);
    expect(scan.lastComplete?.scanId, completed?.scanId);
    final saved = await stateFile.readAsString();
    expect(saved, contains('"last_complete"'));
    expect(saved, contains('"partial":null'));
    scan.dispose();
  });

  test('a failed write does not poison retry or clearAll', () async {
    final blockedPath =
        '${tempDirectory.path}${Platform.pathSeparator}blocked-state';
    await Directory(blockedPath).create();
    var target = File(blockedPath);
    final scan = ImageScanProvider(
      stateFileProvider: () async => target,
      pageLoader: (offset, limit) async => page(
        offset: 0,
        count: 2,
        next: null,
        signature: 'catalog-v1',
        total: 2,
      ),
    );

    await scan.startNewScan();
    expect(scan.lastComplete, isNull);
    expect(scan.lastError, contains('حفظ'));

    target = stateFile;
    await scan.startNewScan();
    expect(scan.lastComplete?.total, 2);
    expect(await stateFile.exists(), isTrue);
    await File('${stateFile.path}.tmp').writeAsString('stale temp');

    await scan.clearAll();
    expect(await stateFile.exists(), isFalse);
    expect(await File('${stateFile.path}.tmp').exists(), isFalse);
    scan.dispose();
  });

  test('incomplete and non-advancing pages are not accepted as complete',
      () async {
    final incomplete = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async => page(
        offset: 0,
        count: 2,
        next: null,
        signature: 'catalog-v1',
      )..remove('page_without_image'),
    );
    await incomplete.startNewScan();
    expect(incomplete.lastComplete, isNull);
    expect(incomplete.partial?.status, 'failed');

    final nonAdvancing = ImageScanProvider(
      stateFileProvider: () async => stateFile,
      pageLoader: (offset, limit) async => page(
        offset: 0,
        count: 2,
        next: 0,
        signature: 'catalog-v1',
      ),
    );
    await nonAdvancing.startNewScan();
    expect(nonAdvancing.lastComplete, isNull);
    expect(nonAdvancing.partial?.status, 'failed');
    incomplete.dispose();
    nonAdvancing.dispose();
  });
}
