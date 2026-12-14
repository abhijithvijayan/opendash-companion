import 'dart:async';

import '../adb/adb.dart';
import 'app_install.dart' show kOtaShieldPackage;
import 'ids.dart';
import 'known_apps.dart';
import 'operations.dart';

/// The same line OpenDash's own memory guard draws: below it Android starts
/// killing apps, OpenDash and its helper among them.
const kLowMemoryMb = 250;
const kCriticalMemoryMb = 150;

class MemInfo {
  const MemInfo({required this.totalMb, required this.availableMb});
  final int totalMb;
  final int availableMb;

  bool get low => availableMb <= kLowMemoryMb;
  bool get critical => availableMb <= kCriticalMemoryMb;
}

/// MemTotal and MemAvailable of `/proc/meminfo`; null when either is missing.
MemInfo? parseMeminfo(String out) {
  int? kb(String key) {
    final m = RegExp('^$key:\\s+(\\d+)\\s*kB', multiLine: true).firstMatch(out);
    return m == null ? null : int.parse(m.group(1)!);
  }

  final total = kb('MemTotal');
  final available = kb('MemAvailable');
  if (total == null || available == null) return null;
  return MemInfo(totalMb: total ~/ 1024, availableMb: available ~/ 1024);
}

/// kB per package from `dumpsys meminfo`'s "Total PSS by process" section,
/// or its "Total RSS by process" one where Android prints no PSS. A process
/// `com.foo:service` counts towards `com.foo`.
Map<String, int> parseProcessMemory(String out) {
  final lines = out.split('\n');
  Map<String, int>? section(String kind) {
    final start = lines.indexWhere((l) => l.trim() == 'Total $kind by process:');
    if (start < 0) return null;
    final line = RegExp(r'^\s*([\d,]+)K: (\S+) \(pid');
    final kb = <String, int>{};
    for (final l in lines.skip(start + 1)) {
      final m = line.firstMatch(l);
      if (m == null) break;
      final pkg = m.group(2)!.split(':').first;
      kb[pkg] = (kb[pkg] ?? 0) + int.parse(m.group(1)!.replaceAll(',', ''));
    }
    return kb;
  }

  return section('PSS') ?? section('RSS') ?? const {};
}

/// Never closed from this app: OpenDash and its helper (and any later app of
/// its), OTA Shield (it keeps firmware updates blocked), the scooter's own
/// software, Android's and Google's, and the keyboard and home app in use.
bool isProtectedPackage(String pkg, {String? inputMethod, String? home}) =>
    pkg.startsWith(kOpenDashPackage) ||
    pkg == kOtaShieldPackage ||
    pkg.startsWith('com.olaelectric.') ||
    pkg.startsWith('com.ola') ||
    pkg == 'com.android.hmiserverapp' ||
    pkg == 'android' ||
    pkg.startsWith('com.android.') ||
    pkg.startsWith('com.google.android.') ||
    isStockPackage(pkg) ||
    pkg == inputMethod ||
    pkg == home;

final _packageName = RegExp(r'^[a-zA-Z][a-zA-Z0-9_]*(\.[a-zA-Z][a-zA-Z0-9_]*)+$');

bool validPackageName(String pkg) => _packageName.hasMatch(pkg);

/// `settings get secure default_input_method`: the keyboard's package.
String? parseInputMethod(String out) {
  final s = out.trim();
  if (s.isEmpty || s == 'null' || !s.contains('/')) return null;
  return s.split('/').first;
}

/// `cmd package resolve-activity --brief … HOME`: the home app's package,
/// from the last line.
String? parseHomePackage(String out) {
  final lines = out.split('\n').map((l) => l.trim()).where((l) => l.isNotEmpty).toList();
  if (lines.isEmpty || !lines.last.contains('/')) return null;
  return lines.last.split('/').first;
}

/// An app the rider installed that may be closed, and what it uses.
class MemoryHog {
  const MemoryHog(this.package, this.kb);
  final String package;
  final int kb;

  /// Its name where this app knows it, else the package name. Never logged.
  String get label => appLabel(package);
}

class ScooterMemory {
  const ScooterMemory(this.info, [this.hogs = const []]);
  final MemInfo info;

  /// Closable apps, most memory first; read only while memory is low.
  final List<MemoryHog> hogs;

  bool get low => info.low;
  MemoryHog? get top => hogs.isEmpty ? null : hogs.first;

  /// The apps named and closed together: see [hogsToName].
  List<MemoryHog> get named => hogsToName(hogs);
}

/// An app is named, and closed, from this much memory: the OpenDash
/// dashboard's line too.
const kHogMb = 150;

/// Every closable app using [kHogMb] or more, most first. Protected apps are
/// never among them.
List<MemoryHog> hogsToName(Iterable<MemoryHog> hogs, {String? inputMethod, String? home}) => [
      for (final h in hogs)
        if (h.kb ~/ 1024 >= kHogMb && !isProtectedPackage(h.package, inputMethod: inputMethod, home: home)) h,
    ]..sort((a, b) => b.kb.compareTo(a.kb));

