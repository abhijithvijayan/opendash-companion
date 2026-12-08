import 'dart:convert';
import 'dart:io';

import '../adb/adb.dart';
import 'ids.dart';
import 'operations.dart';

const _accepts = '$kOpenDashInbox/accepts.json';

/// How often a first install looks for OpenDash's folder, and for how long
/// (40 s): OpenDash makes it within a second of starting, and covers its
/// screen until the files come (`kHandoffExtra`), so every look saved is
/// time the rider is not kept waiting.
const kInboxPoll = Duration(milliseconds: 250);
const kInboxTries = 160;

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
