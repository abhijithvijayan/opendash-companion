import 'dart:io';

import 'package:opendash_companion/releases/release_notes.dart';

void main(List<String> args) {
  if (args.length != 2) {
    stderr.writeln(
      'usage: dart run scripts/release_notes.dart <version> <certificate-sha256>',
    );
    exit(64);
  }
  try {
    stdout.write(renderCompanionReleaseNotes(args[0], args[1]));
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exit(65);
  }
}
