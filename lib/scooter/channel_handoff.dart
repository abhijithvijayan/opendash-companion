import 'dart:convert';

import '../adb/adb.dart';
import 'inbox_handoff.dart';
import 'operations.dart';

/// "Beta updates" as shown here: the rider's pick in this app, else the
/// channel the installed OpenDash says it is on, else stable.
bool channelShown(ScooterStatus? s, bool? picked) => picked ?? s?.accepts?.beta ?? false;

/// What to hand OpenDash with an install, or null for nothing. OpenDash
/// starts on stable, so a first install gets only beta. An update gets the
/// channel shown here only when it differs from the one OpenDash is on, so
/// one chosen on the scooter is never reset by an update.
bool? channelToSend(ScooterStatus s, bool? picked) {
  final shown = channelShown(s, picked);
  final onScooter = s.openDashInstalled ? s.accepts?.beta ?? false : false;
  return shown == onScooter ? null : shown;
}

String channelPayload(bool beta) => jsonEncode({'v': 1, 'beta': beta, 'from': 'companion'});

/// Leaves the channel in OpenDash's inbox (`inboxHandoffStep`).
HandoffStep channelHandoffStep(
  Adb adb,
  bool beta, {
  required bool inboxThere,
  Duration poll = const Duration(seconds: 2),
  int tries = 20,
}) => inboxHandoffStep(
  adb,
  id: 'channel',
  title: beta ? 'Turn on beta updates' : 'Turn off beta updates',
  file: 'channel-pending.json',
  payload: channelPayload(beta),
  warning: "Couldn't set the update channel. Switch Beta updates ${beta ? 'on' : 'off'} on the scooter in Settings, Updates.",
  inboxThere: inboxThere,
  poll: poll,
  tries: tries,
);
