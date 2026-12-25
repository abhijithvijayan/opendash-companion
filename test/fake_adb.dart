import 'dart:convert';
import 'dart:io';

import 'package:opendash_companion/adb/adb.dart';
import 'package:opendash_companion/adb/adb_api.g.dart';

/// Records every command; answers a shell line from the first matching prefix.
class FakeAdb implements Adb {
  FakeAdb({Map<String, String>? answers, this.installError, this.installFailures, this.onShell}) : answers = answers ?? {};

  /// How many installs throw [installError] before one goes through; null: all.
  final int? installFailures;
  int _installs = 0;
  bool _installFails() => installError != null && (installFailures == null || _installs++ < installFailures!);

  /// Answers a shell line before [answers] does, when it returns one: for a
  /// command that fails, or whose answer changes.
  final ShellReply? Function(String cmd)? onShell;

  /// Awaited before a shell line is answered: a command that hangs.
  Future<void> Function(String cmd)? beforeShell;

  final Map<String, String> answers;
  final Object? installError;
  final List<String> log = [];
  ProvisionOutcome provisionOutcome = ProvisionOutcome.ok;
  String? provisionDetail;
  int provisionCalls = 0;
  Object? setModeError;

  /// What [connect] answers; ok when unset.
  ConnectOutcome Function(String host)? onConnect;
  int dials = 0;

  @override
  Future<ConnectOutcome> connect(String host) async {
    dials++;
    return onConnect?.call(host) ?? ConnectOutcome.ok;
  }

  /// What [connectKnown] answers, by host; unreachable for any other.
  final Map<String, ConnectOutcome> known = {};

  @override
  Future<ConnectOutcome> connectKnown(String host) async {
    log.add('connectKnown $host');
    return known[host] ?? ConnectOutcome.unreachable;
  }

  @override
  String? get connectDetail => null;

  void Function()? signingIn;

  @override
  set onSigningIn(void Function()? f) => signingIn = f;

  /// Whether the rider allows the phone on the scooter's own prompt.
  bool allowsWhenAsked = false;
  int asked = 0;

  @override
  Future<bool> askToAllow(String host) async {
    asked++;
    return allowsWhenAsked;
  }

  @override
  Future<(ProvisionOutcome, String?)> provision(String host) async {
    provisionCalls++;
    return (provisionOutcome, provisionDetail);
  }

  @override
  Future<ProvisionOutcome> setScooterMode(String host, String mode) async {
    log.add('setScooterMode $host $mode');
    if (setModeError != null) throw setModeError!;
    return ProvisionOutcome.ok;
  }

  @override
  Future<ShellReply> shell(String cmd) async {
    log.add(cmd);
    await beforeShell?.call(cmd);
    final scripted = onShell?.call(cmd);
    if (scripted != null) return scripted;
    for (final e in answers.entries) {
      if (cmd.startsWith(e.key)) return ShellReply(output: e.value, exitCode: 0);
    }
    // An Android 10 head unit unless a test says otherwise.
    if (cmd == 'getprop ro.build.version.sdk') return ShellReply(output: '29\n', exitCode: 0);
    return ShellReply(output: '', exitCode: 0);
  }

  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    log.add('install $apkPath ${options.join(' ')}');
    if (_installFails()) throw installError!;
    onProgress?.call(10, 10);
  }

  @override
  Future<void> installMultiple(List<String> apkPaths, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    log.add('install-multiple ${apkPaths.length} ${options.join(' ')}');
    if (_installFails()) throw installError!;
    onProgress?.call(10, 10);
  }

  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    log.add('push $localPath $remotePath');
    pushed[remotePath] = localPath;
    pushedBytes[remotePath] = File(localPath).readAsBytesSync();
    onProgress?.call(10, 10);
  }

  final pushed = <String, String>{};

  /// What each push carried, read at the time: the local file may be gone after.
  final pushedBytes = <String, List<int>>{};

  /// Remote path -> contents, served by [pull]. A missing path fails like adb does.
  final Map<String, String> files = {};

  @override
  Future<void> pull(String remotePath, String localPath) async {
    log.add('pull $remotePath');
    final c = files[remotePath];
    if (c == null) throw const AdbFailure('Lost the connection to the scooter.');
    await File(localPath).writeAsString(c);
  }

  /// Answers a [copyLog] before [files] does: throws, reports progress, hangs.
  Future<int?> Function(String remotePath, String localPath, String? gzip, void Function(int bytes)? onBytes)? onCopyLog;
  int logCancels = 0;

  @override
  Future<int> copyLog(String remotePath, String localPath, {String? gzip, void Function(int bytes)? onBytes}) async {
    log.add('${gzip == null ? 'pull' : 'gzip'} $remotePath');
    final scripted = await onCopyLog?.call(remotePath, localPath, gzip, onBytes);
    if (scripted != null) return scripted;
    final c = files[remotePath];
    if (c == null) throw const AdbFailure('Lost the connection to the scooter.');
    await File(localPath).writeAsString(c);
    onBytes?.call(c.length);
    return c.length;
  }

  @override
  Future<void> cancelLog() async => logCancels++;

  @override
  Future<void> cancelTransfer() async {}

  @override
  Future<void> disconnect() async {}
}

/// The scooter's shell reading an installed APK the way `installedSigners`
/// does (`tail -c` / `head -c`, base64), from [bytes] on this machine, for
/// the APK at [remotePath]; null for any other line.
ShellReply? installedApkReply(String cmd, String remotePath, List<int> bytes) {
  if (!cmd.contains(remotePath) || !cmd.endsWith('| base64')) return null;
  List<int> out = bytes;
  final tail = RegExp(r'tail -c (\+?)(\d+)').firstMatch(cmd)!;
  final n = int.parse(tail.group(2)!);
  out = tail.group(1) == '+' ? out.sublist(n - 1) : out.sublist(out.length - n < 0 ? 0 : out.length - n);
  final head = RegExp(r'head -c (\d+)').firstMatch(cmd);
  if (head != null) out = out.sublist(0, int.parse(head.group(1)!).clamp(0, out.length));
  return ShellReply(output: base64.encode(out), exitCode: 0);
}
