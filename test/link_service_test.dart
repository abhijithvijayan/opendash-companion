import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/link/link_service.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _okBody =
    '{"v":1,"ttlSec":3600,"rotationId":"cfg-7","transport":"masque","endpoints":["a.example"],"params":{}}';

Future<Prefs> _prefs([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  return Prefs(await SharedPreferences.getInstance());
}

MockClient _never() => MockClient((_) async => throw StateError('should not fetch'));
MockClient _ok() => MockClient((_) async => http.Response(_okBody, 200));
MockClient _down() => MockClient((_) async => http.Response('nope', 503));

LinkService _svc(Prefs p, http.Client c, {int now = 1000000}) => LinkService(
      prefs: p,
      client: c,
      base: Uri.parse('https://link.example'),
      key: 'shared-key',
      deviceId: 'scooter-42',
      now: () => now,
    );

void main() {
  test('returns null and does not fetch when the rider disabled the link', () async {
    final p = await _prefs({'link_for_updates': false});
    expect(await _svc(p, _never()).resolve(normalPathWorks: false), isNull);
  });

  test('returns null and does not fetch when the normal path already works', () async {
    final p = await _prefs();
    expect(await _svc(p, _never()).resolve(normalPathWorks: true), isNull);
  });

  test('returns null when no base/key is configured', () async {
    final p = await _prefs();
    final svc = LinkService(prefs: p, client: _never(), base: null, key: '', deviceId: 'd', now: () => 1);
    expect(await svc.resolve(normalPathWorks: false), isNull);
  });

  test('fetches, caches, and clears failures on success', () async {
    final p = await _prefs();
    final cfg = await _svc(p, _ok()).resolve(normalPathWorks: false);
    expect(cfg, isNotNull);
    expect(cfg!.rotationId, 'cfg-7');
    expect(p.linkConfigJson, isNotNull);
    expect(p.linkFailures, 0);
  });

  test('uses fresh cached config without fetching', () async {
    final p = await _prefs();
    await _svc(p, _ok()).resolve(normalPathWorks: false); // warm the cache
    // Now a client that would throw if called: fresh cache must be reused.
    final again = await _svc(p, _never(), now: 1000000 + 1000).resolve(normalPathWorks: false);
    expect(again!.rotationId, 'cfg-7');
  });

  test('falls back to last-good config and records a failure when the fetch is down', () async {
    final p = await _prefs();
    await _svc(p, _ok()).resolve(normalPathWorks: false); // warm the cache
    // Far future so the cache is stale and a refresh is attempted.
    final stale = 1000000 + 4000 * 1000;
    final cfg = await _svc(p, _down(), now: stale).resolve(normalPathWorks: false);
    expect(cfg, isNotNull, reason: 'outage keeps the link on last-good config');
    expect(cfg!.rotationId, 'cfg-7');
    expect(p.linkFailures, 1);
  });

  test('does not fetch while backing off; serves last-good', () async {
    final p = await _prefs({
      'link_config': '{"rotationId":"old","ttlSec":1,"transport":"masque","endpoints":["x"]}',
      'link_config_at': 1,
      'link_failures': 5,
      'link_last_attempt': 1000000,
    });
    final cfg = await _svc(p, _never(), now: 1000000 + 1000).resolve(normalPathWorks: false);
    expect(cfg!.rotationId, 'old');
  });

  test('configForHandoff provisions config regardless of the phone path', () async {
    final p = await _prefs();
    final cfg = await _svc(p, _ok()).configForHandoff();
    expect(cfg, isNotNull);
    expect(cfg!.rotationId, 'cfg-7');
    expect(p.linkConfigJson, isNotNull);
  });

  test('an empty-endpoints response is the kill switch: returns null', () async {
    final p = await _prefs();
    final killed = MockClient((_) async => http.Response(
          '{"v":1,"ttlSec":3600,"rotationId":"off","transport":"masque","endpoints":[]}',
          200,
        ));
    expect(await _svc(p, killed).resolve(normalPathWorks: false), isNull);
  });
}
