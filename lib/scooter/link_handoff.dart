import 'dart:convert';

import '../adb/adb.dart';
import '../link/link_config.dart';
import 'inbox_handoff.dart';
import 'operations.dart';

/// What to hand OpenDash so it can bring up its own over-the-air update link
/// when the scooter is on its own data. [enabled] off tells OpenDash to leave
/// the link down; [config] (when present) is the control plane's current answer.
String linkPayload({required bool enabled, LinkConfig? config}) => jsonEncode({
  'v': 1,
  'from': 'companion',
  'enabled': enabled,
  if (config != null) 'config': config.toJson(),
});

/// Leaves the update-link config in OpenDash's inbox (`inboxHandoffStep`).
/// Never fails an install: a write that does not happen is a warning only.
HandoffStep linkHandoffStep(
  Adb adb, {
  required bool enabled,
  LinkConfig? config,
  required bool inboxThere,
  Duration poll = kInboxPoll,
  int tries = kInboxTries,
}) => inboxHandoffStep(
  adb,
  id: 'link',
  title: 'Set up over-the-air updates',
  file: 'link-pending.json',
  payload: linkPayload(enabled: enabled, config: config),
  warning: "Couldn't set up over-the-air updates. You can switch them on the scooter in Settings, Updates.",
  inboxThere: inboxThere,
  poll: poll,
  tries: tries,
);
