import 'dart:convert';
import 'dart:io';

import 'package:cryptography/cryptography.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/ui/report_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'widget_test.dart' show pumpApp;

/// Share OpenDash: the catalogue's `links.project` in Android's share sheet,
/// from About and the home page's bar, and only that it happened in the log.
void main() {
  const dir = 'test/fixtures/catalog';
  final bundledJson = File('$dir/bundled.json').readAsStringSync();
  const bundledPage = 'https://apps.example.org';
  const livePage = 'https://live.example.org';

  String withProject(String json, String page, {int? issued}) {
    final doc = jsonDecode(json) as Map<String, Object?>;
    doc['links'] = {...?(doc['links'] as Map?)?.cast<String, Object?>(), 'project': page};
    if (issued != null) doc['issued'] = issued;
    return jsonEncode(doc);
  }

  /// Signs [json] with the throwaway key beside the fixtures.
  Future<String> sign(String json) async {
    final pem = File('$dir/test_key.pem').readAsLinesSync().where((l) => !l.startsWith('-----')).join();
    final der = base64.decode(pem);
    final pair = await Ed25519().newKeyPairFromSeed(der.sublist(der.length - 32));
    final sig = await Ed25519().sign(utf8.encode(json), keyPair: pair);
    return base64.encode(sig.bytes);
  }

  setUp(() => CompanionCatalog.useBundledForTest(withProject(bundledJson, bundledPage)));
  tearDown(() => CompanionCatalog.useBundledForTest(bundledJson));

  test('one sentence, then the link', () {
    final text = shareProjectText(bundledPage);
    expect(text, endsWith(': $bundledPage'));
    expect(text.split('. ').length, 2);
    expect(text, isNot(contains('Ola')));
  });

  testWidgets('About shares the bundled catalogue\'s page when nothing was fetched', (t) async {
    final share = _Share();
    final logDir = Directory.systemTemp.createTempSync('companion-test');
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, hostApi: share, dir: logDir);
    await t.tap(find.byTooltip('About'));
    await t.pumpAndSettle();
    final row = find.byKey(const ValueKey('about-share-project'));
    await t.scrollUntilVisible(row, 200);
    await t.ensureVisible(row);
    await t.pumpAndSettle();
    await t.tap(row);
    await t.pumpAndSettle();
    expect(share.texts, [shareProjectText(bundledPage)]);
    final log = File('${logDir.path}/companion.log').readAsStringSync();
    expect(log, contains('shared the project link'));
    expect(log, isNot(contains(bundledPage)), reason: 'a count, not what was shared');
  });

  testWidgets('the home bar shares the fetched catalogue\'s page once one is taken', (t) async {
    final live = withProject(bundledJson, livePage, issued: CompanionCatalog.current.issued + 1);
    final sig = await sign(live);
    SharedPreferences.setMockInitialValues({});
    final prefs = Prefs(await SharedPreferences.getInstance());
    final key = File('$dir/test_key.pub.b64').readAsStringSync().trim();
    final doc = await t.runAsync(() => CompanionCatalog.refresh(
          prefs,
          MockClient((r) async => switch (r.url.toString()) {
                kCatalogUrl => http.Response.bytes(utf8.encode(live), 200),
                '$kCatalogUrl.sig' => http.Response(sig, 200),
                _ => http.Response('', 404),
              }),
          publicKey: key,
        ));
    expect(doc?.projectPage, livePage);

    final share = _Share();
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, hostApi: share);
    await t.tap(find.byKey(const ValueKey('connect-share-project')));
    await t.pumpAndSettle();
    expect(share.texts, [shareProjectText(livePage)]);
  });

  testWidgets('a share sheet that fails to open says so', (t) async {
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, hostApi: _Share(fail: true));
    await t.tap(find.byKey(const ValueKey('connect-share-project')));
    await t.pumpAndSettle();
    expect(find.text("Couldn't open sharing."), findsOneWidget);
  });

  testWidgets('with no project page in the catalogue there is nothing to share', (t) async {
    CompanionCatalog.useBundledForTest(bundledJson);
    await pumpApp(t, prefs: {'ack_version': kAckVersion}, hostApi: _Share());
    expect(find.byKey(const ValueKey('connect-share-project')), findsNothing);
  });
}

class _Share extends AdbHostApi {
  _Share({this.fail = false});
  final bool fail;
  final texts = <String>[];
  @override
  Future<void> shareText(String text, String subject) async {
    if (fail) throw Exception('no activity');
    texts.add(text);
  }
}
