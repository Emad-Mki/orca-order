import 'dart:io';
import 'dart:ui' show Rect;

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// تهريب خلية CSV: اقتباس عند الحاجة، وبادئة ' للقيم التي قد تُفسَّر كصيغة في Excel
String csvCell(String value) {
  var text = value;
  if (text.isNotEmpty && '=+-@\t\r'.contains(text[0])) {
    text = "'$text";
  }
  final needsQuotes = text.contains(',') ||
      text.contains('"') ||
      text.contains('\n') ||
      text.contains('\r');
  final escaped = text.replaceAll('"', '""');
  return needsQuotes ? '"$escaped"' : escaped;
}

/// خلية نصية تحفظ الأصفار البادئة (مثل 0012) أو الأرقام الطويلة عبر صيغة ="..." لكي لا يحوّلها Excel
String _csvTextCell(String value) {
  if (RegExp(r'^\d+$').hasMatch(value) &&
      (value.startsWith('0') || value.length > 11)) {
    return '"=""$value"""';
  }
  return csvCell(value);
}

/// بناء CSV بترميز UTF-8 مع BOM ليقرأ Excel العربية بشكل صحيح.
/// [textColumns] فهارس الأعمدة التي تُعامل كنص (لحماية الأرقام ذات الأصفار البادئة).
String buildCsv(
  List<String> headers,
  Iterable<List<String>> rows, {
  Set<int> textColumns = const {},
}) {
  final buffer = StringBuffer('\uFEFF')
    ..write(headers.map(csvCell).join(','))
    ..write('\r\n');
  for (final row in rows) {
    final cells = <String>[];
    for (var index = 0; index < row.length; index++) {
      cells.add(textColumns.contains(index)
          ? _csvTextCell(row[index])
          : csvCell(row[index]));
    }
    buffer
      ..write(cells.join(','))
      ..write('\r\n');
  }
  return buffer.toString();
}

/// كتابة CSV في ملف مؤقت ثم مشاركته.
/// لا يُحذف الملف فوراً لأن تطبيق الوجهة قد يقرأه بعد إغلاق نافذة المشاركة.
Future<void> shareCsvFile(
  String csv, {
  required String fileName,
  Rect? origin,
}) async {
  final directory = await getTemporaryDirectory();
  final file = File('${directory.path}${Platform.pathSeparator}$fileName');
  await file.writeAsString(csv, flush: true);
  await SharePlus.instance.share(ShareParams(
    files: [XFile(file.path, mimeType: 'text/csv')],
    sharePositionOrigin: origin,
  ));
}
