import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';

/// Each export creates an immutable new file in the account's private storage.
class InvoicePdfArchive {
  static const int maxArchiveBytes = 100 * 1024 * 1024;
  static const Duration retentionPeriod = Duration(days: 180);

  InvoicePdfArchive({
    required this.environment,
    required this.userId,
    required this.role,
    this.rootDirectory,
  });

  final String environment;
  final String userId;
  final String role;
  final Directory? rootDirectory;

  Future<Directory> _directory() async {
    if (userId.trim().isEmpty || role.trim().isEmpty) {
      throw StateError('لا يمكن أرشفة الفاتورة دون حساب معروف');
    }
    final root = rootDirectory ?? await getApplicationSupportDirectory();
    final scope = sha256
        .convert(utf8.encode(jsonEncode([environment, userId, role])))
        .toString();
    final directory = Directory(path.join(root.path, 'invoice_archive', scope));
    await directory.create(recursive: true);
    return directory;
  }

  Future<File> save({
    required Uint8List bytes,
    required String invoiceId,
    required String templateVersion,
    String revision = 'unknown',
    String engineVersion = 'unknown',
    String fingerprint = '',
  }) async {
    if (bytes.length < 5 ||
        ascii.decode(bytes.sublist(0, 5), allowInvalid: true) != '%PDF-' ||
        invoiceId.trim().isEmpty ||
        !RegExp(r'^[A-Za-z0-9._-]{1,40}$').hasMatch(templateVersion)) {
      throw const FormatException('بيانات أرشفة الفاتورة غير صالحة');
    }
    final directory = await _directory();
    await _removeExpired(directory);
    final fileHash = sha256.convert(bytes).toString();
    final existing = await _pdfFiles(directory);
    var totalBytes = 0;
    for (final file in existing) {
      final length = await file.length();
      totalBytes += length;
      final metadata = File('${file.path}.json');
      if (await metadata.exists()) totalBytes += await metadata.length();
      if (length == bytes.length &&
          sha256.convert(await file.readAsBytes()).toString() == fileHash) {
        return file;
      }
    }
    if (totalBytes + bytes.length > maxArchiveBytes) {
      throw StateError('بلغ أرشيف الفواتير الحد الأقصى البالغ 100 MB');
    }
    final invoiceHash = sha256.convert(utf8.encode(invoiceId)).toString();
    final name = '${invoiceHash}_${fileHash}_$templateVersion.pdf';
    final file = File(path.join(directory.path, name));
    final suffix = DateTime.now().microsecondsSinceEpoch;
    final temp = File(path.join(directory.path, '.$name.$suffix.tmp'));
    final metadata = File('${file.path}.json');
    final metadataTemp = File('${metadata.path}.$suffix.tmp');
    var createdPdf = false;
    var createdMetadata = false;
    try {
      await temp.writeAsBytes(bytes, flush: true);
      if (await file.exists()) {
        final existing = await file.readAsBytes();
        if (existing.length != bytes.length ||
            sha256.convert(existing).toString() != fileHash) {
          throw StateError('تعارض في اسم نسخة PDF المؤرشفة');
        }
        await temp.delete();
      } else {
        try {
          await temp.rename(file.path);
          createdPdf = true;
        } on FileSystemException {
          if (!await file.exists()) rethrow;
          final existing = await file.readAsBytes();
          if (existing.length != bytes.length ||
              sha256.convert(existing).toString() != fileHash) {
            rethrow;
          }
          await temp.delete();
        }
      }
      if (!await metadata.exists()) {
        await metadataTemp.writeAsString(
          jsonEncode({
            'invoice_id': invoiceId,
            'revision': revision,
            'template_version': templateVersion,
            'engine_version': engineVersion,
            'fingerprint': fingerprint,
            'file_sha256': fileHash,
            'created_at': DateTime.now().toUtc().toIso8601String(),
          }),
          flush: true,
        );
        try {
          await metadataTemp.rename(metadata.path);
          createdMetadata = true;
        } on FileSystemException {
          if (!await metadata.exists()) rethrow;
          await metadataTemp.delete();
        }
      }
    } catch (_) {
      if (await temp.exists()) await temp.delete();
      if (await metadataTemp.exists()) await metadataTemp.delete();
      if (createdPdf && await file.exists()) await file.delete();
      if (createdMetadata && await metadata.exists()) await metadata.delete();
      rethrow;
    }
    return file;
  }

  Future<InvoicePdfArchiveSaveResult> saveBestEffort({
    required Uint8List bytes,
    required String invoiceId,
    required String templateVersion,
    String revision = 'unknown',
    String engineVersion = 'unknown',
    String fingerprint = '',
  }) async {
    try {
      await save(
        bytes: bytes,
        invoiceId: invoiceId,
        templateVersion: templateVersion,
        revision: revision,
        engineVersion: engineVersion,
        fingerprint: fingerprint,
      );
      return const InvoicePdfArchiveSaveResult.saved();
    } catch (error, stack) {
      debugPrint('Invoice PDF archive failed: $error\n$stack');
      return InvoicePdfArchiveSaveResult.failed(error.runtimeType.toString());
    }
  }

  Future<List<File>> list({String? invoiceId}) async {
    final directory = await _directory();
    await _removeExpired(directory);
    final prefix =
        invoiceId == null ? null : '${sha256.convert(utf8.encode(invoiceId))}_';
    final files = await directory
        .list(followLinks: false)
        .where((entity) =>
            entity is File &&
            entity.path.endsWith('.pdf') &&
            (prefix == null || path.basename(entity.path).startsWith(prefix)))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  Future<List<File>> _pdfFiles(Directory directory) async => directory
      .list(followLinks: false)
      .where((entity) =>
          entity is File && entity.path.toLowerCase().endsWith('.pdf'))
      .cast<File>()
      .toList();

  Future<void> _removeExpired(Directory directory) async {
    final cutoff = DateTime.now().subtract(retentionPeriod);
    for (final file in await _pdfFiles(directory)) {
      if ((await file.lastModified()).isBefore(cutoff)) {
        await file.delete();
        final metadata = File('${file.path}.json');
        if (await metadata.exists()) await metadata.delete();
      }
    }
  }
}

class InvoicePdfArchiveSaveResult {
  const InvoicePdfArchiveSaveResult.saved()
      : saved = true,
        errorType = null;

  const InvoicePdfArchiveSaveResult.failed(this.errorType) : saved = false;

  final bool saved;
  final String? errorType;
}
