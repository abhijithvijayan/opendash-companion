import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/community_nudge.dart';
import 'package:opendash_companion/ui/report_actions.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The card under the steps after OpenDash is installed: one tap to the
/// community, a few times at most, and never again once it has been opened.
void main() {
  late Prefs prefs;
  final opened = <String>[];
  Finder k(String id) => find.byKey(ValueKey(id));

  const links = {
    'telegram': 'https://t.me/opendash_official',
    'youtube': 'https://www.youtube.com/@PracticalOverkill',
    'instagram': 'https://www.instagram.com/practical.overkill',
  };
  final frozen = File('test/fixtures/catalog/bundled.json').readAsStringSync();
  tearDown(() => CompanionCatalog.useBundledForTest(frozen));

  setUp(() async {
    CompanionCatalog.useBundledForTest(jsonEncode({...jsonDecode(frozen) as Map<String, dynamic>, 'links': links}));
    SharedPreferences.setMockInitialValues({});
    prefs = Prefs(await SharedPreferences.getInstance());
    opened.clear();
  });

  Future<void> show(WidgetTester t) async {
    await t.pumpWidget(const SizedBox.shrink());
    await t.pumpWidget(ProviderScope(
      overrides: [
        prefsProvider.overrideWithValue(prefs),
        appLogProvider.overrideWithValue(AppLog(File('${Directory.systemTemp.createTempSync('nudge').path}/c.log'))),
        urlOpenerProvider.overrideWithValue((u) async {
          opened.add(u.toString());
          return true;
        }),
      ],
      child: const MaterialApp(home: Scaffold(body: CommunityNudge())),
    ));
    await t.pump();
  }

  testWidgets('each place is one tap away, the community first', (t) async {
    await show(t);
    expect(find.text('Join the community'), findsOneWidget);
    await t.tap(k('community-nudge-youtube'));
    await t.tap(k('community-nudge-instagram'));
    await t.pump();
    expect(opened, [links['youtube'], links['instagram']]);
    expect(prefs.communityOpened, isFalse, reason: 'a feed is not the community');
    await t.tap(k('community-nudge-telegram'));
    await t.pump();
    expect(opened.last, links['telegram']);
    expect(prefs.communityOpened, isTrue);
  });

  testWidgets('not again once the community has been opened', (t) async {
    await show(t);
    await t.tap(k('community-nudge-telegram'));
    await t.pump();
    await show(t);
    expect(k('community-nudge'), findsNothing);
  });

  testWidgets('a list that names no community still offers the feeds, under their own words', (t) async {
    CompanionCatalog.useBundledForTest(frozen);
    await show(t);
    expect(k('community-nudge-telegram'), findsNothing);
    expect(find.text('Follow OpenDash'), findsOneWidget);
    expect(k('community-nudge-youtube'), findsOneWidget);
  });

  testWidgets('left alone, it is shown after three installs and then no more', (t) async {
    for (var i = 0; i < Prefs.communityNudgeLimit; i++) {
      await show(t);
      expect(k('community-nudge'), findsOneWidget, reason: 'install ${i + 1}');
      await t.pump();
      expect(prefs.communityNudges, i + 1, reason: 'counted once a screen, whatever rebuilds it');
    }
    await show(t);
    expect(k('community-nudge'), findsNothing);
  });
}
