import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart' hide StepState;
import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';
import 'package:opendash_companion/report/app_log.dart';
import 'package:opendash_companion/scooter/memory.dart';
import 'package:opendash_companion/scooter/operations.dart';
import 'package:opendash_companion/state/providers.dart';
import 'package:opendash_companion/ui/low_memory_card.dart';
import 'package:opendash_companion/ui/restart_dialog.dart';

import 'fake_adb.dart';

String _meminfo(int availableKb) => '''
MemTotal:        2867200 kB
MemFree:           81234 kB
MemAvailable:    $availableKb kB
Buffers:            1234 kB
''';

const _dumpsysPss = '''
Applications Memory Usage (in Kilobytes):
Uptime: 123456 Realtime: 123456

Total PSS by process:
    1,153,434K: app.intra (pid 4321 / activities)
      310,000K: system (pid 1000)
      220,500K: in.abhijithvijayan.opendash (pid 2222 / activities)
       90,000K: app.intra:sync (pid 4322)
       80,000K: com.spotify.music (pid 5555)
       60,000K: com.hxmst.otablocker (pid 6666)
       50,000K: com.swiftkey.keyboard (pid 7777)
       40,000K: com.olaelectric.hmiclient (pid 8888)

Total PSS by OOM adjustment:
    1,000,000K: Native
       10,000K: app.intra (pid 9999)
''';

const _dumpsysRss = '''
Total RSS by process:
      900,000K: app.intra (pid 4321 / activities)
      100,000K: com.spotify.music (pid 5555)

Total RSS by OOM adjustment:
''';

const _thirdParty = '''
package:app.intra
package:com.spotify.music
package:in.abhijithvijayan.opendash
package:com.hxmst.otablocker
package:com.swiftkey.keyboard
''';

FakeAdb _scooter({int availableKb = 180 * 1024, String dumpsys = _dumpsysPss, String ime = 'com.swiftkey.keyboard/.Ime'}) => FakeAdb(answers: {
      'cat /proc/meminfo': _meminfo(availableKb),
      'timeout 15 dumpsys meminfo': dumpsys,
      'pm list packages -3': _thirdParty,
      'settings get secure default_input_method': '$ime\n',
      'cmd package resolve-activity': 'priority=0 preferredOrder=0 match=0x108000\nin.abhijithvijayan.opendash/.MainActivity\n',
    });

