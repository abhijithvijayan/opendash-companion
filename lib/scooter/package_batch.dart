import 'dart:convert';
import 'dart:math';

import 'app_install.dart' show validPackageName;
import 'parse.dart';

/// How many apps one line asks about: few enough that the line answers well
/// within a status line's time, and that the count on screen moves.
const kPackageBatch = 4;

/// What the scooter's package manager and disk say of one installed app.
class PackageFacts {
  const PackageFacts({this.versionName, this.path, this.size, this.modified});
  final String? versionName;

  /// Its APK (base.apk when it is split), and that file's size and
  /// modification time; null when the scooter didn't say.
  final String? path;
  final int? size;
  final int? modified;

  /// What its signer is remembered under. Android gives an app a new path on
  /// every install, and the size and time tell a file swapped in place.
  /// Null, and nothing is remembered, unless all of it is known. [sdk]
  /// counts too: each Android reads the signing block its own way.
  String? signerKey(int? sdk) =>
      path == null || size == null || modified == null || sdk == null ? null : '$sdk|$path|$size|$modified';
}

/// Starts every line of ours in a batch's output. Drawn anew for each: an
/// app writes its own version name, and must not be able to write a line
/// that passes for another app's.
String newBatchMark([Random? random]) {
  final r = random ?? Random.secure();
  return '@${[for (var i = 0; i < 4; i++) r.nextInt(1 << 32).toRadixString(16).padLeft(8, '0')].join()}';
}

/// One line that asks what [PackageFacts] holds for each of [packages].
String packageBatchCommand(List<String> packages, String mark) {
  for (final p in packages) {
    if (!validPackageName(p)) throw ArgumentError.value(p, 'packages');
  }
  return 'for p in ${packages.join(' ')}; do '
      'echo "$mark app \$p"; '
      'pm path "\$p" 2>/dev/null | while read -r l; do f="\${l#package:}"; '
      'echo "$mark apk \$(stat -c \'%s %Y\' "\$f" 2>/dev/null) \$f"; done; '
      'dumpsys package "\$p" 2>/dev/null | grep -E \'versionCode=|versionName=\' | sed "s/^/$mark ver /"; '
      'echo "$mark end \$p"; done';
}

/// The apps [out] answers for in full; one whose part is cut or missing is
/// left out, to be asked on its own.
Map<String, PackageFacts> parsePackageBatch(String out, String mark) {
  final found = <String, PackageFacts>{};
  String? app;
  final paths = <String, (int, int)?>{};
  final versions = <String>[];
  for (final line in const LineSplitter().convert(out)) {
    if (!line.startsWith('$mark ')) continue;
    final kind = line.substring(mark.length + 1);
    if (kind.startsWith('app ')) {
      app = kind.substring(4).trim();
      paths.clear();
      versions.clear();
    } else if (kind.startsWith('apk ')) {
      final m = RegExp(r'^apk (?:(\d+) (\d+))? ?(/.*)$').firstMatch(kind);
      if (m != null) paths[m[3]!.trim()] = m[1] == null ? null : (int.parse(m[1]!), int.parse(m[2]!));
    } else if (kind.startsWith('ver ')) {
      versions.add(kind.substring(4));
    } else if (kind.startsWith('end ') && app != null && kind.substring(4).trim() == app) {
      final path = parsePmPath([for (final p in paths.keys) 'package:$p'].join('\n'));
      final stat = paths[path];
      found[app] = PackageFacts(
        versionName: parseDumpsysVersion(versions.join('\n')).versionName,
        path: path,
        size: stat?.$1,
        modified: stat?.$2,
      );
      app = null;
    }
  }
  return found;
}
