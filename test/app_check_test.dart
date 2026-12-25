import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/known_apps.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'apk_signer_test.dart' show fakeApk, toybox;
import 'fake_adb.dart';

const _brave = 'com.brave.browser', _lookalike = 'in.abhijithvijayan.lookalike', _other = 'com.example.mod';

/// A head unit with three apps, that answers the batch line.
class _Scooter extends FakeAdb {
  _Scooter(this.apk)
      : super(answers: {
          'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
          'pm list packages -3': 'package:$_brave\npackage:$_lookalike\npackage:$_other\n',
        });

  Uint8List apk;
  var modified = 1700;
  var path = '/data/app/x';

  /// Awaited before each part of an APK is read.
  Future<void>? reading;
  int get apkReads => log.where((c) => c.endsWith(' | base64')).length;

  @override
  Future<ShellReply> shell(String cmd) async {
    if (cmd.startsWith('for p in ')) {
      log.add(cmd);
      final mark = RegExp(r'@[0-9a-f]{32}').firstMatch(cmd)![0]!;
      final apps = cmd.substring(9, cmd.indexOf(';')).split(' ');
      return ShellReply(
        output: [
          for (final a in apps) '$mark app $a\n$mark apk ${apk.length} $modified $path/$a/base.apk\n$mark ver     versionName=1.0\n$mark end $a',
        ].join('\n'),
        exitCode: 0,
      );
    }
    if (cmd.endsWith(' | base64')) {
      log.add(cmd);
      await reading;
      return toybox(cmd, apk)!;
    }
    return super.shell(cmd);
  }
}

