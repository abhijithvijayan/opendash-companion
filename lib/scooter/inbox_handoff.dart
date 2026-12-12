import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../adb/adb.dart';
import 'ids.dart';
import 'operations.dart';

const _accepts = '$kOpenDashInbox/accepts.json';

/// The inbox files a theme or picture send leaves for OpenDash to take.
const kPackPendingFile = 'theme-pack-pending.json';
const kPicturePendingFile = 'own-picture-pending.json';

/// How often a first install looks for OpenDash's folder, and for how long
/// (40 s): OpenDash makes it within a second of starting, and covers its
/// screen until the files come (`kHandoffExtra`), so every look saved is
/// time the rider is not kept waiting.
const kInboxPoll = Duration(milliseconds: 250);
const kInboxTries = 160;
const _themeResultPath = '$kOpenDashInbox/theme-handoff-result.json';
const _themeResultPoll = Duration(milliseconds: 500);
/// About 30 s: a busy head unit has taken 23 s to answer a picture.
const _themeResultTries = 60;
final _requestId = RegExp(r'^[0-9a-f]{32}$');
final _receiptSha = RegExp(r'^[0-9a-f]{64}$');
final _receiptUnsafe = RegExp(r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]', unicode: true);

String newThemeRequestId() {
  final random = Random.secure();
  return List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}

class ThemeHandoffReceipt {
  const ThemeHandoffReceipt({required this.kind, required this.items, this.error, this.trial});
  final String kind;
  final List<Map<String, Object?>> items;
  final String? error, trial;

  static ThemeHandoffReceipt? parse(String raw, {required String request}) {
    if (!_requestId.hasMatch(request)) return null;
    try {
      final value = jsonDecode(raw);
      if (value is! Map || value['v'] != 1 || value['request'] != request) return null;
      final kind = value['kind'], items = value['items'];
      if (kind is! String || !const {'packs', 'picture'}.contains(kind) || items is! List || items.length > 12) return null;
      final parsed = <Map<String, Object?>>[];
      for (final item in items) {
        if (item is! Map || item['accepted'] is! bool) return null;
        final key = kind == 'packs' ? item['sha256'] : item['part'];
        if (kind == 'packs' && (key is! String || !_receiptSha.hasMatch(key))) return null;
        if (kind == 'picture' && (key is! String || !const {'dash', 'lock'}.contains(key))) return null;
        final reason = item['reason'];
        parsed.add({
          if (kind == 'packs') 'sha256': key as String else 'part': key as String,
          'accepted': item['accepted'] as bool,
          if (item['state'] is String) 'state': item['state'] as String,
          if (reason is String) 'reason': _cleanReceiptText(reason),
        });
      }
      final error = value['error'], trial = value['trial'];
      if (error != null && error is! String) return null;
      if (trial != null && !const {'started', 'not_started', 'not_requested'}.contains(trial)) return null;
      return ThemeHandoffReceipt(kind: kind, items: parsed, error: error is String ? _cleanReceiptText(error) : null, trial: trial as String?);
    } on FormatException {
      return null;
    }
  }
}

String _cleanReceiptText(String text) => String.fromCharCodes(text.replaceAll(_receiptUnsafe, '').runes.take(180));

/// OpenDash's answer to [request]; null when none came in time. [pending]:
/// the inbox file the request went in. While no answer has come, whether
/// OpenDash has taken that file yet goes to [onTaken] (false: it is still
/// there, as while the scooter is moving or locked; true: OpenDash is
/// checking what it took).
Future<ThemeHandoffReceipt?> waitForThemeHandoffReceipt(Adb adb, String request,
    {bool Function()? cancelled,
    String? pending,
    void Function(bool taken)? onTaken,
    Duration poll = _themeResultPoll,
    int tries = _themeResultTries}) async {
  for (var i = 0; i < tries; i++) {
    if (cancelled?.call() ?? false) throw const StepError('Stopped.');
    try {
      final result = await adb.shell('cat $_themeResultPath');
      if (result.exitCode == 0) {
        final receipt = ThemeHandoffReceipt.parse(result.output, request: request);
        if (receipt != null) return receipt;
      }
      if (pending != null && onTaken != null && i % 4 == 0) {
        onTaken((await adb.shell(_holds(pending, request))).exitCode != 0);
      }
    } catch (_) {
      // A brief ADB interruption should not turn a missing receipt into a refusal.
    }
    if (i + 1 < tries) await Future<void>.delayed(poll);
  }
  return null;
}

/// Exit 0 while the inbox's [file] still holds [request]: OpenDash has not taken it.
String _holds(String file, String request) =>
    "grep -q '\"request\":\"$request\"' $kOpenDashInbox/$file";

