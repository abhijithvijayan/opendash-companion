import '../adb/adb.dart';
import '../state/terms.dart';
import 'inbox_handoff.dart';
import 'operations.dart';

/// Leaves the rider's acceptance of the terms in OpenDash's inbox
/// (`inboxHandoffStep`), so OpenDash does not ask again on the scooter. One
/// that does not arrive only means OpenDash asks there.
HandoffStep termsHandoffStep(
  Adb adb, {
  required bool inboxThere,
  Duration poll = const Duration(seconds: 2),
  int tries = 20,
}) => inboxHandoffStep(
  adb,
  id: 'terms',
  title: 'Pass on that you accepted the terms',
  file: 'terms-pending.json',
  payload: termsPayload(),
  warning: "Couldn't pass on that you accepted the terms. OpenDash will ask you on the scooter.",
  inboxThere: inboxThere,
  poll: poll,
  tries: tries,
);
