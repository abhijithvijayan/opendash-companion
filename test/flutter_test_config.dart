import 'dart:async';
import 'dart:io';

import 'package:opendash_companion/scooter/catalog.dart';

Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  // The signed test catalogues have a fixed revision history of their own.
  CompanionCatalog.useBundledForTest(File('test/fixtures/catalog/bundled.json').readAsStringSync());
  await testMain();
}
