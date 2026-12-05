import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/scooter/catalog_format.dart';
import 'package:opendash_companion/scooter/ids.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/scooter/theme_handoff.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

const _pending = '$kOpenDashInbox/theme-pending.json';
const _accepts = '$kOpenDashInbox/accepts.json';

class _PushFails extends FakeAdb {
  _PushFails() : super(answers: {'am start': 'Status: ok'});
  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    log.add('push $remotePath');
    throw const AdbFailure('Lost the connection to the scooter.');
  }
}

OpenDashAccepts _accepted({String? theme}) => OpenDashAccepts(
      auto: true,
      installed: 2041,
      skipped: 0,
      usage: theme == null
          ? null
          : {
              'payload': {'theme': theme},
            },
    );

ScooterStatus _status({bool installed = true, String? theme, bool inbox = true, int build = 2041}) => ScooterStatus(
      isOlaHeadUnit: true,
      openDashBuild: installed ? build : null,
      accepts: installed && inbox ? _accepted(theme: theme) : null,
    );

Map<String, Object?> _sent(FakeAdb adb) =>
    jsonDecode(utf8.decode(adb.pushedBytes['$_pending.part']!)) as Map<String, Object?>;

List<String> _ids(List<DashTheme> ts) => [for (final t in ts) t.id];

/// Takes `test/fixtures/catalog/channels.json` as the catalogue in use:
/// Classic, Apex (40000), Nova (beta, 40001), Dusk (withdrawn), Mono
/// (50000) and Odd (a channel no build knows).
Future<void> useChannels() async {
  const dir = 'test/fixtures/catalog';
  SharedPreferences.setMockInitialValues({});
  final prefs = Prefs(await SharedPreferences.getInstance());
  final client = MockClient((r) async => http.Response(
      File(r.url.toString() == kCatalogUrl ? '$dir/channels.json' : '$dir/channels.json.sig').readAsStringSync(), 200));
  final doc = await CompanionCatalog.refresh(prefs, client,
      publicKey: File('$dir/test_key.pub.b64').readAsStringSync().trim());
  expect(doc?.issued, 9);
}

