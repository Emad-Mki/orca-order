import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// يضغط الصورة إلى أبعاد قصوى محددة ويحوّلها إلى PNG.
/// الدالة على المستوى الأعلى حتى تعمل مع `compute()`. تعيد null إذا لم تُقرأ الصورة.
Uint8List? encodeProductImagePng(Uint8List source, {int maxDimension = 1024}) {
  final decoded = img.decodeImage(source);
  if (decoded == null) return null;

  final longest = decoded.width > decoded.height ? decoded.width : decoded.height;
  final resized = longest > maxDimension
      ? img.copyResize(
          decoded,
          width: decoded.width >= decoded.height ? maxDimension : null,
          height: decoded.height > decoded.width ? maxDimension : null,
          interpolation: img.Interpolation.average,
        )
      : decoded;

  return Uint8List.fromList(img.encodePng(resized));
}