/// "Calendar is using 1.2 GB", "Calendar 1.2 GB, Chrome 600 MB" or
/// "Calendar, Chrome and 3 more". [named] is not empty.
String hogsLine(List<MemoryHog> named) => switch (named) {
      [final a] => '${a.label} is using ${formatKb(a.kb)}',
      [final a, final b] => '${a.label} ${formatKb(a.kb)}, ${b.label} ${formatKb(b.kb)}',
      _ => '${named[0].label}, ${named[1].label} and ${named.length - 2} more',
    };

/// "Close Calendar", "Close both" or "Close 3 apps". [named] is not empty.
String closeHogsLabel(List<MemoryHog> named) => switch (named.length) {
      1 => 'Close ${named.single.label}',
      2 => 'Close both',
      final n => 'Close $n apps',
    };

/// "180 MB", or "1.1 GB" from 1000 MB up.
String formatMb(int mb) => mb >= 1000 ? '${(mb / 1024).toStringAsFixed(1)} GB' : '$mb MB';

String formatKb(int kb) => formatMb(kb ~/ 1024);

Future<String> _sh(Adb adb, String cmd, Duration within) async => (await adb.shell(cmd).timeout(within)).output;

/// The keyboard and the home app, which are never closed.
Future<({String? inputMethod, String? home})> _inUse(Adb adb) async => (
      inputMethod: parseInputMethod(await _sh(adb, 'settings get secure default_input_method', const Duration(seconds: 4))),
      home: parseHomePackage(await _sh(
        adb,
        'cmd package resolve-activity --brief -c android.intent.category.HOME -a android.intent.action.MAIN',
        const Duration(seconds: 4),
      )),
    );

/// Null when the scooter's answer can't be read. Throws when the link fails.
Future<MemInfo?> readMemInfo(Adb adb) async =>
    parseMeminfo(await _sh(adb, 'cat /proc/meminfo', const Duration(seconds: 4)));

/// The closable apps using memory, most first.
Future<List<MemoryHog>> readMemoryHogs(Adb adb) async {
  final byPackage = parseProcessMemory(await _sh(adb, 'timeout 15 dumpsys meminfo', const Duration(seconds: 18)));
  final installed = {
    for (final l in (await _sh(adb, 'pm list packages -3', const Duration(seconds: 6))).split('\n'))
      if (l.trim().startsWith('package:')) l.trim().substring(8),
  };
  final inUse = await _inUse(adb);
  final hogs = [
    for (final e in byPackage.entries)
      if (installed.contains(e.key) && !isProtectedPackage(e.key, inputMethod: inUse.inputMethod, home: inUse.home))
        MemoryHog(e.key, e.value),
  ]..sort((a, b) => b.kb.compareTo(a.kb));
  return hogs;
}

/// What memory is free, and while it is low, the apps using it. Null when
/// it can't be read.
Future<ScooterMemory?> readScooterMemory(Adb adb) async {
  final info = await readMemInfo(adb);
  if (info == null) return null;
  if (!info.low) return ScooterMemory(info);
  return ScooterMemory(info, await readMemoryHogs(adb));
}

enum CloseOutcome { closed, refused, failed }

/// Force-stops [pkg], only a well-formed name the protected rule allows. The
/// keyboard and the home app are read again here, at the tap.
Future<CloseOutcome> closeApp(Adb adb, String pkg) async {
  if (!validPackageName(pkg) || isProtectedPackage(pkg)) return CloseOutcome.refused;
  try {
    final inUse = await _inUse(adb);
    if (isProtectedPackage(pkg, inputMethod: inUse.inputMethod, home: inUse.home)) return CloseOutcome.refused;
    final r = await adb.shell('am force-stop $pkg').timeout(const Duration(seconds: 10));
    return r.exitCode == 0 ? CloseOutcome.closed : CloseOutcome.failed;
  } on AdbFailure {
    return CloseOutcome.failed;
  } on TimeoutException {
    return CloseOutcome.failed;
  }
}

/// Closes every one of [packages], one after another: one that fails does
/// not stop the rest. How many closed.
Future<int> closeApps(Adb adb, Iterable<String> packages) async {
  var closed = 0;
  for (final pkg in packages) {
    if (await closeApp(adb, pkg) == CloseOutcome.closed) closed++;
  }
  return closed;
}

/// Closes [packages] ahead of a restart. A close that does not go through is
/// a warning: the restart still runs. The label names no app, as it is logged.
(OpStep, StepAction) closeAppsStep(Adb adb, List<String> packages) => (
      OpStep('close-app', packages.length == 1 ? 'Close the app using the most memory' : 'Close the apps using the most memory'),
      (step, changed) async {
        final closed = await closeApps(adb, packages);
        if (closed == packages.length) return;
        throw StepWarning(packages.length == 1
            ? "Couldn't close the app. OpenDash restarts anyway."
            : "Couldn't close ${packages.length - closed} of the ${packages.length} apps. OpenDash restarts anyway.");
      },
    );

/// For the app's log: numbers only, never an app's name.
String describeMemory(ScooterMemory m) =>
    'memory: ${m.info.availableMb} MB free of ${m.info.totalMb} MB'
    '${m.low ? ' (${m.info.critical ? 'critical' : 'low'})' : ''}'
    '${m.top == null ? '' : ', top closable app ${m.top!.kb ~/ 1024} MB'}'
    '${m.low ? ', ${m.named.length} over $kHogMb MB' : ''}';
