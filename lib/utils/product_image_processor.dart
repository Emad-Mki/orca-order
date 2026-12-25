import 'dart:typed_data';

import 'package:image/image.dart' as img;

const maxProductImageSourceBytes = 20 * 1024 * 1024;
const _maxProductImagePixels = 16 * 1000 * 1000;
const _maxProductImageOutputBytes = 8 * 1024 * 1024;

/// يضغط الصورة إلى أبعاد قصوى محددة ويحوّلها إلى PNG.
/// الدالة على المستوى الأعلى حتى تعمل مع `compute()`. تعيد null إذا لم تُقرأ الصورة.
Uint8List? encodeProductImagePng(Uint8List source, {int maxDimension = 1024}) {
  if (source.lengthInBytes > maxProductImageSourceBytes) {
    throw const FormatException('product_image_source_too_large');
  }
  if (maxDimension <= 0) {
    throw ArgumentError.value(maxDimension, 'maxDimension');
  }

  final decoder = img.findDecoderForData(source);
  final info = decoder?.startDecode(source);
  if (decoder == null || info == null) return null;
  if (info.width <= 0 ||
      info.height <= 0 ||
      info.width > _maxProductImagePixels ~/ info.height) {
    throw const FormatException('product_image_dimensions_too_large');
  }
  final decoded = decoder.decodeFrame(0);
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

  final output = Uint8List.fromList(img.encodePng(resized));
  if (output.lengthInBytes > _maxProductImageOutputBytes) {
    throw const FormatException('product_image_output_too_large');
  }
  return output;
}
