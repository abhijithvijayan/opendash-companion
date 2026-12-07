import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/theme_pack/pack_check.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';

/// `lib/theme_pack/` is OpenDash's, copied by tool/theme_pack_sync.dart:
/// one line naming where each file came from, and nothing of this app's.
void main() {
  final dir = Directory('lib/theme_pack');
  final files = dir.existsSync() ? dir.listSync().whereType<File>().where((f) => f.path.endsWith('.dart')).toList() : <File>[];

  test('the copy is there', () => expect(files, isNotEmpty));

  test('every file starts with one line naming its origin', () {
    for (final f in files) {
      final name = f.uri.pathSegments.last;
      final first = f.readAsLinesSync().first;
      expect(first, "// Copied from OpenDash's lib/theme_pack/$name by tool/theme_pack_sync.dart. Do not edit.", reason: f.path);
    }
  });

  test('it imports only dart:, Flutter painting and its own folder', () {
    final directive = RegExp(r'''^\s*(?:import|export)\s+['"]([^'"]+)['"]''', multiLine: true);
    final bad = <String>[];
    for (final f in files) {
      for (final m in directive.allMatches(f.readAsStringSync())) {
        final uri = m.group(1)!;
        final ok = uri.startsWith('dart:') || uri == 'package:flutter/painting.dart' || (!uri.contains(':') && !uri.contains('/'));
        if (!ok) bad.add('${f.path}: $uri');
      }
    }
    expect(bad, isEmpty);
  });

  test("OpenDash's example packs read and pass here", () {
    for (final name in ['minimal', 'full']) {
      final parsed = parsePack(File('test/fixtures/theme_packs/$name.odtheme').readAsBytesSync());
      expect(parsed.refusals, isEmpty, reason: name);
      if (name == 'minimal') expect(checkPack(parsed.pack!), isEmpty);
    }
  });
}
