import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<Prefs> _prefs([Map<String, Object> initial = const {}]) async {
  SharedPreferences.setMockInitialValues(initial);
  return Prefs(await SharedPreferences.getInstance());
}

void main() {
  test('linkForUpdates defaults to on and can be turned off', () async {
    final p = await _prefs();
    expect(p.linkForUpdates, isTrue);
    await p.setLinkForUpdates(false);
    expect(p.linkForUpdates, isFalse);
  });

  test('link config is cached with its fetch time', () async {
    final p = await _prefs();
    expect(p.linkConfigJson, isNull);
    expect(p.linkConfigAt, 0);
    await p.saveLinkConfig('{"rotationId":"r"}', 1234);
    expect(p.linkConfigJson, '{"rotationId":"r"}');
    expect(p.linkConfigAt, 1234);
  });

  test('a failure increments the counter; a success clears it', () async {
    final p = await _prefs();
    expect(p.linkFailures, 0);
    await p.recordLinkAttempt(ok: false, atMs: 100);
    await p.recordLinkAttempt(ok: false, atMs: 200);
    expect(p.linkFailures, 2);
    expect(p.linkLastAttempt, 200);
    await p.recordLinkAttempt(ok: true, atMs: 300);
    expect(p.linkFailures, 0);
    expect(p.linkLastAttempt, 300);
  });
}
