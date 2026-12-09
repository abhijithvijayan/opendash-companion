// Generate Companion's offline Classic picture-check palettes from the
// first-party system pack in opendash-themes:
//
//   dart run tool/classic_palette_sync.dart <path-to-opendash-themes>
//
// Run this after changing system/classic/pack.json. The generated copy keeps
// the Companion's picture checker available offline without a hand-maintained
// second set of Classic colours.

import 'dart:convert';
import 'dart:io';

const _roles = [
  'ink',
  'inkLift',
  'bone',
  'ash',
  'slate',
  'eco',
  'normal',
  'sport',
  'hyper',
  'charging',
  'parked',
  'critical',
  'warning',
];
final _id = RegExp(r'^[a-z][a-z0-9-]{1,23}$');
final _hex = RegExp(r'^#[0-9A-Fa-f]{6}$');

void main(List<String> args) {
  if (args.length != 1) {
    _fail(
      'usage: dart run tool/classic_palette_sync.dart <path-to-opendash-themes>',
    );
  }
  final source = File('${args.single}/system/classic/pack.json');
  if (!source.existsSync()) {
    _fail('${args.single} has no system/classic/pack.json');
  }

  final Object? decoded;
  try {
    decoded = jsonDecode(source.readAsStringSync());
  } on FormatException catch (e) {
    _fail('system/classic/pack.json is not JSON: ${e.message}');
  }
  if (decoded is! Map<String, dynamic> ||
      decoded['format'] != 1 ||
      decoded['id'] != 'classic' ||
      decoded['name'] != 'Classic') {
    _fail(
      'system/classic/pack.json must be format 1, id classic, name Classic.',
    );
  }
  final palettes = decoded['palettes'];
  if (palettes is! List || palettes.isEmpty) {
    _fail('Classic must have at least one palette.');
  }

  final out = StringBuffer(
    '''// Generated from opendash-themes/system/classic/pack.json by
// tool/classic_palette_sync.dart. Do not edit.
import 'package:flutter/painting.dart';

import '../theme_pack/pack_format.dart' show PackPalette;
import '../theme_pack/palette_check.dart';

''',
  );
  final ids = <String>{};
  final symbols = <String>{};
  for (final value in palettes) {
    if (value is! Map<String, dynamic>) {
      _fail('Every Classic palette must be an object.');
    }
    final id = value['id'];
    final name = value['name'];
    final light = value['light'];
    final colors = value['colors'];
    if (id is! String || !_id.hasMatch(id) || !ids.add(id)) {
      _fail('Classic palette ids must be unique pack ids.');
    }
    if (name is! String ||
        name.isEmpty ||
        light is! bool ||
        colors is! Map<String, dynamic>) {
      _fail(
        'Classic palette "$id" needs a name, light flag and colors object.',
      );
    }
    final symbol =
        'classicSystem${id.split('-').map((part) => '${part[0].toUpperCase()}${part.substring(1)}').join()}';
    if (!symbols.add(symbol)) {
      _fail('Classic palette id "$id" makes a duplicate Dart name.');
    }

    String color(String role) {
      final value = colors[role];
      if (value is! String || !_hex.hasMatch(value)) {
        _fail('Classic palette "$id" needs a valid $role colour.');
      }
      return 'Color(0xFF${value.substring(1).toUpperCase()})';
    }

    out.writeln('const $symbol = PackPalette(');
    out.writeln('  ${_quote(id)},');
    out.writeln('  PackColors(');
    out.writeln('    light: $light,');
    for (final role in _roles) {
      out.writeln('    $role: ${color(role)},');
    }
    if (colors.containsKey('brand')) {
      out.writeln('    brand: ${color('brand')},');
    }
    if (colors.containsKey('diy')) {
      out.writeln('    diyColor: ${color('diy')},');
    }
    out.writeln('  ),');
    out.writeln('  name: ${_quote(name)},');
    out.writeln(');');
    out.writeln();
  }
  if (!ids.contains('dark') || !ids.contains('light')) {
    _fail('Classic must have dark and light palettes.');
  }

  out.writeln('const classicSystemPalettes = <PackPalette>[');
  for (final value in palettes) {
    final id = (value as Map<String, dynamic>)['id'] as String;
    final symbol =
        'classicSystem${id.split('-').map((part) => '${part[0].toUpperCase()}${part.substring(1)}').join()}';
    out.writeln('  $symbol,');
  }
  out.writeln('];');
  Directory('lib/store').createSync(recursive: true);
  File('lib/store/classic_palettes.g.dart').writeAsStringSync(out.toString());
}

String _quote(String value) {
  var safe = value.replaceAll('\\', '\\\\');
  safe = safe.replaceAll("'", "\\'");
  safe = safe.replaceAll(r'$', r'\$');
  return "'$safe'";
}

Never _fail(String message) {
  stderr.writeln(message);
  exit(1);
}