void main() {
  tearDown(CompanionCatalog.resetForTest);

  group('what is sent', () {
    test('Classic is the default, and the bundled copy offers Classic first, Apex beside it', () {
      expect(kDefaultTheme, 'classic');
      expect(_ids(themesOffered(_status(installed: false), beta: false, build: 40000)), ['classic', 'apex']);
      expect(themesOffered(_status(installed: false), beta: false, build: 40000)[1].blurb,
          'Bold, segmented, orange; light by day');
      expect(themeShown(_status(installed: false), null), 'classic');
    });

    test('an installed OpenDash shows the theme it says it uses', () {
      expect(themeShown(_status(theme: 'apex'), null), 'apex');
      expect(themeShown(_status(theme: 'neon'), null), 'classic');
      expect(themeShown(_status(theme: 'apex'), 'classic'), 'classic');
    });

    test('a first install always hands over the pick, so the dashboard does not offer it again', () {
      expect(themeToSend(_status(installed: false), null, beta: false, build: 40000), 'classic');
      expect(themeToSend(_status(installed: false), 'apex', beta: false, build: 40000), 'apex');
    });

    test('an update hands over only a theme the rider changed, never resetting one chosen on the scooter', () {
      expect(themeToSend(_status(theme: 'apex'), null, beta: false, build: 40000), isNull);
      expect(themeToSend(_status(theme: 'apex'), 'apex', beta: false, build: 40000), isNull);
      expect(themeToSend(_status(theme: 'apex'), 'classic', beta: false, build: 40000), 'classic');
      expect(themeToSend(_status(theme: 'classic'), 'apex', beta: false, build: 40000), 'apex');
      expect(themeToSend(_status(), 'apex', beta: false, build: 40000), 'apex');
      expect(themeToSend(_status(), null, beta: false, build: 40000), isNull);
    });

    test('the payload is versioned and says nothing about the rider', () {
      expect(jsonDecode(themePayload('apex')), {'v': 1, 'theme': 'apex', 'from': 'companion'});
    });
  });

  group('from the catalogue', () {
    setUp(useChannels);

    test('a beta theme is offered on the beta channel only', () {
      final s = _status(build: 40001);
      expect(_ids(themesOffered(s, beta: false, build: 40001)), ['classic', 'apex']);
      expect(_ids(themesOffered(s, beta: true, build: 40001)), ['classic', 'apex', 'nova']);
      expect(themeOffered('nova', beta: false, build: 40001), isFalse);
      expect(themeToSend(s, 'nova', beta: false, build: 40001), isNull);
      expect(themeToSend(s, 'nova', beta: true, build: 40001), 'nova');
    });

    test('a withdrawn theme is never listed or sent', () {
      for (final beta in [false, true]) {
        expect(_ids(themesOffered(_status(build: 99999), beta: beta, build: 99999)), isNot(contains('dusk')));
        expect(themeToSend(_status(build: 99999), 'dusk', beta: beta, build: 99999), isNull);
        expect(themeToSend(_status(installed: false), 'dusk', beta: beta, build: 99999), 'classic');
      }
    });

    test('a theme on a channel no build knows is never listed or sent', () {
      expect(_ids(themesOffered(_status(build: 99999), beta: true, build: 99999)), isNot(contains('odd')));
      expect(themeToSend(_status(build: 99999), 'odd', beta: true, build: 99999), isNull);
      expect(themeInUse(_status(theme: 'odd')), isNull);
    });

    test('a theme for a newer OpenDash is hidden, and offered when that build is being installed', () {
      final s = _status(build: 40001);
      expect(_ids(themesOffered(s, beta: false, build: 40001)), isNot(contains('mono')));
      expect(themeToSend(s, 'mono', beta: false, build: 40001), isNull);
      expect(_ids(themesOffered(s, beta: false, build: 50000)), contains('mono'));
      expect(themeToSend(s, 'mono', beta: false, build: 50000), 'mono');
    });

    test("the scooter's theme is always listed, whatever it is now", () {
      expect(_ids(themesOffered(_status(theme: 'nova', build: 40001), beta: false, build: 40001)), ['classic', 'apex', 'nova']);
      expect(_ids(themesOffered(_status(theme: 'dusk', build: 40001), beta: false, build: 40001)), ['classic', 'apex', 'dusk']);
      expect(_ids(themesOffered(_status(theme: 'mono', build: 40001), beta: false, build: 40001)), contains('mono'));
      expect(themeShown(_status(theme: 'nova'), null), 'nova');
      // Kept, not handed over again.
      expect(themeToSend(_status(theme: 'nova', build: 40001), 'nova', beta: false, build: 40001), isNull);
    });

    test('names come from the catalogue', () {
      expect(themeName('nova'), 'Nova');
      expect(themeName('mono'), 'Mono');
    });
  });

  group('in the install', () {
    Future<List<OpStep>> install(FakeAdb adb, ScooterStatus s, String theme, {bool makeHome = true}) =>
        installOps(
          adb,
          '/c/o.apk',
          makeHome: makeHome,
          theme: themeHandoffStep(adb, theme, inboxThere: s.accepts != null, poll: Duration.zero),
        ).run().last;

    test('with OpenDash there, it is left before the start, so OpenDash reads it as it starts', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await install(adb, _status(theme: 'classic'), 'apex');
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'theme', 'launch']);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(_sent(adb), {'v': 1, 'theme': 'apex', 'from': 'companion'});
      expect(
        adb.log,
        containsAllInOrder([
          'am force-stop $kOpenDashPackage',
          'push ${adb.pushed['$_pending.part']} $_pending.part',
          'mv $_pending.part $_pending',
          'am start -a android.intent.action.MAIN -c android.intent.category.HOME',
        ]),
      );
    });

    test('on a first install it waits for OpenDash to make its folder after the start, then leaves it', () async {
      var looks = 0;
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == '[ -f $_accepts ]' ? ShellReply(output: '', exitCode: ++looks < 3 ? 1 : 0) : null,
      );
      final steps = await install(adb, _status(installed: false), 'classic');
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'launch', 'theme']);
      expect(steps.every((s) => s.state == StepState.done), isTrue);
      expect(looks, 3);
      expect(_sent(adb)['theme'], 'classic');
      expect(adb.log.where((c) => c.startsWith('mkdir')), isEmpty, reason: 'never makes OpenDash its folder');
    });

    test('a folder that never comes is a warning, and the install still succeeds', () async {
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd == '[ -f $_accepts ]' ? ShellReply(output: '', exitCode: 1) : null,
      );
      final op = installOps(
        adb,
        '/c/o.apk',
        makeHome: true,
        theme: themeHandoffStep(adb, 'apex', inboxThere: false, poll: Duration.zero),
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.last.id, 'theme');
      expect(steps.last.state, StepState.warning);
      expect(steps.last.detail, contains('Settings'));
      expect(adb.pushed, isEmpty);
    });

    test('a failed write never fails the install, before the start or after it', () async {
      for (final inbox in [true, false]) {
        final adb = _PushFails();
        final op = installOps(
          adb,
          '/c/o.apk',
          makeHome: true,
          theme: themeHandoffStep(adb, 'apex', inboxThere: inbox, poll: Duration.zero),
        );
        final steps = await op.run().last;
        expect(op.failed, isFalse, reason: 'inbox $inbox');
        expect(steps.firstWhere((s) => s.id == 'theme').state, StepState.warning);
        expect(steps.firstWhere((s) => s.id == 'launch').state, StepState.done);
        expect(
          adb.log,
          contains('am start -a android.intent.action.MAIN -c android.intent.category.HOME${inbox ? '' : ' --es $kHandoffExtra theme'}'),
        );
      }
    });

    test('a refused move is a warning too, and the half-written file is removed', () async {
      final adb = FakeAdb(
        answers: {'am start': 'Status: ok'},
        onShell: (cmd) => cmd.startsWith('mv $_pending') ? ShellReply(output: 'denied', exitCode: 1) : null,
      );
      final op = installOps(
        adb,
        '/c/o.apk',
        makeHome: false,
        theme: themeHandoffStep(adb, 'apex', inboxThere: true, poll: Duration.zero),
      );
      final steps = await op.run().last;
      expect(op.failed, isFalse);
      expect(steps.firstWhere((s) => s.id == 'theme').state, StepState.warning);
      expect(adb.log, contains('rm -f $_pending.part'));
    });

    test('without a theme to hand over the install is as it was', () async {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await installOps(adb, '/c/o.apk', makeHome: true).run().last;
      expect([for (final s in steps) s.id], ['screensaver', 'helper', 'stop', 'install', 'home', 'launch']);
    });
  });

  // 2026-11-30: a second stop in the start killed the run Android had
  // started as the home app, as it read the theme; OpenDash started twice
  // and logged no handoff.
  test('for an installed OpenDash: stop it once, leave the theme, then start it without stopping it again', () async {
    for (final viaHome in [true, false]) {
      final adb = FakeAdb(answers: {'am start': 'Status: ok'});
      final steps = await themeOps(adb, 'apex', viaHome: viaHome).run().last;
      expect([for (final s in steps) s.state], everyElement(StepState.done));
      expect(_sent(adb)['theme'], 'apex');
      expect(adb.log.where((c) => c.contains('force-stop')), hasLength(1));
      expect(adb.log.where((c) => c.startsWith('am start')).single, isNot(contains('-S')));
      expect(
        adb.log,
        containsAllInOrder([
          'am force-stop $kOpenDashPackage',
          'mv $_pending.part $_pending',
          viaHome
              ? 'am start -a android.intent.action.MAIN -c android.intent.category.HOME'
              : 'am start -W -n $kOpenDashActivity',
        ]),
      );
    }
  });
}