/// Takes [request] back out of the inbox's [file] if OpenDash has not taken
/// it yet. True when it was withdrawn; false when OpenDash had it already
/// (or the scooter did not answer).
Future<bool> withdrawPending(Adb adb, String file, String request) async {
  if (!_requestId.hasMatch(request)) return false;
  try {
    final r = await adb
        .shell('${_holds(file, request)} && rm $kOpenDashInbox/$file')
        .timeout(const Duration(seconds: 5));
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// What a stopped send did, for the progress screen.
String stoppedSendNote(String? request, bool withdrawn) => request == null
    ? 'Stopped before anything reached the scooter.'
    : withdrawn
    ? 'Withdrawn: OpenDash had not taken it yet, so nothing changes on the scooter.'
    : 'OpenDash had already taken it and may still install it. Check the scooter screen.';

String? packReceiptProblem(ThemeHandoffReceipt receipt, {required Map<String, String> names, required String? tryIt}) {
  if (receipt.kind != 'packs') return 'OpenDash returned a different theme response. Check the scooter screen.';
  if (receipt.error case final error?) return 'OpenDash could not read the theme: $error';
  final results = {for (final item in receipt.items) item['sha256'] as String: item};
  if (results.length != names.length || !names.keys.every(results.containsKey)) return 'OpenDash returned an incomplete theme response. Check the scooter screen.';
  final refused = [for (final sha in names.keys) if (results[sha]!['accepted'] != true) sha];
  if (refused.isNotEmpty) {
    final sha = refused.first;
    final reason = results[sha]!['reason'] as String?;
    final label = refused.length == 1 ? names[sha]! : '${names[sha]} and ${refused.length - 1} more';
    return 'OpenDash refused $label${reason == null || reason.isEmpty ? '.' : ': $reason'}';
  }
  if (tryIt != null && receipt.trial != 'started') return 'OpenDash accepted ${names[tryIt] ?? 'the theme'}, but could not start its trial. Stop and unlock the scooter, then choose it in Settings → Display.';
  return null;
}

String? pictureReceiptProblem(ThemeHandoffReceipt receipt, {required List<String> parts}) {
  if (receipt.kind != 'picture') return 'OpenDash returned a different picture response. Check the scooter screen.';
  if (receipt.error case final error?) return 'OpenDash could not read your picture: $error';
  final results = {for (final item in receipt.items) item['part'] as String: item};
  if (results.length != parts.length || !parts.every(results.containsKey)) return 'OpenDash returned an incomplete picture response. Check the scooter screen.';
  final refused = [for (final part in parts) if (results[part]!['accepted'] != true) part];
  if (refused.isEmpty) return null;
  final part = refused.first == 'dash' ? 'dashboard' : 'lock screen';
  final reason = results[refused.first]!['reason'] as String?;
  return 'OpenDash refused your $part picture${reason == null || reason.isEmpty ? '.' : ': $reason'}';
}

/// Leaves [payload] in OpenDash's inbox as [file], for OpenDash to read once
/// and remove. [inboxThere]: OpenDash has run and answered this app
/// (`accepts.json`), so the step goes before the start and OpenDash reads it
/// as it starts. Otherwise (a first install) it goes after the start and
/// waits for OpenDash to make the folder: one the shell makes under
/// Android/data can be one OpenDash can't use. Never fails an install: a
/// write that does not happen is a warning saying [warning].
HandoffStep inboxHandoffStep(
  Adb adb, {
  required String id,
  required String title,
  required String file,
  required String payload,
  required String warning,
  required bool inboxThere,
  Duration poll = kInboxPoll,
  int tries = kInboxTries,
}) => (
  beforeLaunch: inboxThere,
  step: (
    OpStep(id, title),
    (step, changed) async {
      try {
        if (!inboxThere) {
          var there = false;
          for (var i = 0; i < tries && !there; i++) {
            if (step.cancelled) throw const StepError('Stopped.');
            there = (await adb.shell('[ -f $_accepts ]')).exitCode == 0;
            if (!there) await Future<void>.delayed(poll);
          }
          if (!there) throw StateError('OpenDash made no folder');
        }
        await stageInboxFile(adb, file, payload);
      } on StepError {
        rethrow;
      } catch (_) {
        throw StepWarning(warning);
      }
    },
  ),
);

/// Leaves [payload] in OpenDash's inbox as [file], written aside and moved
/// into place, so OpenDash never reads half of it.
Future<void> stageInboxFile(Adb adb, String file, String payload) => stageInboxBytes(adb, file, utf8.encode(payload));

/// [stageInboxFile] for bytes. [file] may name a folder of the inbox, which
/// must be there.
Future<void> stageInboxBytes(Adb adb, String file, List<int> bytes) async {
  final remote = '$kOpenDashInbox/$file';
  final dir = await Directory.systemTemp.createTemp('opendash-handoff-');
  try {
    final local = File('${dir.path}/${file.split('/').last}');
    await local.writeAsBytes(bytes);
    await adb.push(local.path, '$remote.part');
    if ((await adb.shell('mv $remote.part $remote')).exitCode != 0) {
      await adb.shell('rm -f $remote.part');
      throw StateError('the scooter refused the move');
    }
  } finally {
    await dir.delete(recursive: true).catchError((_) => dir);
  }
}