void main() {
  final cert = utf8.encode('a certificate');

  Future<Prefs> prefs() async {
    SharedPreferences.setMockInitialValues({'ack_version': kAckVersion});
    return Prefs(await SharedPreferences.getInstance());
  }

  test('an app is "checking", neither genuine nor refused, until its signer is read', () async {
    final adb = _Scooter(fakeApk(cert));
    final read = await readScooter(adb, prefs: await prefs());
    expect(adb.apkReads, 0, reason: 'connecting does not wait for the APKs');
    expect(read.pending, 2);
    expect(read.status.appsChecked, isFalse);
    final apps = {for (final a in read.status.otherApps) a.package: a};
    expect(apps[_brave]!.checking, isTrue);
    expect(apps[_brave]!.signer, isNull);
    expect(apps[_lookalike]!.signer, isNull);
    expect(apps[_lookalike]!.standing, AppStanding.unchecked);
    expect(apps[_other]!.checking, isFalse, reason: 'there is no key to check it against');

    final done = (await checkApps(adb, read))!;
    expect(done.appsChecked, isTrue);
    expect({for (final a in done.otherApps) a.package: a.signer},
        {_brave: SignerCheck.mismatch, _lookalike: SignerCheck.mismatch, _other: null});
    expect(done.read, same(read.status.read));
  });

  test('an unreadable signer is unchecked, never genuine', () {
    final a = OtherApp(_brave, '1', isOpenDash: false, checking: true, known: knownApps[_brave]).checked(null);
    expect(a.checking, isFalse);
    expect(a.signer, SignerCheck.unchecked);
    final l = OtherApp(_lookalike, '1', isOpenDash: false, checking: true).checked(null);
    expect(l.signer, isNull);
  });

  group('a signer read once is remembered for that very APK', () {
    late _Scooter adb;
    late Prefs p;
    setUp(() async {
      adb = _Scooter(fakeApk(cert));
      p = await prefs();
      await readStatus(adb, prefs: p);
      adb.log.clear();
    });

    test('and nothing is pending the next time', () async {
      final read = await readScooter(adb, prefs: p);
      expect(read.pending, 0);
      expect(adb.apkReads, 0);
      expect(read.status.otherApps.first.signer, SignerCheck.mismatch);
    });

    test('but read again when its path, size or time changed', () async {
      adb.modified++;
      expect((await readScooter(adb, prefs: p)).pending, 2);
      adb
        ..modified -= 1
        ..path = '/data/app/y';
      expect((await readScooter(adb, prefs: p)).pending, 2);
      adb
        ..path = '/data/app/x'
        ..apk = fakeApk(utf8.encode('another certificate, longer'));
      expect((await readScooter(adb, prefs: p)).pending, 2);
    });

    test('a swapped app is judged by what is there now', () async {
      final now = utf8.encode('another certificate, longer');
      adb.apk = fakeApk(now);
      await readStatus(adb, prefs: p);
      final key = '29|/data/app/x/$_brave/base.apk|${adb.apk.length}|1700';
      expect(p.signersOf(key), [sha256.convert(now).toString()]);
    });
  });

  test('only the newest hundred are kept, and a damaged store reads as empty', () async {
    final p = await prefs();
    for (var i = 0; i < 105; i++) {
      await p.rememberSigners('k$i', ['c$i']);
    }
    expect(p.signersOf('k4'), isNull);
    expect(p.signersOf('k5'), ['c5']);
    expect(p.signersOf('k104'), ['c104']);
    SharedPreferences.setMockInitialValues({'apk_signers': 'not json'});
    final broken = Prefs(await SharedPreferences.getInstance());
    expect(broken.signersOf('k5'), isNull);
    await broken.rememberSigners('k5', ['c']);
    expect(broken.signersOf('k5'), ['c']);
  });

  group('behind the connected screen', () {
    late Directory tmp;
    setUp(() async => tmp = await Directory.systemTemp.createTemp('check'));
    tearDown(() async => tmp.delete(recursive: true));

    Future<ProviderContainer> make(Adb adb) async {
      final p = await prefs();
      final c = ProviderContainer(overrides: [
        prefsProvider.overrideWithValue(p),
        adbProvider.overrideWithValue(adb),
        pauseProvider.overrideWithValue((d) async {}),
        appLogProvider.overrideWithValue(AppLog(File('${tmp.path}/a.log'))),
      ]);
      addTearDown(c.dispose);
      return c;
    }

    Future<void> until(bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(done(), isTrue);
    }

    test('the scooter is connected first, then its apps are checked', () async {
      final gate = Completer<void>();
      final adb = _Scooter(fakeApk(cert))..reading = gate.future;
      final c = await make(adb);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      final conn = c.read(connectionProvider);
      expect((conn.connected, conn.busy, conn.status!.appsChecked), (true, false, false));
      expect(c.read(appCheckProvider), (done: 0, total: 2));
      expect(c.read(connectProgressProvider), isNull);
      gate.complete();
      await until(() => c.read(connectionProvider).status!.appsChecked);
      expect(c.read(appCheckProvider), isNull);
      final log = File('${tmp.path}/a.log').readAsStringSync();
      expect(log, contains(RegExp(r'connect steps: finding \d.*reading \d.*apps \d')));
      expect(log, contains('apps checked: 2 in '));
      expect(log, isNot(contains(_lookalike)));
    });

    test('a disconnect while it runs is final', () async {
      final gate = Completer<void>();
      final adb = _Scooter(fakeApk(cert))..reading = gate.future;
      final c = await make(adb);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      await c.read(connectionProvider.notifier).disconnect();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(connectionProvider).connected, isFalse);
      expect(c.read(appCheckProvider), isNull);
    });

    test('held for a transfer, and taken up again after', () async {
      final gate = Completer<void>();
      final adb = _Scooter(fakeApk(cert))..reading = gate.future;
      final c = await make(adb);
      final conn = c.read(connectionProvider.notifier);
      await conn.connect('10.1.1.5');
      conn.holdAppCheck();
      gate.complete();
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(c.read(connectionProvider).status!.appsChecked, isFalse);
      conn.resumeAppCheck();
      await until(() => c.read(connectionProvider).status!.appsChecked);
    });

    test('a connect the rider cancelled does not come back', () async {
      final gate = Completer<void>();
      final adb = _Scooter(fakeApk(cert))..beforeShell = (_) => gate.future;
      final c = await make(adb);
      final running = c.read(connectionProvider.notifier).connect('10.1.1.5');
      await until(() => c.read(connectProgressProvider)?.step == ConnectStep.reading);
      await c.read(connectionProvider.notifier).disconnect();
      expect(c.read(connectProgressProvider), isNull);
      gate.complete();
      await running;
      expect(c.read(connectionProvider).connected, isFalse);
      expect(c.read(connectionProvider).busy, isFalse);
    });

    test('a refused key that cannot be set up asks the scooter to allow this phone', () async {
      var allowed = false;
      final adb = _Scooter(fakeApk(cert))
        ..provisionOutcome = ProvisionOutcome.values.firstWhere((o) => o != ProvisionOutcome.ok)
        ..allowsWhenAsked = true;
      adb.onConnect = (_) {
        final r = allowed ? ConnectOutcome.ok : ConnectOutcome.unauthorized;
        allowed = adb.provisionCalls > 0;
        return r;
      };
      final c = await make(adb);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      expect(adb.asked, 1);
      expect(adb.dials, 2);
    });

    test('one late line keeps a link that still answers; a dead one is dropped', () async {
      final adb = _Scooter(fakeApk(cert));
      final read = await readScooter(adb);
      adb.reading = Completer<void>().future;
      final s = await checkApps(adb, read, timeout: const Duration(milliseconds: 20));
      expect(s!.otherApps.first.signer, SignerCheck.unchecked);
      expect(adb.log, isNot(contains('disconnect')));
      adb.beforeShell = (_) => Completer<void>().future;
      await expectLater(checkApps(adb, read, timeout: const Duration(milliseconds: 20)), throwsA(isA<AdbFailure>()));
    });
  });
}
