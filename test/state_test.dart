import 'dart:async';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/scooter/parse.dart';
import 'package:opendash_companion/state/prefs.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_adb.dart';

/// The waits asked for; none is waited out.
final pauses = <Duration>[];

Future<ProviderContainer> make({Map<String, Object> prefs = const {}, Adb? adb, AppLog? log, Future<String?> Function(String mac)? lookup}) async {
  pauses.clear();
  SharedPreferences.setMockInitialValues(prefs);
  final p = Prefs(await SharedPreferences.getInstance());
  final c = ProviderContainer(overrides: [
    prefsProvider.overrideWithValue(p),
    adbProvider.overrideWithValue(adb ?? FakeAdb(answers: _scooter)),
    pauseProvider.overrideWithValue((d) async => pauses.add(d)),
    if (log != null) appLogProvider.overrideWithValue(log),
    if (lookup != null) macLookupProvider.overrideWithValue(lookup),
  ]);
  addTearDown(c.dispose);
  return c;
}

const _scooter = {
  'pm path com.olaelectric.hmiclient': 'package:/system/priv-app/HMIClient/HMIClient.apk',
  'dumpsys package in.abhijithvijayan.opendash': 'versionCode=2041\nversionName=0.2.1\n',
};

void main() {
  test('actions stay off until the acknowledgement is accepted', () async {
    final c = await make();
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(actionsEnabledProvider), isFalse);
    await c.read(ackProvider.notifier).accept();
    expect(c.read(actionsEnabledProvider), isTrue);
  });

  test('an accepted acknowledgement survives a restart', () async {
    final c = await make(prefs: {'ack_version': kAckVersion});
    expect(c.read(ackProvider), isTrue);
  });

  test('connecting remembers the host with the OpenDash build seen', () async {
    final c = await make();
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    final r = c.read(recentsProvider);
    expect(r.single.host, '10.1.1.5');
    expect(r.single.build, 2041);
    expect(c.read(knownBuildProvider), 2041);
  });

  test('recents keep five, newest first, one per host', () async {
    final c = await make();
    final n = c.read(recentsProvider.notifier);
    for (final h in ['a', 'b', 'c', 'd', 'e', 'f', 'b']) {
      await n.remember(h);
    }
    expect(c.read(recentsProvider).map((r) => r.host), ['b', 'f', 'e', 'd', 'c']);
  });

  test('remembering without a build keeps the old one', () async {
    final c = await make();
    final n = c.read(recentsProvider.notifier);
    await n.remember('a', build: 7);
    await n.remember('a');
    expect(c.read(recentsProvider).single.build, 7);
  });

  test('recents collapse a scooter seen over link-local then IPv4 into one entry, preferring IPv4', () async {
    final c = await make();
    final n = c.read(recentsProvider.notifier);
    await n.remember('fe80::b6ed:d5ff:fe25:2a61%wlan0', mac: 'b4:ed:d5:25:2a:61');
    await n.remember('172.20.10.5', mac: 'b4:ed:d5:25:2a:61');
    final r = c.read(recentsProvider);
    expect(r.length, 1);
    expect(r.single.host, '172.20.10.5');
    expect(r.single.addresses, containsAll(['fe80::b6ed:d5ff:fe25:2a61%wlan0', '172.20.10.5']));
  });

  test('old host-only recents load without data loss', () async {
    final c = await make(prefs: {'recents': '[{"host":"1.2.3.4","build":9,"seen":5}]'});
    final r = c.read(recentsProvider).single;
    expect(r.host, '1.2.3.4');
    expect(r.mac, isNull);
    expect(r.addresses, ['1.2.3.4']);
    expect(r.build, 9);
  });

  test('forget removes a merged entry by one of its addresses', () async {
    final c = await make();
    final n = c.read(recentsProvider.notifier);
    await n.remember('fe80::1%wlan0', mac: 'aa:aa:aa:aa:aa:aa');
    await n.remember('172.20.10.5', mac: 'aa:aa:aa:aa:aa:aa');
    await n.forget('172.20.10.5');
    expect(c.read(recentsProvider), isEmpty);
  });

  test('a prior non-mfg mode is remembered after provisioning', () async {
    final adb = _ProvisionsThenConnects()..provisionDetail = 'cust';
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(prefsProvider).priorScooterMode('10.1.1.5'), 'cust');
  });

  test('an imported-key retry stops on refusal without provisioning', () async {
    final adb = _Scripted([ConnectOutcome.unauthorized]);
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5', skipProvision: true);
    expect(c.read(connectionProvider).outcome, ConnectOutcome.unauthorized);
    expect(adb.connects, 1);
    expect(adb.provisionCalls, 0);
  });

  test('an already-mfg scooter records no prior mode', () async {
    final adb = _ProvisionsThenConnects()..provisionDetail = 'mfg';
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(prefsProvider).priorScooterMode('10.1.1.5'), isNull);
  });

  test('prior mode is stored under device identity, so it survives the address change', () async {
    final adb = _ProvisionsThenConnects()..provisionDetail = 'cust';
    final c = await make(adb: adb);
    // Connect over the link-local; the MAC is derived from it.
    await c.read(connectionProvider.notifier).connect('fe80::b6ed:d5ff:fe25:2a61%wlan0');
    // Stored under the MAC, not the address — so a later IPv4-side lookup finds it.
    expect(c.read(prefsProvider).priorScooterMode('b4:ed:d5:25:2a:61'), 'cust');
  });

  test('a typed MAC connects on the network it answers on, remembered by that MAC', () async {
    final asked = <String>[];
    final scoped = await make(lookup: (mac) async {
      asked.add(mac);
      return 'fe80::b6ed:d5ff:fe25:2a61%ap0';
    });
    await scoped.read(connectionProvider.notifier).connect('B4-ED-D5-25-2A-61');
    expect(asked, ['b4:ed:d5:25:2a:61']);
    expect(scoped.read(connectionProvider).connected, isTrue);
    expect(scoped.read(recentsProvider).single.mac, 'b4:ed:d5:25:2a:61');
  });

  test('a typed MAC nothing answers on says so, and dials nothing', () async {
    final adb = FakeAdb(answers: _scooter);
    final log = AppLog(File('${Directory.systemTemp.createTempSync('state').path}/c.log'));
    final scoped = await make(adb: adb, log: log, lookup: (_) async => null);
    await scoped.read(connectionProvider.notifier).connect('b4:ed:d5:25:2a:61');
    final s = scoped.read(connectionProvider);
    expect(s.outcome, ConnectOutcome.unreachable);
    expect(s.busy, isFalse);
    expect(s.error, contains('MAC address'));
    expect(adb.dials, 0);
    expect(log.read(), contains('connect by MAC: nothing answered'));
    expect(log.read(), isNot(contains('2a:61')));
  });

  test('an unauthorised phone is provisioned and then connects', () async {
    final adb = _ProvisionsThenConnects();
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(connectionProvider).connected, isTrue);
    expect(adb.provisionCalls, 1);
  });

  test('provision unimplemented leaves it unauthorised with the outcome recorded', () async {
    final c = await make(adb: _Refusing()..provisionOutcome = ProvisionOutcome.unimplemented);
    await c.read(ackProvider.notifier).accept();
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    final s = c.read(connectionProvider);
    expect(s.outcome, ConnectOutcome.unauthorized);
    expect(s.provision, ProvisionOutcome.unimplemented);
    expect(c.read(actionsEnabledProvider), isFalse);
  });

  test('provision ok but still not in: tried for half a minute, set up once, and never called unauthorised', () async {
    final adb = _Refusing()..provisionOutcome = ProvisionOutcome.ok;
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    final s = c.read(connectionProvider);
    expect(s.provision, ProvisionOutcome.ok);
    expect(s.connected, isFalse);
    expect(s.outcome, ConnectOutcome.busy, reason: 'unauthorised is what opens the "can\'t be set up from here" screen');
    expect(s.error, contains('Access is set up'));
    expect(adb.provisionCalls, 1);
    expect(pauses.fold(Duration.zero, (a, d) => a + d), const Duration(seconds: 30));
  });

  test('after setting up access the reconnect is tried again while adbd restarts', () async {
    final adb = _Scripted([ConnectOutcome.unauthorized, ConnectOutcome.unauthorized, ConnectOutcome.unreachable, ConnectOutcome.ok]);
    final log = AppLog(File('${Directory.systemTemp.createTempSync('state').path}/c.log'));
    final c = await make(adb: adb, log: log);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(connectionProvider).connected, isTrue);
    expect(adb.provisionCalls, 1);
    expect(pauses, [const Duration(seconds: 1), const Duration(seconds: 2)]);
    expect(log.read(), stringContainsInOrder([
      'connect scooter: unauthorized (probe 1)',
      'provision scooter: ok',
      'reconnect scooter: unauthorized (probe 2)',
      'reconnect scooter: unreachable (probe 3)',
      'reconnect scooter: ok (probe 4)',
    ]));
  });

  test('a scooter that answers the network but not adb is waited for, never set up again', () async {
    final adb = _Scripted([ConnectOutcome.busy, ConnectOutcome.busy, ConnectOutcome.ok]);
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(connectionProvider).connected, isTrue);
    expect(adb.provisionCalls, 0, reason: 'setting up restarts adbd and drops every other adb tool');
    expect(pauses, [const Duration(seconds: 2), const Duration(seconds: 3)]);
  });

  test('a scooter that stays busy ends as not ready, with a way to try again, and is not set up', () async {
    final adb = _Scripted([ConnectOutcome.busy]);
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    final s = c.read(connectionProvider);
    expect(s.outcome, ConnectOutcome.busy);
    expect(s.busy, isFalse);
    expect(s.error, contains("isn't answering yet"));
    expect(adb.provisionCalls, 0);
    expect(adb.connects, 5);
  });

  test('an address that is not there is not waited for', () async {
    final adb = _Scripted([ConnectOutcome.unreachable]);
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(c.read(connectionProvider).outcome, ConnectOutcome.unreachable);
    expect(adb.connects, 1);
    expect(pauses, isEmpty);
  });

  group('a status read', () {
    ShellReply notUp(String cmd) => ShellReply(output: "cmd: Can't find service: package", exitCode: 20);

    test('from a scooter that is still starting is tried again, and reads once it is up', () async {
      var asked = 0;
      final adb = FakeAdb(answers: _scooter, onShell: (cmd) => cmd.startsWith('pm path') && asked++ < 4 ? notUp(cmd) : null);
      final c = await make(adb: adb);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      expect(c.read(connectionProvider).status!.openDashBuild, 2041);
      expect(pauses, [const Duration(seconds: 2), const Duration(seconds: 3)]);
    });

    test('that never gets an answer says the scooter is still starting, never "not an Ola head unit"', () async {
      final log = AppLog(File('${Directory.systemTemp.createTempSync('state').path}/c.log'));
      final adb = FakeAdb(onShell: (cmd) => cmd.startsWith('pm path') ? notUp(cmd) : null);
      final c = await make(adb: adb, log: log);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      final s = c.read(connectionProvider);
      expect(s.status, isNull);
      expect(s.outcome, ConnectOutcome.busy);
      expect(s.error, 'The scooter is still starting. Give it a moment, then reconnect.');
      expect(log.read(), isNot(contains('not an Ola head unit')));
      expect(c.read(recentsProvider), isEmpty, reason: 'nothing was learned about it');
    });

    test('over a lost link says so, with what the adb layer said in the log only', () async {
      final log = AppLog(File('${Directory.systemTemp.createTempSync('state').path}/c.log'));
      final adb = FakeAdb(
        onShell: (cmd) => throw const AdbFailure(
          'Lost the connection to the scooter.',
          cause: 'connection_lost: ConnectException: failed to connect to /10.1.1.5 (port 5555) from /10.1.1.9 (port 40000)',
        ),
      );
      final c = await make(adb: adb, log: log);
      await c.read(connectionProvider.notifier).connect('10.1.1.5');
      final s = c.read(connectionProvider);
      expect(s.outcome, ConnectOutcome.unreachable);
      expect(s.error, 'Lost the connection to the scooter.');
      expect(log.read(), contains('status read failed: Lost the connection to the scooter. [connection_lost: ConnectException: failed to connect to /<address> (port 5555) from /<address> (port 40000)]'));
      expect(log.read(), isNot(contains('10.1.1.9')));
    });
  });

  group('the log never names the scooter\'s address', () {
    final ipv4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b');
    final ipv6 = RegExp(r'[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}');
    final mac = RegExp(r'\b[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}\b');
    void clean(String text) {
      final body = text.split('\n').map((l) => l.length > 25 ? l.substring(25) : l).join('\n'); // past the timestamp
      expect(ipv4.hasMatch(body), isFalse, reason: body);
      expect(ipv6.allMatches(body).where((m) => m[0]!.contains('::') || ':'.allMatches(m[0]!).length >= 3), isEmpty, reason: body);
      expect(mac.hasMatch(body), isFalse, reason: body);
    }

    AppLog newLog() => AppLog(File('${Directory.systemTemp.createTempSync('state').path}/c.log'));

    test('connect, provision and reconnect on IPv4', () async {
      final adb = _Leaky([ConnectOutcome.unauthorized, ConnectOutcome.unreachable, ConnectOutcome.ok])..provisionDetail = 'restarted 192.0.2.7';
      final log = newLog();
      final c = await make(adb: adb, log: log);
      await c.read(connectionProvider.notifier).connect('192.0.2.7');
      expect(log.read(), stringContainsInOrder(['connect scooter: unauthorized', 'provision scooter: ok', 'reconnect scooter: unreachable', 'reconnect scooter: ok']));
      clean(log.read());
    });

    test('a link-local IPv6 scooter, its failure and its come-back', () async {
      final adb = _Leaky([ConnectOutcome.ok, ConnectOutcome.unreachable])..provisionOutcome = ProvisionOutcome.failed;
      final log = newLog();
      final c = await make(adb: adb, log: log);
      final n = c.read(connectionProvider.notifier);
      await n.connect('fe80::200:ff:fe00:1%wlan0');
      adb.throwOn = 1;
      expect(await n.comeBack(() => adb.connects >= 3), isFalse);
      expect(log.read(), stringContainsInOrder(['connect scooter (IPv6): ok', 'waiting for scooter (IPv6) to come back', 'reconnect scooter (IPv6) failed']));
      clean(log.read());
    });

    test('an address typed by hand, and a connect that throws', () async {
      final adb = _Leaky([ConnectOutcome.ok])..throwOn = 0;
      final log = newLog();
      final c = await make(adb: adb, log: log);
      await c.read(connectionProvider.notifier).connect('198.51.100.20', manual: true);
      expect(log.read(), contains('connect manual address failed'));
      expect(c.read(connectionProvider).host, '198.51.100.20', reason: 'the screen still shows the address');
      clean(log.read());
    });
  });

  group('an install waiting for a scooter that restarted', () {
    test('gets back in once it answers, setting up access again when the restart lost the key', () async {
      final adb = _Scripted([
        ConnectOutcome.ok,
        ConnectOutcome.unreachable,
        ConnectOutcome.unreachable,
        ConnectOutcome.busy,
        ConnectOutcome.unauthorized,
        ConnectOutcome.unreachable,
        ConnectOutcome.ok,
      ]);
      final c = await make(adb: adb);
      final n = c.read(connectionProvider.notifier);
      await n.connect('10.1.1.5');
      final before = c.read(connectionProvider);
      expect(await n.comeBack(() => false), isTrue);
      expect(adb.provisionCalls, 1);
      expect(c.read(connectionProvider), same(before), reason: 'the operation refreshes the state when it ends');
    });

    test('gives up after five minutes of tries', () async {
      final adb = _Scripted([ConnectOutcome.ok, ConnectOutcome.unreachable]);
      final c = await make(adb: adb);
      final n = c.read(connectionProvider.notifier);
      await n.connect('10.1.1.5');
      pauses.clear();
      expect(await n.comeBack(() => false), isFalse);
      expect(pauses.fold(Duration.zero, (a, d) => a + d), lessThanOrEqualTo(const Duration(minutes: 5)));
      expect(adb.connects, 1 + 60);
    });

    test('stops when the rider cancels', () async {
      final adb = _Scripted([ConnectOutcome.ok, ConnectOutcome.unreachable]);
      final c = await make(adb: adb);
      final n = c.read(connectionProvider.notifier);
      await n.connect('10.1.1.5');
      expect(await n.comeBack(() => adb.connects >= 4), isFalse);
      expect(adb.connects, 4);
    });

    test('does not keep trying a scooter that cannot be set up', () async {
      final adb = _Scripted([ConnectOutcome.ok, ConnectOutcome.unauthorized])..provisionOutcome = ProvisionOutcome.unimplemented;
      final c = await make(adb: adb);
      final n = c.read(connectionProvider.notifier);
      await n.connect('10.1.1.5');
      expect(await n.comeBack(() => false), isFalse);
      expect(adb.provisionCalls, 1);
    });
  });

  test("the log's entry for an operation has each step's time and what the adb layer said, without addresses", () {
    final steps = [
      OpStep('download', 'Download 0.3.9')
        ..state = StepState.done
        ..took = const Duration(milliseconds: 71940),
      OpStep('install', 'Install OpenDash')
        ..state = StepState.failed
        ..took = const Duration(milliseconds: 61234)
        ..detail = 'Lost the connection to the scooter.'
        ..cause = 'connection_lost: SocketException: Connection reset by 192.168.1.20 fe80::b6ed:d5ff:fe25:2a61%wlan0',
      OpStep('launch', 'Start OpenDash'),
    ];
    expect(describeOperation('Installing OpenDash 0.3.9', steps), '''
operation "Installing OpenDash 0.3.9":
  done    Download 0.3.9 (71.9 s)
  failed  Install OpenDash (61.2 s): Lost the connection to the scooter. [connection_lost: SocketException: Connection reset by <address> <address>]
  waiting Start OpenDash'''.trimLeft());
  });

  test('a timed-out reboot leaves Reconnect available and never refreshes the old session', () async {
    final oldReply = Completer<void>();
    final adb = FakeAdb(answers: _scooter)..beforeShell = (cmd) async {
      if (cmd == 'reboot') await oldReply.future;
    };
    final c = await make(adb: adb);
    final conn = c.read(connectionProvider.notifier);
    await conn.connect('10.1.1.5');
    adb.log.clear();
    await c.read(operationProvider.notifier).start(rebootScooterOps(
      adb, riderVouched: true, check: () async => RestartCheck.unknown, answerWithin: const Duration(milliseconds: 10),
    ));
    expect(adb.log, ['reboot']);
    expect(c.read(connectionProvider).connected, isFalse);
    expect(c.read(connectionProvider).host, '10.1.1.5');
    await conn.connect('10.1.1.5');
    oldReply.complete();
    await pumpEventQueue();
    expect(c.read(connectionProvider).connected, isTrue);
  });

  test('an already-trusted phone never provisions', () async {
    final adb = FakeAdb(answers: _scooter);
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5');
    expect(adb.provisionCalls, 0);
  });

  test('skipping a build is remembered', () async {
    final c = await make();
    await c.read(skippedOpenDashProvider.notifier).skip(2050);
    expect(c.read(skippedOpenDashProvider), 2050);
    expect(c.read(prefsProvider).skippedOpenDash, 2050);
  });

  test('cancelling a running operation aborts the transfer in place and marks it cancelled', () async {
    final adb = _HangingPush();
    final c = await make(adb: adb);
    final n = c.read(operationProvider.notifier);
    final op = Operation('t', [(OpStep('send', 'Send'), (s, ch) => adb.push('/a', '/b'))]);
    final run = n.start(op);
    await pumpEventQueue();
    await n.cancel();
    await run;
    expect(adb.cancelled, isTrue);
    expect(c.read(operationProvider)!.cancelled, isTrue);
    expect(c.read(operationProvider)!.steps.single.state, StepState.cancelled);
  });

  group('normalizeHost', () {
    test('drops the adb port people copy from `adb connect`', () {
      expect(normalizeHost(' 192.168.1.42:5555 '), '192.168.1.42');
      expect(normalizeHost('[fe80::1%wlan0]:5555'), 'fe80::1%wlan0');
    });
    test('leaves plain addresses alone', () {
      expect(normalizeHost('192.168.1.42'), '192.168.1.42');
      expect(normalizeHost('fe80::b20c:9dff:feba:a122%wlan0'), 'fe80::b20c:9dff:feba:a122%wlan0');
    });
  });

  test('connecting to "ip:5555" connects to the ip', () async {
    final adb = _Recording();
    final c = await make(adb: adb);
    await c.read(connectionProvider.notifier).connect('10.1.1.5:5555');
    expect(adb.hosts, ['10.1.1.5']);
  });
}

