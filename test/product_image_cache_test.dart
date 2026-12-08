import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orca_order/services/product_image_cache.dart';

void main() {
  test('rejects HTML error pages before they can be stored as images',
      () async {
    final service = ProductImageFileService(
      client: MockClient((_) async => http.Response(
            '<html>Sign in</html>',
            200,
            headers: {'content-type': 'text/html'},
          )),
    );
    expect(service.concurrentFetches, 4);
    await expectLater(
      service.get('https://example.test/image'),
      throwsStateError,
    );
  });

  test('allows image responses', () async {
    final service = ProductImageFileService(
      client: MockClient((_) async => http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'image/png'},
          )),
    );
    final response = await service.get('https://example.test/image');
    expect(response.statusCode, 200);
    expect(await response.content.toList(), [
      [1, 2, 3]
    ]);
  });
}
