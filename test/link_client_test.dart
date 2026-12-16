import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/link/link_client.dart';

void main() {
  group('linkMac', () {
    test('matches the HMAC-SHA256 vector the Worker uses (cross-impl check)', () {
      // Same vector asserted in the control-plane Worker's test suite.
      expect(
        linkMac('key', 'The quick brown fox jumps over the lazy dog'),
        'f7bc83f430538424b13298e6aa6fb143ef4d59a14946175997479dbc2d1a3cd8',
      );
    });
  });

  group('buildLinkRequest', () {
    test('signs the canonical string with the key', () {
      final req = buildLinkRequest('scooter-42', 'shared-key', nonce: 'n', ts: 123);
      expect(req['v'], 1);
      expect(req['deviceId'], 'scooter-42');
      expect(req['nonce'], 'n');
      expect(req['ts'], 123);
      expect(req['mac'], linkMac('shared-key', 'v1\nscooter-42\nn\n123'));
    });
  });

  group('fetchLinkConfig', () {
    final base = Uri.parse('https://link.example');

    test('returns the parsed config on 200', () async {
      final client = MockClient((req) async {
        expect(req.url.path, '/v1/session');
        return http.Response(
          '{"v":1,"ttlSec":3600,"rotationId":"cfg-7","transport":"masque","endpoints":["a.example"],"params":{}}',
          200,
        );
      });
      final res = await fetchLinkConfig(client: client, base: base, deviceId: 'd', key: 'k');
      expect(res, isA<LinkFetchOk>());
      expect((res as LinkFetchOk).config.rotationId, 'cfg-7');
    });

    test('maps 401 to denied', () async {
      final client = MockClient((_) async => http.Response('{"error":"unauthorized"}', 401));
      final res = await fetchLinkConfig(client: client, base: base, deviceId: 'd', key: 'k');
      expect(res, isA<LinkFetchDenied>());
    });

    test('maps other status codes to unavailable', () async {
      final client = MockClient((_) async => http.Response('nope', 503));
      final res = await fetchLinkConfig(client: client, base: base, deviceId: 'd', key: 'k');
      expect(res, isA<LinkFetchUnavailable>());
    });

    test('maps a malformed 200 body to unavailable', () async {
      final client = MockClient((_) async => http.Response('not json', 200));
      final res = await fetchLinkConfig(client: client, base: base, deviceId: 'd', key: 'k');
      expect(res, isA<LinkFetchUnavailable>());
    });

    test('maps a network error to unavailable (never throws)', () async {
      final client = MockClient((_) async => throw http.ClientException('offline'));
      final res = await fetchLinkConfig(client: client, base: base, deviceId: 'd', key: 'k');
      expect(res, isA<LinkFetchUnavailable>());
    });
  });
}
