import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:orca_order/services/product_image_cache.dart';

class _SlowResponseClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    return http.StreamedResponse(
      Stream<List<int>>.periodic(
        const Duration(seconds: 1),
        (_) => [1],
      ),
      200,
      headers: {'content-type': 'image/png'},
    );
  }
}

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

  test('rejects image responses larger than the configured byte limit',
      () async {
    final service = ProductImageFileService(
      maxBytes: 2,
      client: MockClient((_) async => http.Response.bytes(
            [1, 2, 3],
            200,
            headers: {'content-type': 'image/png'},
          )),
    );
    await expectLater(
      service.get('https://example.test/image'),
      throwsFormatException,
    );
  });

  test('times out while waiting for response headers', () async {
    final service = ProductImageFileService(
      requestTimeout: const Duration(milliseconds: 10),
      client: MockClient((_) => Completer<http.Response>().future),
    );
    await expectLater(
      service.get('https://example.test/image'),
      throwsA(isA<TimeoutException>()),
    );
  });

  test('times out while reading a stalled image response body', () async {
    final client = _SlowResponseClient();
    final service = ProductImageFileService(
      requestTimeout: const Duration(milliseconds: 10),
      client: client,
    );
    await expectLater(
      service.get('https://example.test/image'),
      throwsA(isA<TimeoutException>()),
    );
    client.close();
  });
}
