import 'dart:async';
import 'dart:io';

import 'package:opendash_companion/scooter/catalog.dart';
import 'package:opendash_companion/state/providers.dart';

import 'fake_diagnostics.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // The signed test catalogues have a fixed revision history of their own.
  CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync());
  defaultDiagnostics = (_) => FakeDiagnostics(unavailable: 'UNAVAILABLE');
  await testMain();
}