void main() {
  group('parseMeminfo', () {
    test('kB to MB, and the low and critical lines', () {
      final m = parseMeminfo(_meminfo(180 * 1024))!;
      expect((m.totalMb, m.availableMb, m.low, m.critical), (2800, 180, true, false));
      expect(parseMeminfo(_meminfo(250 * 1024))!.low, isTrue);
      expect(parseMeminfo(_meminfo(251 * 1024))!.low, isFalse);
      expect(parseMeminfo(_meminfo(150 * 1024))!.critical, isTrue);
    });

    test('junk or a missing line is unreadable', () {
      expect(parseMeminfo(''), isNull);
      expect(parseMeminfo('MemTotal: 100 kB\n'), isNull);
    });
  });

  group('parseProcessMemory', () {
    test('sums a package over its processes, only from the by-process section', () {
      final kb = parseProcessMemory(_dumpsysPss);
      expect(kb['app.intra'], 1153434 + 90000);
      expect(kb['system'], 310000);
      expect(kb.containsKey('Native'), isFalse);
    });

    test('newer Android prints RSS', () {
      expect(parseProcessMemory(_dumpsysRss), {'app.intra': 900000, 'com.spotify.music': 100000});
    });

    test('nothing to read', () {
      expect(parseProcessMemory('Applications Memory Usage\n'), isEmpty);
    });
  });

  test('the protected rule', () {
    for (final pkg in [
      'in.abhijithvijayan.opendash',
      'in.abhijithvijayan.opendash.helper',
      'in.abhijithvijayan.opendash.anything',
      'com.hxmst.otablocker',
      'com.olaelectric.hmiclient',
      'com.olaelectric.anything',
      'com.ola.maps',
      'com.android.hmiserverapp',
      'android',
      'com.android.settings',
      'com.google.android.gms',
      'com.quectel.service',
    ]) {
      expect(isProtectedPackage(pkg), isTrue, reason: pkg);
    }
    expect(isProtectedPackage('com.swiftkey.keyboard', inputMethod: 'com.swiftkey.keyboard'), isTrue);
    expect(isProtectedPackage('com.other.launcher', home: 'com.other.launcher'), isTrue);
    for (final pkg in ['app.intra', 'com.spotify.music', 'com.swiftkey.keyboard', 'com.google.maps']) {
      expect(isProtectedPackage(pkg, inputMethod: 'x.y', home: 'in.abhijithvijayan.opendash'), isFalse, reason: pkg);
    }
  });

  test('package names', () {
    for (final ok in ['app.intra', 'com.foo_bar.Baz9', 'a.b']) {
      expect(validPackageName(ok), isTrue, reason: ok);
    }
    for (final bad in ['intra', 'com.foo; reboot', 'com..foo', '1com.foo', 'com.foo.', 'com.foo bar', r'com.$(id)', '']) {
      expect(validPackageName(bad), isFalse, reason: bad);
    }
  });

  test('the keyboard and the home app as the scooter says them', () {
    expect(parseInputMethod('com.swiftkey.keyboard/.Ime\n'), 'com.swiftkey.keyboard');
    expect(parseInputMethod('null\n'), isNull);
    expect(parseHomePackage('priority=0 match=0x108000\nin.abhijithvijayan.opendash/.MainActivity\n'), 'in.abhijithvijayan.opendash');
    expect(parseHomePackage('No activity found\n'), isNull);
  });

  test('sizes in rider words', () {
    expect(formatMb(180), '180 MB');
    expect(formatMb(999), '999 MB');
    expect(formatMb(1000), '1.0 GB');
    expect(formatKb(1153434 + 90000), '1.2 GB');
    expect(formatKb(1153434), '1.1 GB');
  });

  group('the apps named', () {
    const calendar = MemoryHog('com.example.calendar', 1258291); // 1.2 GB
    const chrome = MemoryHog('com.example.chrome', 600 * 1024);
    const small = MemoryHog('com.example.small', 149 * 1024 + 1023);
    const edge = MemoryHog('com.example.edge', 150 * 1024);

    test('150 MB or more, protected never, most first', () {
      expect(
        hogsToName([small, chrome, const MemoryHog('com.hxmst.otablocker', 900000), edge, calendar,
            const MemoryHog('in.abhijithvijayan.opendash.helper', 900000), const MemoryHog('com.swiftkey.keyboard', 800000)],
            inputMethod: 'com.swiftkey.keyboard'),
        [calendar, chrome, edge],
      );
      expect(hogsToName([small]), isEmpty);
      expect(const ScooterMemory(MemInfo(totalMb: 2800, availableMb: 180), [chrome, small, calendar]).named, [calendar, chrome]);
    });

    test('one, two, three or more', () {
      expect(hogsLine([calendar]), 'com.example.calendar is using 1.2 GB');
      expect(closeHogsLabel([calendar]), 'Close com.example.calendar');
      expect(hogsLine([calendar, chrome]), 'com.example.calendar 1.2 GB, com.example.chrome 600 MB');
      expect(closeHogsLabel([calendar, chrome]), 'Close both');
      expect(hogsLine([calendar, chrome, edge]), 'com.example.calendar, com.example.chrome and 1 more');
      expect(closeHogsLabel([calendar, chrome, edge]), 'Close 3 apps');
      expect(hogsLine([calendar, chrome, edge, edge, edge]), 'com.example.calendar, com.example.chrome and 3 more');
      expect(closeHogsLabel([calendar, chrome, edge, edge, edge]), 'Close 5 apps');
    });
  });

  group('readScooterMemory', () {
    test('low: the closable apps, most first, nothing protected', () async {
      final m = (await readScooterMemory(_scooter()))!;
      expect(m.low, isTrue);
      expect([for (final h in m.hogs) h.package], ['app.intra', 'com.spotify.music']);
      expect(m.top!.label, 'app.intra');
    });

    test('fine: only /proc/meminfo is read', () async {
      final adb = _scooter(availableKb: 900 * 1024);
      final m = (await readScooterMemory(adb))!;
      expect(m.low, isFalse);
      expect(m.hogs, isEmpty);
      expect(adb.log, ['cat /proc/meminfo']);
    });

    test('unreadable is null', () async {
      expect(await readScooterMemory(FakeAdb()), isNull);
    });

    test('the log line has numbers, never an app', () async {
      final line = describeMemory((await readScooterMemory(_scooter()))!);
      expect(line, 'memory: 180 MB free of 2800 MB (low), top closable app 1214 MB, 1 over 150 MB');
      expect(line.contains('intra'), isFalse);
    });
  });

  group('closeApp', () {
    test('force-stops a closable app', () async {
      final adb = _scooter();
      expect(await closeApp(adb, 'app.intra'), CloseOutcome.closed);
      expect(adb.log.last, 'am force-stop app.intra');
    });

    test('refuses a protected or malformed name, sending nothing', () async {
      for (final pkg in ['in.abhijithvijayan.opendash.helper', 'com.hxmst.otablocker', 'com.android.systemui', 'app.intra; reboot', 'intra']) {
        final adb = _scooter();
        expect(await closeApp(adb, pkg), CloseOutcome.refused, reason: pkg);
        expect(adb.log.where((c) => c.startsWith('am ')), isEmpty, reason: pkg);
      }
    });

    test('refuses the keyboard and home app in use at the tap', () async {
      final adb = _scooter();
      expect(await closeApp(adb, 'com.swiftkey.keyboard'), CloseOutcome.refused);
      expect(adb.log.where((c) => c.startsWith('am ')), isEmpty);
    });

    test('a lost link is a failure', () async {
      final adb = FakeAdb(onShell: (_) => throw const AdbFailure('gone'));
      expect(await closeApp(adb, 'app.intra'), CloseOutcome.failed);
    });

    test('as a restart step: a failed close warns, never names the app', () async {
      final adb = FakeAdb(onShell: (_) => throw const AdbFailure('gone'));
      final op = Operation('Starting OpenDash', [closeAppsStep(adb, ['app.intra'])]);
      final steps = await op.run().last;
      expect(steps.single.state, StepState.warning);
      expect('${steps.single.label} ${steps.single.detail}'.contains('intra'), isFalse);
    });

    test('closes every app named; one failing does not stop the rest', () async {
      final adb = _scooter();
      expect(await closeApps(adb, ['app.intra', 'com.android.settings', 'com.spotify.music']), 2);
      expect(adb.log.where((c) => c.startsWith('am ')), ['am force-stop app.intra', 'am force-stop com.spotify.music']);
    });

    test('as a restart step: all closed is done, one short warns with the count', () async {
      final ok = await Operation('Starting OpenDash', [closeAppsStep(_scooter(), ['app.intra', 'com.spotify.music'])]).run().last;
      expect(ok.single.state, StepState.done);
      final short = await Operation('Starting OpenDash', [closeAppsStep(_scooter(), ['app.intra', 'com.android.settings'])]).run().last;
      expect(short.single.state, StepState.warning);
      expect(short.single.detail, "Couldn't close 1 of the 2 apps. OpenDash restarts anyway.");
    });
  });

  group('restart dialog', () {
    Future<Future<LowMemoryRestart?>> open(WidgetTester t, Future<List<MemoryHog>> hogs) async {
      late Future<LowMemoryRestart?> result;
      await t.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => result = showLowMemoryRestartDialog(context, const MemInfo(totalMb: 2800, availableMb: 180), hogs),
            child: const Text('open'),
          ),
        ),
      ));
      await t.tap(find.text('open'));
      await t.pump();
      await t.pump();
      return result;
    }

    testWidgets('names the app and offers closing it first', (t) async {
      final result = await open(t, Future.value(const [MemoryHog('app.intra', 1153434)]));
      expect(find.textContaining('The scooter is low on memory (180 MB free). app.intra is using 1.1 GB.'), findsOneWidget);
      expect(find.text('Restart anyway'), findsOneWidget);
      await t.tap(find.text('Close app.intra and restart'));
      await t.pumpAndSettle();
      expect([for (final h in (await result)!.close) h.package], ['app.intra']);
    });

    testWidgets('two apps: both named, both closed', (t) async {
      final result = await open(t, Future.value(const [MemoryHog('app.intra', 1258291), MemoryHog('com.spotify.music', 600 * 1024), MemoryHog('com.tiny', 1000)]));
      expect(find.textContaining('(180 MB free). app.intra 1.2 GB, com.spotify.music 600 MB.'), findsOneWidget);
      await t.tap(find.text('Close both and restart'));
      await t.pumpAndSettle();
      expect([for (final h in (await result)!.close) h.package], ['app.intra', 'com.spotify.music']);
    });

    testWidgets('three or more: two named and the rest counted', (t) async {
      final result = await open(t, Future.value([for (var i = 5; i > 0; i--) MemoryHog('com.app$i', i * 200 * 1024)]));
      expect(find.textContaining('(180 MB free). com.app5, com.app4 and 3 more.'), findsOneWidget);
      await t.tap(find.text('Close 5 apps and restart'));
      await t.pumpAndSettle();
      expect((await result)!.close, hasLength(5));
    });

    testWidgets('nothing over 150 MB: restart anyway only', (t) async {
      await open(t, Future.value(const [MemoryHog('app.intra', 100 * 1024)]));
      expect(find.byKey(const ValueKey('low-memory-close-restart')), findsNothing);
      expect(find.textContaining('Restarting the scooter frees it.'), findsOneWidget);
    });

    testWidgets('restart anyway closes nothing', (t) async {
      final result = await open(t, Future.value(const [MemoryHog('app.intra', 1153434)]));
      await t.tap(find.byKey(const ValueKey('low-memory-restart-anyway')));
      await t.pumpAndSettle();
      expect((await result)!.close, isEmpty);
    });

    testWidgets('no app to close, or a failed read: restart anyway only', (t) async {
      await open(t, Future.value(const []));
      expect(find.byKey(const ValueKey('low-memory-close-restart')), findsNothing);
      expect(find.byKey(const ValueKey('low-memory-restart-anyway')), findsOneWidget);
      expect(find.textContaining('Restarting the scooter frees it.'), findsOneWidget);
    });

    testWidgets('cancel', (t) async {
      final result = await open(t, Future.value(const [MemoryHog('app.intra', 1153434)]));
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(await result, isNull);
    });
  });

  group('card', () {
    test('only while memory is low', () {
      const fine = ScooterMemory(MemInfo(totalMb: 2800, availableMb: 900));
      const low = ScooterMemory(MemInfo(totalMb: 2800, availableMb: 180), [MemoryHog('app.intra', 1153434)]);
      const lowNoApp = ScooterMemory(MemInfo(totalMb: 2800, availableMb: 180));
      expect(lowMemoryTitle(null), isNull);
      expect(lowMemoryTitle(fine), isNull);
      expect(lowMemoryTitle(low), 'Scooter memory is low · app.intra is using 1.1 GB');
      expect(lowMemoryTitle(lowNoApp), 'Scooter memory is low · 180 MB free');
      const two = ScooterMemory(MemInfo(totalMb: 2800, availableMb: 180), [MemoryHog('app.intra', 1258291), MemoryHog('com.spotify.music', 600 * 1024)]);
      expect(lowMemoryTitle(two), 'Scooter memory is low · app.intra 1.2 GB, com.spotify.music 600 MB');
      final five = ScooterMemory(const MemInfo(totalMb: 2800, availableMb: 180), [for (var i = 5; i > 0; i--) MemoryHog('com.app$i', i * 200 * 1024)]);
      expect(lowMemoryTitle(five), 'Scooter memory is low · com.app5, com.app4 and 3 more');
      const under = ScooterMemory(MemInfo(totalMb: 2800, availableMb: 180), [MemoryHog('app.intra', 149 * 1024)]);
      expect(lowMemoryTitle(under), 'Scooter memory is low · 180 MB free');
    });

    Future<File> pump(WidgetTester t, FakeAdb adb, {bool active = true}) async {
      final log = File('${Directory.systemTemp.createTempSync('low-memory').path}/c.log');
      await t.pumpWidget(ProviderScope(
        overrides: [
          adbProvider.overrideWithValue(adb),
          appLogProvider.overrideWithValue(AppLog(log)),
        ],
        child: MaterialApp(home: Scaffold(body: LowMemoryCard(active: active))),
      ));
      await t.pump();
      await t.pump();
      return log;
    }

    testWidgets('low: one card, Close re-reads, the log names no app', (t) async {
      var available = 180 * 1024;
      final adb = FakeAdb(
        answers: {
          'timeout 15 dumpsys meminfo': _dumpsysPss,
          'pm list packages -3': _thirdParty,
          'cmd package resolve-activity': 'in.abhijithvijayan.opendash/.MainActivity\n',
        },
        onShell: (cmd) => cmd == 'cat /proc/meminfo' ? ShellReply(output: _meminfo(available), exitCode: 0) : null,
      );
      final log = await pump(t, adb);
      expect(find.text('Scooter memory is low · app.intra is using 1.2 GB'), findsOneWidget);
      available = 900 * 1024;
      await t.tap(find.byKey(const ValueKey('low-memory-close')));
      await t.pump();
      await t.pump();
      expect(adb.log, contains('am force-stop app.intra'));
      expect(find.byKey(const ValueKey('low-memory')), findsNothing);
      final text = log.readAsStringSync();
      expect(text, contains('memory: closed 1 of 1 apps'));
      expect(text, contains('memory: 900 MB free of 2800 MB'));
      expect(text.contains('intra'), isFalse);
    });

    testWidgets('two apps: one tap closes both, then memory is read at once and 2 s later', (t) async {
      const dumpsys = 'Total PSS by process:\n'
          '    1,258,291K: app.intra (pid 4321 / activities)\n'
          '      614,400K: com.spotify.music (pid 5555)\n'
          '       90,000K: com.tiny.app (pid 5556)\n\n';
      var available = 180 * 1024;
      final adb = FakeAdb(
        answers: {
          'timeout 15 dumpsys meminfo': dumpsys,
          'pm list packages -3': 'package:app.intra\npackage:com.spotify.music\npackage:com.tiny.app\n',
          'cmd package resolve-activity': 'in.abhijithvijayan.opendash/.MainActivity\n',
        },
        onShell: (cmd) => cmd == 'cat /proc/meminfo' ? ShellReply(output: _meminfo(available), exitCode: 0) : null,
      );
      final log = await pump(t, adb);
      expect(find.text('Scooter memory is low · app.intra 1.2 GB, com.spotify.music 600 MB'), findsOneWidget);
      expect(find.text('Close both'), findsOneWidget);
      // Android has not reclaimed it yet at the first read.
      available = 200 * 1024;
      await t.tap(find.byKey(const ValueKey('low-memory-close')));
      await t.pump();
      await t.pump();
      final stops = adb.log.where((c) => c.startsWith('am ')).toList();
      expect(stops, ['am force-stop app.intra', 'am force-stop com.spotify.music']);
      final reads = adb.log.where((c) => c == 'cat /proc/meminfo').length;
      expect(reads, 2);
      expect(find.byKey(const ValueKey('low-memory')), findsOneWidget);
      available = 900 * 1024;
      await t.pump(const Duration(seconds: 2));
      await t.pump();
      expect(adb.log.where((c) => c == 'cat /proc/meminfo').length, 3);
      expect(find.byKey(const ValueKey('low-memory')), findsNothing);
      final text = log.readAsStringSync();
      expect(text, contains('memory: closed 2 of 2 apps'));
      expect(text.contains('intra'), isFalse);
      expect(text.contains('spotify'), isFalse);
    });

    testWidgets('fine: nothing at all', (t) async {
      await pump(t, _scooter(availableKb: 900 * 1024));
      expect(find.byKey(const ValueKey('low-memory')), findsNothing);
    });

    testWidgets('inactive (not connected): never reads', (t) async {
      final adb = _scooter();
      await pump(t, adb, active: false);
      await t.pump(const Duration(seconds: 61));
      expect(adb.log, isEmpty);
      expect(find.byKey(const ValueKey('low-memory')), findsNothing);
    });

    testWidgets('reads again only after 30 s', (t) async {
      final adb = _scooter(availableKb: 900 * 1024);
      await pump(t, adb);
      expect(adb.log, ['cat /proc/meminfo']);
      await t.pump(const Duration(seconds: 29));
      expect(adb.log, hasLength(1));
      await t.pump(const Duration(seconds: 1));
      expect(adb.log, hasLength(2));
    });
  });
}