/// Answers each connect from [script] in turn, the last one for good.
class _Scripted extends FakeAdb {
  _Scripted(this.script) : super(answers: _scooter);
  final List<ConnectOutcome> script;
  int connects = 0;

  @override
  String? get connectDetail => 'probe $connects';

  @override
  Future<ConnectOutcome> connect(String host) async => script[connects++ < script.length ? connects - 1 : script.length - 1];
}

class _Refusing extends FakeAdb {
  @override
  Future<ConnectOutcome> connect(String host) async => ConnectOutcome.unauthorized;
}

/// A push that hangs until the transfer is cancelled, like a real one the rider
/// interrupts. [cancelTransfer] releases it in place — the connection stays up.
class _HangingPush extends FakeAdb {
  final _gate = Completer<void>();
  bool cancelled = false;

  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) => _gate.future;

  @override
  Future<void> cancelTransfer() async {
    cancelled = true;
    if (!_gate.isCompleted) _gate.completeError(const AdbFailure('Cancelled'));
  }
}

class _Recording extends FakeAdb {
  _Recording() : super(answers: _scooter);
  final hosts = <String>[];
  @override
  Future<ConnectOutcome> connect(String host) async {
    hosts.add(host);
    return ConnectOutcome.ok;
  }
}

class _ProvisionsThenConnects extends FakeAdb {
  _ProvisionsThenConnects() : super(answers: _scooter);
  @override
  Future<ConnectOutcome> connect(String host) async =>
      provisionCalls == 0 ? ConnectOutcome.unauthorized : ConnectOutcome.ok;
}

/// Answers from [script], naming addresses in every detail and error.
class _Leaky extends FakeAdb {
  _Leaky(this.script) : super(answers: _scooter);
  final List<ConnectOutcome> script;
  int connects = 0;
  int? throwOn;

  @override
  String? get connectDetail => 'from 192.0.2.99 to fe80::200:ff:fe00:1%wlan0 via 02:00:00:aa:bb:cc';

  @override
  Future<ConnectOutcome> connect(String host) async {
    final i = connects++;
    if (throwOn != null && i >= throwOn!) throw SocketException('No route to host', address: InternetAddress('192.0.2.7'));
    return script[i < script.length ? i : script.length - 1];
  }
}

