import 'dart:async';
import 'dart:io';

import 'package:archive/archive_io.dart';

import '../adb/adb.dart';
import 'apk_signer.dart';
import 'ids.dart';
import 'operations.dart';

/// OpenDash Helper rides inside every OpenDash APK, signed with OpenDash's key.
const kHelperAsset = 'assets/helper/helper.apk';

/// How long the helper is told a push and install of OpenDash may take
/// before it says the update did not finish.
const kHelperExpectMs = 180000;

const kHelperNotBundled = 'This OpenDash carries no helper.';
const kHelperInstallFailed = "Couldn't install OpenDash Helper. OpenDash offers it when it starts.";
/// How often its service is put on the list before giving up, and the wait between.
const kHelperOnTries = 4;
Duration helperOnAgainAfter = const Duration(seconds: 1);

const kHelperNotOn = "Couldn't switch on OpenDash Helper. OpenDash offers it when it starts.";
const kHelperNotRemoved = "Couldn't remove OpenDash Helper. Uninstall it in Android's settings, Apps.";

/// Writes the helper carried by the APK at [apkPath] into [dir]; null when
/// the APK carries none (a release from before the helper) or can't be read
/// as one, which the install of OpenDash itself then reports.
Future<String?> extractHelper(String apkPath, Directory dir) async {
  InputFileStream? input;
  try {
    input = InputFileStream(apkPath);
    final entry = ZipDecoder().decodeStream(input).findFile(kHelperAsset);
    if (entry == null || !entry.isFile) return null;
    final path = '${dir.path}/helper.apk';
    final out = OutputFileStream(path);
    try {
      entry.writeContent(out);
    } finally {
      await out.close();
    }
    return path;
  } catch (_) {
    return null;
  } finally {
    await input?.close();
  }
}

bool _isHelper(String entry) => entry.split('/').first == kHelperPackage;

List<String> _entries(String setting) {
  final v = setting.trim();
  if (v.isEmpty || v == 'null') return const [];
  return [for (final e in v.split(':')) if (e.isNotEmpty) e];
}

/// `enabled_accessibility_services` with the helper's service added after
/// whatever else is on it; null when it is on it already.
String? withHelperService(String setting) {
  final entries = _entries(setting);
  if (entries.any(_isHelper)) return null;
  return [...entries, kHelperService].join(':');
}

/// `enabled_accessibility_services` without the helper's entries, every
/// other app's left as it was; null when the helper is not on it.
String? withoutHelperService(String setting) {
  final entries = _entries(setting);
  if (!entries.any(_isHelper)) return null;
  return entries.where((e) => !_isHelper(e)).join(':');
}

/// Tells the helper what is happening to OpenDash. Only the shell can send
/// this; a helper that is not there, or a link that is gone, changes nothing.
Future<void> tellHelper(Adb adb, String phase, {int? expectMs}) async {
  try {
    await adb
        .shell(
          'am broadcast -a $kHelperUpdating -n $kHelperReceiver --es phase $phase'
          '${expectMs == null ? '' : ' --el expect_ms $expectMs'}',
        )
        .timeout(const Duration(seconds: 10));
  } catch (_) {}
}

/// Installs the helper carried by OpenDash's APK and switches its service on,
/// before OpenDash is stopped, so the helper that says "Updating the
/// dashboard" is the new one. Never fails an install: OpenDash offers the
/// helper itself when it starts.
(OpStep, StepAction) helperInstallStep(Adb adb, String Function() apkPath) => (
  OpStep('helper', 'Install OpenDash Helper'),
  (step, changed) async {
    final dir = await Directory.systemTemp.createTemp('opendash-helper-');
    try {
      final helper = await extractHelper(apkPath(), dir);
      if (helper == null) {
        step.detail = kHelperNotBundled;
        changed();
        return;
      }
      try {
        // A helper signed by someone else can't be updated over: Android
        // refuses the key change. It goes first, so the one that comes with
        // this OpenDash (and links to it by OpenDash's key) takes its place.
        final want = fileSigners(helper);
        final have = await installedSigners(adb.shell, kHelperPackage);
        if (want != null && have != null && have.isNotEmpty && !have.any(want.contains)) {
          await adb.shell('pm uninstall $kHelperPackage');
          step.detail = 'Replaced a helper that was signed by someone else';
          changed();
        }
        await adb.install(helper, const ['-r']);
      } catch (e) {
        step.cause = e is AdbFailure ? e.cause : '$e';
        throw const StepWarning(kHelperInstallFailed);
      }
      try {
        // Android takes an updated app's service off the list as it finishes
        // the update, which can be just after it was put there: it reads as
        // not kept, and stays once put back (owner, 2026-12-25).
        for (var i = 0; ; i++) {
          final current = await adb.shell('settings get secure enabled_accessibility_services');
          if (current.exitCode != 0) throw const StepWarning(kHelperNotOn);
          final next = withHelperService(current.output);
          if (next != null) {
            await adb.shell("settings put secure enabled_accessibility_services '$next'");
          }
          await adb.shell('settings put secure accessibility_enabled 1');
          final after = await adb.shell('settings get secure enabled_accessibility_services');
          if (withHelperService(after.output) == null) break;
          if (i == kHelperOnTries - 1) throw const StepWarning(kHelperNotOn);
          await Future<void>.delayed(helperOnAgainAfter);
        }
      } on StepWarning {
        rethrow;
      } catch (e) {
        step.cause = e is AdbFailure ? e.cause : '$e';
        throw const StepWarning(kHelperNotOn);
      }
    } finally {
      await dir.delete(recursive: true).catchError((_) => dir);
    }
  },
);

/// Takes the helper's service off Android's list, leaving every other app's,
/// then uninstalls the helper. It goes before OpenDash, so it never sees
/// OpenDash vanish and offers a way back to it.
(OpStep, StepAction) helperRemoveStep(Adb adb) => (
  OpStep('helper', 'Remove OpenDash Helper'),
  (step, changed) async {
    try {
      final current = await adb.shell('settings get secure enabled_accessibility_services');
      final next = current.exitCode == 0 ? withoutHelperService(current.output) : null;
      if (next != null) {
        await adb.shell(
          next.isEmpty
              ? 'settings delete secure enabled_accessibility_services'
              : "settings put secure enabled_accessibility_services '$next'",
        );
      }
      if (!(await adb.shell('pm path $kHelperPackage')).output.contains('package:')) return;
      final r = await adb.shell('pm uninstall $kHelperPackage');
      if (!r.output.contains('Success')) throw StateError(r.output.trim());
    } catch (e) {
      step.cause = e is AdbFailure ? e.cause : '$e';
      throw const StepWarning(kHelperNotRemoved);
    }
  },
);
