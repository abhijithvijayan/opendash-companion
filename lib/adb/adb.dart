import 'package:flutter/services.dart';

import '../scooter/ids.dart';
import 'adb_api.g.dart';

/// [unauthorized] only when adbd itself refused this phone's key. An adbd
/// that answers the network but not adb (a scooter still starting) is [busy].
enum ConnectOutcome { ok, unauthorized, unreachable, busy }

enum ProvisionOutcome { ok, unimplemented, unreachable, failed }

/// The connection broke or was never there; [message] is for the rider.
class AdbFailure implements Exception {
  const AdbFailure(this.message, {this.cause, this.linkWasUp = true});
  final String message;

  /// What the adb layer said, for the app's log. Never shown.
  final String? cause;

  /// False when there was no connection to lose: nothing was sent.
  final bool linkWasUp;
  @override
  String toString() => message;
}

/// The installer refused the APK; [raw] is its text (`Failure [INSTALL_…]`).
class InstallFailure implements Exception {
  const InstallFailure(this.raw);
  final String raw;
  @override
  String toString() => raw;
}

/// Why [Adb.copyLog] gave up on a file. The connection is still there.
enum LogCopyEnd {
  /// Nothing came for half a minute.
  stalled,

  /// What came was not one whole gzip stream.
  badGzip,
  cancelled,
}

class LogCopyStopped implements Exception {
  const LogCopyStopped(this.why, [this.detail]);
  final LogCopyEnd why;
  final String? detail;
  @override
  String toString() => 'log copy ${why.name}${detail == null ? '' : ': $detail'}';
}

abstract class Adb {
  Future<ConnectOutcome> connect(String host);

  /// [connect] with nobody watching: [ConnectOutcome.ok] only when the
  /// scooter already allows this phone's key, and never anything that would
  /// make it ask the rider to.
  Future<ConnectOutcome> connectKnown(String host);

  /// How the last [connect] reached its outcome, for the app's log.
  String? get connectDetail;

  /// Called when a running [connect] has found the scooter and signs in.
  set onSigningIn(void Function()? f);

  /// For a scooter that refused this phone's key and can't be set up: has it
  /// show its own prompt, and waits a few seconds. True when it let us in.
  Future<bool> askToAllow(String host);

  /// Returns the outcome and the scooter's prior mode (when the native side reports one).
  Future<(ProvisionOutcome, String?)> provision(String host);
  Future<ProvisionOutcome> setScooterMode(String host, String mode);
  Future<ShellReply> shell(String cmd);
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress});

  /// The pieces of a split app in one install session; progress over all of them.
  Future<void> installMultiple(List<String> apkPaths, List<String> options, {void Function(int sent, int total)? onProgress});
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress});
  Future<void> pull(String remotePath, String localPath);

  /// Copies a log to the phone and answers its size there; [onBytes] says how
  /// much has come. With [gzip], a line that writes the file to its output
  /// compressed, that comes over and is unpacked and checked. Throws
  /// [LogCopyStopped] when it was given up on, [AdbFailure] on a lost link.
  Future<int> copyLog(String remotePath, String localPath, {String? gzip, void Function(int bytes)? onBytes});

  /// Stops [copyLog] without dropping the connection.
  Future<void> cancelLog();

  /// Abort an in-flight [push]/[install] without dropping the connection.
  Future<void> cancelTransfer();
  Future<void> disconnect();
}

class PigeonAdb implements Adb, AdbEvents {
  PigeonAdb({AdbHostApi? api}) : api = api ?? AdbHostApi() {
    AdbEvents.setUp(this);
  }

  final AdbHostApi api;
  void Function(int sent, int total)? _onProgress;
  void Function(int bytes)? _onLogBytes;
  void Function()? _onSigningIn;

  @override
  set onSigningIn(void Function()? f) => _onSigningIn = f;

  @override
  String? connectDetail;

  @override
  Future<ConnectOutcome> connect(String host) async {
    final reply = await api.connect(host, kAdbPort);
    connectDetail = reply.detail;
    return switch (reply.outcome) {
      'ok' => ConnectOutcome.ok,
      'unauthorized' => ConnectOutcome.unauthorized,
      'busy' => ConnectOutcome.busy,
      _ => ConnectOutcome.unreachable,
    };
  }

