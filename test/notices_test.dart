import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:opendash_companion/releases/update_worker.dart';
import 'package:opendash_companion/scooter/app_install.dart';
import 'package:opendash_companion/adb/adb_api.g.dart' show ApkInfo;
import 'package:opendash_companion/scooter/app_file.dart' show ApkPiece;
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_bundled.g.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/notices.dart';
import 'package:opendash_companion/state/notices.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart' show prefsProvider;
import 'package:opendash_companion/ui/notice_cards.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';
import 'widget_test.dart' show pumpApp;

CatalogNotice notice(Map<String, Object?> extra, {int order = 0}) =>
    readNotice({'id': 'n$order', 'kind': 'info', 'title': 'T$order', 'body': 'B', 'show': 'phone', 'minVersion': '0.6.0-beta.7', ...extra}, order).notice!;

void main() {
  final now = DateTime(2026, 12, 10, 12);

  group('which notices are for the phone', () {
    test('only phone and both; a dash one never', () {
      expect(phoneNoticeApplies(notice({}), now: now), isTrue);
      expect(phoneNoticeApplies(notice({'show': 'both', 'minVersion': null}), now: now), isTrue);
      expect(phoneNoticeApplies(notice({'show': 'dash', 'minVersion': null}), now: now), isFalse);
      expect(phoneNoticeApplies(notice({'show': null, 'minVersion': null}), now: now), isFalse, reason: 'no show is the dash');
    });

    test('a phone notice\'s versions are OpenDash\'s: not judged here', () {
      final n = notice({'minVersion': '0.9.0', 'maxVersion': '0.9.1'});
      expect(phoneNoticeApplies(n, now: now), isTrue);
      expect(phoneNoticeApplies(n, now: now, scooter: const NoticeScooter(build: 59957)), isTrue);
    });

    test('a both notice is judged against the scooter\'s OpenDash; unknown, only an untargeted one', () {
      final n = notice({'show': 'both', 'minVersion': '0.6.0-beta.7'});
      expect(phoneNoticeApplies(n, now: now), isFalse);
      expect(phoneNoticeApplies(n, now: now, scooter: const NoticeScooter(build: 59956)), isFalse);
      expect(phoneNoticeApplies(n, now: now, scooter: const NoticeScooter(build: 59957)), isTrue);
      final gen = notice({'show': 'both', 'minVersion': null, 'generations': [3]});
      expect(phoneNoticeApplies(gen, now: now), isFalse);
      expect(phoneNoticeApplies(gen, now: now, scooter: const NoticeScooter(build: 60000, generation: 3)), isTrue);
      expect(phoneNoticeApplies(gen, now: now, scooter: const NoticeScooter(build: 60000, generation: 1)), isFalse);
      final fixed = notice({'show': 'both', 'minVersion': null, 'kind': 'update', 'repeat': 'untilVersion', 'fixedIn': '0.6.1'});
      expect(phoneNoticeApplies(fixed, now: now, scooter: const NoticeScooter(build: 60000)), isTrue);
      expect(phoneNoticeApplies(fixed, now: now, scooter: const NoticeScooter(build: 60100)), isFalse);
    });

    test('past its until it is gone; before its from, not yet', () {
      final n = notice({'from': '2026-12-11', 'until': '2026-12-20'});
      expect(phoneNoticeApplies(n, now: now), isFalse);
      expect(phoneNoticeApplies(n, now: DateTime(2026, 12, 15)), isTrue);
      expect(phoneNoticeApplies(n, now: DateTime(2026, 12, 21)), isFalse);
    });

    test('ifFlagged: only while connected to a scooter that has the app', () {
      final n = notice({'ifFlagged': 's1mods', 'action': {'type': 'review', 'label': 'Review'}});
      expect(phoneNoticeApplies(n, now: now), isFalse);
      expect(phoneNoticeApplies(n, now: now, flagged: {}), isFalse);
      expect(phoneNoticeApplies(n, now: now, flagged: {'s1mods'}), isTrue);
    });

    test('the scooter\'s facts from OpenDash\'s answer; a Gen 3\'s 7.x is MoveOS 5', () {
      final s = NoticeScooter.fromStatus(build: 59957, payload: {'gen': '3', 'moveos': '7.1.30'}, beta: true);
      expect((s.build, s.generation, s.moveOs, s.beta), (59957, 3, 5, true));
      expect(NoticeScooter.fromStatus(build: 1, payload: {'gen': '', 'moveos': ''}).generation, isNull);
    });
  });

  group('notifications', () {
    final queue = [notice({}, order: 1), notice({}, order: 2)];

    test('one per notice ever, one a day across all', () {
      expect(noticeToNotify(queue, told: {}, lastAt: null, now: now)?.id, 'n1');
      expect(noticeToNotify(queue, told: {'n1'}, lastAt: null, now: now)?.id, 'n2');
      expect(noticeToNotify(queue, told: {'n1', 'n2'}, lastAt: null, now: now), isNull);
      expect(noticeToNotify(queue, told: {'n1'}, lastAt: now.subtract(const Duration(hours: 23)), now: now), isNull);
      expect(noticeToNotify(queue, told: {'n1'}, lastAt: now.subtract(const Duration(hours: 24)), now: now)?.id, 'n2');
    });

    test('the background check sends one a day, each once, never a handled one, never an ifFlagged one', () async {
      CompanionCatalog.useBundledForTest(_catalogWith([
        {'id': 'a', 'kind': 'info', 'title': 'A', 'body': 'a', 'show': 'phone', 'minVersion': '0.6.0-beta.7'},
        {'id': 'b', 'kind': 'info', 'title': 'B', 'body': 'b', 'show': 'both'},
        {'id': 'c', 'kind': 'info', 'title': 'C', 'body': 'c', 'show': 'phone', 'minVersion': '0.6.0-beta.7', 'ifFlagged': 's1mods'},
        {'id': 'd', 'kind': 'info', 'title': 'D', 'body': 'd'},
      ]));
      addTearDown(_resetCatalog);
      SharedPreferences.setMockInitialValues({'notices_handled': ['b']});
      final prefs = Prefs(await SharedPreferences.getInstance());
      final sent = <String>[];
      var clock = now;
      Future<void> check() => runUpdateCheck(
            prefs: prefs,
            client: MockClient((_) async => http.Response('', 404)),
            notify: (_, _) async {},
            notifyNotice: (id, title, body) async => sent.add(id),
            now: () => clock,
            catalogKey: '',
          );
      await check();
      expect(sent, ['a']);
      clock = now.add(const Duration(hours: 6));
      await check();
      expect(sent, ['a'], reason: 'once ever, and nothing else is due');
      clock = now.add(const Duration(days: 3));
      await check();
      expect(sent, ['a']);
      expect(prefs.noticesTold, ['a']);
    });
  });

  group('handled ids with the scooter', () {
    final all = [
      notice({'show': 'both', 'minVersion': null}, order: 1),
      notice({}, order: 2),
      notice({'show': 'both', 'minVersion': null, 'ifFlagged': 'mods'}, order: 3),
    ];

    test('the dashboard\'s are taken; the phone\'s for both surfaces go to it', () {
      final r = syncHandledNotices(all: all, handled: ['n2', 'n1'], fromScooter: {'x9'}, flagged: {});
      expect(r.handled, ['n2', 'n1', 'x9']);
      expect(r.send, ['n1'], reason: 'n2 is the phone\'s alone');
    });

    test('an ifFlagged one is forgotten once the app is gone, and not taken back from the dashboard', () {
      final r = syncHandledNotices(all: all, handled: ['n3'], fromScooter: {'n3'}, flagged: {});
      expect(r.handled, isEmpty);
      expect(r.forgotten, ['n3']);
      final kept = syncHandledNotices(all: all, handled: ['n3'], fromScooter: {}, flagged: {'mods'});
      expect(kept.handled, ['n3']);
      expect(kept.send, ['n3']);
    });

    test('an OpenDash that writes no file gets nothing', () {
      expect(syncHandledNotices(all: all, handled: ['n1'], fromScooter: null, flagged: {}).send, isEmpty);
    });

    test('only well-formed ids are read', () {
      expect(parseHandledNotices('{"v":1,"handled":["a","B",3,"c.d"]}'), {'a', 'c.d'});
      expect(parseHandledNotices('cat: No such file'), isNull);
    });
  });

  test('the companion APK is refused as the phone app, and the catalogue flags it on the scooter', () {
    final doc = parseCatalog(kBundledCatalogJson)!;
    expect(flaggedFor(doc.flagged, kCompanionPackage, null)?['id'], 'companion-on-scooter');
    final v = decideAppInstall(
      pieces: [const ApkPiece(path: '/x.apk', package: kCompanionPackage)],
      base: _info(kCompanionPackage),
      flagged: doc.flagged,
    );
    expect((v as Refuse).message, kOwnCompanion);
  });

  group('on screen', () {
    const host = '10.1.1.5';
    Map<String, String> scooter({String handled = '', String extra = ''}) => {
          'pm path com.olaelectric.hmiclient': 'package:/x.apk',
          'pm list packages -3': 'package:in.abhijithvijayan.opendash\npackage:org.example.testmod\n$extra',
          'dumpsys package': '    versionCode=59957 minSdk=29\n    versionName=0.6.0-beta.7\n',
          'cat $kOpenDashInbox/accepts.json': '{"v":1,"auto":false,"installed":59957,"skipped":0,"beta":true,"usage":{"payload":{"gen":"1","moveos":"4.6.14"}}}',
          'cat $kOpenDashInbox/$kOpenDashNoticesFile': handled,
        };

    Future<void> connect(WidgetTester t) async {
      await t.enterText(find.byType(TextField), host);
      await t.scrollUntilVisible(
        find.text('Connect'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.ensureVisible(find.text('Connect'));
      await t.tap(find.text('Connect'));
      await t.pumpAndSettle();
    }

    testWidgets('a phone notice: a card on Connect until closed, and Android asked once for notifications', (t) async {
      CompanionCatalog.useBundledForTest(_catalogWith([
        {'id': 'phone-news', 'kind': 'info', 'title': 'Phone news', 'body': 'Hello.', 'show': 'phone', 'minVersion': '0.6.0-beta.7',
          'action': {'type': 'link', 'label': 'Read', 'url': 'https://example.org/news'}},
      ]));
      addTearDown(_resetCatalog);
      final opened = <Uri>[];
      final calls = <String>[];
      await pumpApp(t,
          prefs: {'ack_version': kAckVersion},
          alertsAllowed: false,
          alertCalls: calls,
          extra: [noticeUrlOpenerProvider.overrideWithValue((u) async { opened.add(u); return true; })]);
      expect(find.byKey(const ValueKey('notice-phone-news')), findsOneWidget);
      expect(calls.where((c) => c == 'request'), hasLength(1));
      await t.tap(find.byKey(const ValueKey('notice-action-phone-news')));
      await t.pumpAndSettle();
      expect(opened, [Uri.parse('https://example.org/news')], reason: 'as written, nothing added');
      expect(find.byKey(const ValueKey('notice-phone-news')), findsNothing);
    });

    testWidgets('no second prompt after a no: asked already after the first install', (t) async {
      CompanionCatalog.useBundledForTest(_catalogWith([
        {'id': 'p', 'kind': 'info', 'title': 'P', 'body': 'p', 'show': 'phone', 'minVersion': '0.6.0-beta.7'},
      ]));
      addTearDown(_resetCatalog);
      final calls = <String>[];
      await pumpApp(t, prefs: {'ack_version': kAckVersion, 'notify_asked': true}, alertsAllowed: false, alertCalls: calls);
      expect(find.byKey(const ValueKey('notice-p')), findsOneWidget);
      expect(calls, isEmpty);
      await t.tap(find.byKey(const ValueKey('notice-close-p')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('notice-p')), findsNothing);
    });

    testWidgets('its notification tapped: handled for good, the card stays up in this run until closed', (t) async {
      CompanionCatalog.useBundledForTest(_catalogWith([
        {'id': 'p', 'kind': 'info', 'title': 'P', 'body': 'p', 'show': 'phone', 'minVersion': '0.6.0-beta.7'},
      ]));
      addTearDown(_resetCatalog);
      await pumpApp(t, prefs: {'ack_version': kAckVersion, 'notify_asked': true});
      final c = ProviderScope.containerOf(t.element(find.byType(NoticeCards)));
      await c.read(phoneNoticesProvider.notifier).tapped('p');
      await t.pumpAndSettle();
      expect(c.read(prefsProvider).noticesHandled, ['p']);
      expect(find.byKey(const ValueKey('notice-p')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('notice-close-p')));
      await t.pumpAndSettle();
      expect(find.byKey(const ValueKey('notice-p')), findsNothing);
    });

    testWidgets('a both notice handled on the dash is not shown here; one closed here goes to the dash', (t) async {
      CompanionCatalog.useBundledForTest(_catalogWith([
        {'id': 'both-a', 'kind': 'info', 'title': 'Both A', 'body': 'a', 'show': 'both'},
        {'id': 'both-b', 'kind': 'info', 'title': 'Both B', 'body': 'b', 'show': 'both'},
      ]));
      addTearDown(_resetCatalog);
      final adb = FakeAdb(answers: scooter(handled: '{"v":1,"handled":["both-a"]}'));
      await pumpApp(t, prefs: {'ack_version': kAckVersion, 'notices_handled': ['both-b']}, adb: adb);
      expect(find.byKey(const ValueKey('notice-both-a')), findsOneWidget, reason: 'not connected yet');
      await connect(t);
      expect(find.byKey(const ValueKey('notice-both-a')), findsNothing);
      // The file is written on the phone first: real IO.
      for (var i = 0; i < 40 && !adb.log.any((c) => c.contains('LOOK_INBOX')); i++) {
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await t.pump();
      }
      await t.pumpAndSettle();
      final sent = adb.pushedBytes['$kOpenDashInbox/$kCompanionNoticesFile.part'];
      expect(jsonDecode(utf8.decode(sent!)), {'v': 1, 'handled': ['both-a', 'both-b']});
      expect(adb.log.any((c) => c.contains('LOOK_INBOX')), isTrue);
    });

    testWidgets('ifFlagged: on the scooter screen with the app there; Review opens Apps on the app and its Remove', (t) async {
      final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
      CompanionCatalog.useBundledForTest(jsonEncode({
        ...doc,
        'flagged': [
          {'id': 'test-mod', 'name': 'Test Mod', 'reason': 'Not from OpenDash.', 'packagePrefixes': ['org.example.testmod']},
        ],
        'notices': [
          {'id': 'mod-here', 'kind': 'warning', 'title': 'Test Mod is on your scooter', 'body': 'Remove it.', 'show': 'both',
            'ifFlagged': 'test-mod', 'action': {'type': 'review', 'label': 'Review'}},
        ],
      }));
      addTearDown(_resetCatalog);
      await pumpApp(t, prefs: {'ack_version': kAckVersion}, adb: FakeAdb(answers: scooter()));
      expect(find.byKey(const ValueKey('notice-mod-here')), findsNothing, reason: 'unknown until connected');
      await connect(t);
      expect(find.byKey(const ValueKey('notice-mod-here')), findsOneWidget);
      await t.tap(find.byKey(const ValueKey('notice-action-mod-here')));
      await t.pumpAndSettle();
      final tile = find.byKey(const ValueKey('other-app-org.example.testmod'));
      expect(tile.hitTestable(), findsOneWidget, reason: 'scrolled into view');
      expect(find.descendant(of: tile, matching: find.text('Remove')).hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('notice-mod-here')), findsNothing);
    });
  });
}

String _catalogWith(List<Map<String, Object?>> notices) {
  final doc = jsonDecode(File('test/fixtures/catalog/bundled.json').readAsStringSync()) as Map<String, Object?>;
  return jsonEncode({...doc, 'notices': notices});
}

void _resetCatalog() => CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync());

ApkInfo _info(String pkg) => ApkInfo(packageName: pkg, versionCode: 1, versionName: '1', certSha256: const ['ab']);
