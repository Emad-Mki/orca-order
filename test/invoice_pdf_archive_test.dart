import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:orca_order/services/invoice_pdf_archive.dart';

void main() {
  late Directory root;
  setUp(() async =>
      root = await Directory.systemTemp.createTemp('orca-archive-'));
  tearDown(() async => root.delete(recursive: true));

  InvoicePdfArchive archive(String user) => InvoicePdfArchive(
        environment: 'test',
        userId: user,
        role: 'accountant',
        rootDirectory: root,
      );

  test('deduplicates identical exports and isolates accounts', () async {
    final store = archive('one');
    final bytes = Uint8List.fromList('%PDF-test'.codeUnits);
    final first = await store.save(
        bytes: bytes, invoiceId: 'inv-1', templateVersion: 'v1');
    final second = await store.save(
        bytes: bytes, invoiceId: 'inv-1', templateVersion: 'v1');
    expect(first.path, second.path);
    expect(await first.readAsBytes(), bytes);
    expect((await store.list()).length, 1);
    final metadata = await File('${first.path}.json').readAsString();
    expect(metadata, contains('"file_sha256"'));
    expect(metadata, contains('"revision":"unknown"'));
    final archivedFiles = await root
        .list(recursive: true)
        .where((entity) => entity is File)
        .cast<File>()
        .toList();
    expect(archivedFiles.where((file) => file.path.endsWith('.tmp')), isEmpty);
    expect(await archive('two').list(), isEmpty);
    expect(first.path, isNot(contains('inv-1')));
  });

  test('removes archived files past the 180-day retention period', () async {
    final store = archive('one');
    final expired = await store.save(
      bytes: Uint8List.fromList('%PDF-old'.codeUnits),
      invoiceId: 'inv-old',
      templateVersion: 'v1',
    );
    await expired.setLastModified(
      DateTime.now().subtract(InvoicePdfArchive.retentionPeriod).subtract(
            const Duration(days: 1),
          ),
    );

    await store.save(
      bytes: Uint8List.fromList('%PDF-new'.codeUnits),
      invoiceId: 'inv-new',
      templateVersion: 'v1',
    );

    expect(await expired.exists(), isFalse);
    expect(await File('${expired.path}.json').exists(), isFalse);
  });

  test('rejects invalid PDFs and untrusted version filenames', () async {
    final store = archive('one');
    await expectLater(
      store.save(
          bytes: Uint8List.fromList('%PDF-x'.codeUnits),
          invoiceId: 'inv',
          templateVersion: '../bad'),
      throwsFormatException,
    );
    expect(await store.list(), isEmpty);
  });

  test('returns an explicit result for successful archival', () async {
    final result = await archive('one').saveBestEffort(
      bytes: Uint8List.fromList('%PDF-test'.codeUnits),
      invoiceId: 'inv-1',
      templateVersion: 'v1',
    );

    expect(result.saved, isTrue);
    expect(result.errorType, isNull);
  });

  test('reports archival failure without throwing away the PDF result',
      () async {
    await File('${root.path}${Platform.pathSeparator}invoice_archive')
        .writeAsString('not a directory');
    final result = await archive('one').saveBestEffort(
      bytes: Uint8List.fromList('%PDF-test'.codeUnits),
      invoiceId: 'inv-1',
      templateVersion: 'v1',
    );

    expect(result.saved, isFalse);
    expect(result.errorType, isNotEmpty);
  });
}