  @override
  Future<bool> askToAllow(String host) => api.askToAllow(host, kAdbPort);

  @override
  Future<ConnectOutcome> connectKnown(String host) async {
    final reply = await api.connectKnown(host, kAdbPort);
    connectDetail = reply.detail;
    return switch (reply.outcome) {
      'ok' => ConnectOutcome.ok,
      'unauthorized' => ConnectOutcome.unauthorized,
      'busy' => ConnectOutcome.busy,
      _ => ConnectOutcome.unreachable,
    };
  }

  @override
  Future<(ProvisionOutcome, String?)> provision(String host) async {
    final reply = await api.provision(host);
    final outcome = switch (reply.outcome) {
      'ok' => ProvisionOutcome.ok,
      'unimplemented' => ProvisionOutcome.unimplemented,
      'unreachable' => ProvisionOutcome.unreachable,
      _ => ProvisionOutcome.failed,
    };
    return (outcome, reply.detail);
  }

  @override
  Future<ProvisionOutcome> setScooterMode(String host, String mode) async {
    final reply = await api.setScooterMode(host, mode);
    return switch (reply.outcome) {
      'ok' => ProvisionOutcome.ok,
      'unimplemented' => ProvisionOutcome.unimplemented,
      'unreachable' => ProvisionOutcome.unreachable,
      _ => ProvisionOutcome.failed,
    };
  }

  @override
  Future<ShellReply> shell(String cmd) async {
    try {
      return await api.shell(cmd);
    } on PlatformException catch (e) {
      throw _failure(e);
    }
  }

  @override
  Future<void> install(String apkPath, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    _onProgress = onProgress;
    try {
      await api.install(apkPath, options);
    } on PlatformException catch (e) {
      if (e.code == 'install_failed') throw InstallFailure(e.message ?? '');
      throw _failure(e);
    } finally {
      _onProgress = null;
    }
  }

  @override
  Future<void> installMultiple(List<String> apkPaths, List<String> options, {void Function(int sent, int total)? onProgress}) async {
    _onProgress = onProgress;
    try {
      await api.installMultiple(apkPaths, options);
    } on PlatformException catch (e) {
      if (e.code == 'install_failed') throw InstallFailure(e.message ?? '');
      throw _failure(e);
    } finally {
      _onProgress = null;
    }
  }

  @override
  Future<void> push(String localPath, String remotePath, {void Function(int sent, int total)? onProgress}) async {
    _onProgress = onProgress;
    try {
      await api.push(localPath, remotePath);
    } on PlatformException catch (e) {
      throw _failure(e);
    } finally {
      _onProgress = null;
    }
  }

  @override
  Future<void> pull(String remotePath, String localPath) async {
    try {
      await api.pull(remotePath, localPath);
    } on PlatformException catch (e) {
      throw _failure(e);
    }
  }

  @override
  Future<int> copyLog(String remotePath, String localPath, {String? gzip, void Function(int bytes)? onBytes}) async {
    _onLogBytes = onBytes;
    try {
      return await api.copyLog(remotePath, localPath, gzip);
    } on PlatformException catch (e) {
      throw switch (e.code) {
        'stalled' => LogCopyStopped(LogCopyEnd.stalled, e.message),
        'bad_gzip' => LogCopyStopped(LogCopyEnd.badGzip, e.message),
        'cancelled' => const LogCopyStopped(LogCopyEnd.cancelled),
        _ => _failure(e),
      };
    } finally {
      _onLogBytes = null;
    }
  }

  @override
  Future<void> cancelLog() => api.cancelLog();

  @override
  Future<void> cancelTransfer() => api.cancelTransfer();

  @override
  Future<void> disconnect() => api.disconnect();

  @override
  void installProgress(int sent, int total) => _onProgress?.call(sent, total);

  @override
  void logProgress(int bytes) => _onLogBytes?.call(bytes);

  @override
  void connectSigningIn() => _onSigningIn?.call();

  AdbFailure _failure(PlatformException e) => e.code == 'not_connected'
      ? const AdbFailure('Not connected to the scooter.', linkWasUp: false)
      : AdbFailure('Lost the connection to the scooter.', cause: '${e.code}: ${e.message}');
}
