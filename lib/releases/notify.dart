import 'release.dart';

/// What a background update notification needs to say.
class UpdateNotice {
  const UpdateNotice({required this.version, required this.build});

  final String version;
  final int build;
}

/// A notice only for a build worth offering that we have not already
/// notified about, so a release alerts once.
UpdateNotice? decideNotice({
  required Release? latest,
  required int installedBuild,
  required int skippedBuild,
  required int lastNotifiedBuild,
}) {
  if (latest == null) return null;
  if (!offerUpdate(latest, installedBuild: installedBuild, skippedBuild: skippedBuild)) return null;
  if (latest.build == lastNotifiedBuild) return null;
  return UpdateNotice(version: latest.version, build: latest.build);
}

/// The update notifications that replace each other and are taken away once
/// nothing is left to do about them.
enum UpdateNote { openDash, companion }

final _openDashNote = RegExp(r'^OpenDash \S+ is (available|ready for your scooter|on your scooter)$');
final _companionNote = RegExp(r'^OpenDash Companion \S+ is available$');

/// Which update a notification's title is about, by the wording the update
/// check and the background send give it; null for any other notification.
/// One posted by a version of this app that gave each title its own id is
/// found the same way.
UpdateNote? updateNoteOf(String? title) => title == null
    ? null
    : _companionNote.hasMatch(title)
        ? UpdateNote.companion
        : _openDashNote.hasMatch(title)
            ? UpdateNote.openDash
            : null;

/// The update notifications nothing is left to do about: the build each
/// told of is already running.
List<UpdateNote> spentUpdateNotes({
  required int? openDashBuild,
  required int lastNotifiedOpenDash,
  required int companionBuild,
  required int lastNotifiedCompanion,
}) => [
  if (openDashBuild != null && openDashBuild > 0 && openDashBuild >= lastNotifiedOpenDash) UpdateNote.openDash,
  if (companionBuild > 0 && companionBuild >= lastNotifiedCompanion) UpdateNote.companion,
];
