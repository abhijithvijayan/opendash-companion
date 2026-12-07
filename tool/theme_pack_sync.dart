// Brings OpenDash's theme pack format and check into this app: a copy of its
// lib/theme_pack/, each file headed by one line naming where it came from,
// and its example packs for the tests. Run from this repo's root after the
// folder changes there:
//
//   dart run tool/theme_pack_sync.dart <path-to-opendash>

import 'dart:io';

const _to = 'lib/theme_pack';
const _fixtures = 'test/fixtures/theme_packs';

void main(List<String> args) {
  if (args.length != 1) _fail('usage: dart run tool/theme_pack_sync.dart <path-to-opendash>');
  final from = Directory('${args.single}/lib/theme_pack');
  if (!from.existsSync()) _fail('${args.single} has no lib/theme_pack');

  final out = Directory(_to);
  if (out.existsSync()) out.deleteSync(recursive: true);
  out.createSync(recursive: true);
  for (final f in from.listSync().whereType<File>().where((f) => f.path.endsWith('.dart'))) {
    final name = f.uri.pathSegments.last;
    File('$_to/$name').writeAsStringSync(
      "// Copied from OpenDash's lib/theme_pack/$name by tool/theme_pack_sync.dart. Do not edit.\n${f.readAsStringSync()}",
    );
  }

  final packs = Directory('${args.single}/test/theme_pack/fixtures');
  if (packs.existsSync()) {
    Directory(_fixtures).createSync(recursive: true);
    for (final f in packs.listSync().whereType<File>().where((f) => f.path.endsWith('.odtheme'))) {
      f.copySync('$_fixtures/${f.uri.pathSegments.last}');
    }
  }
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}
