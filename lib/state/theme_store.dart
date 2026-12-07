import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../scooter/operations.dart';
import '../store/store_book.dart';
import 'providers.dart';

/// The first OpenDash build taken to read theme packs and the rider's own
/// picture from this app (0.7.0-beta.1, OpenDash's scripts/build-number.sh).
/// A guess until OpenDash ships them: an older one is sent to only after
/// the rider is told it may not take them.
const kOpenDashPackBuild = 69951;

final storeBookProvider = Provider<StoreBook>((ref) => StoreBook(ref.read(prefsProvider)));

/// The connected scooter as the store keeps its records: by its MAC when
/// known, else the address dialled.
final scooterKeyProvider = Provider<String?>((ref) {
  final conn = ref.watch(connectionProvider);
  return conn.connected ? ref.read(connectionProvider.notifier).deviceKey(conn.host) : null;
});

/// Why nothing can be sent to the scooter now, or null.
String? sendBlocked(bool connected, ScooterStatus? s) {
  if (!connected || s == null) return 'Connect to the scooter first.';
  if (!s.openDashInstalled) return 'Install OpenDash on the scooter first.';
  if (s.accepts == null) return 'Start OpenDash on the scooter once, then connect again.';
  return null;
}

/// Whether the OpenDash there is known to read what the store sends.
bool takesPacks(ScooterStatus s) => (s.trustedBuild ?? 0) >= kOpenDashPackBuild;
