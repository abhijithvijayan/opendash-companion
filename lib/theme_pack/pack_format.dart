// Copied from OpenDash's lib/theme_pack/pack_format.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'core_data.dart';
import 'pack_bindings.dart';
import 'pack_scenes.dart';
import 'palette_check.dart';

enum PackRule {
  tooBig,
  unreadable,
  format,
  unknownKey,
  unknownKind,
  unknownBinding,
  licensed,
  badValue,
  cap,
  offCanvas,
  underCore,
  overlap,
  textFit,
  textFloor,
  touchFloor,
  palette,
  contrast,
  mustHave,
  label,
  appearance,
  picture,
}

/// Why a pack cannot be ridden with, in words its author can act on.
class PackRefusal {
  const PackRefusal(this.rule, this.where, this.message, {this.scene, this.palette});
  final PackRule rule;

  /// A path the author can find: `dash.elements[3] (readout hero.text)`.
  final String where;
  final String message;
  final PackScene? scene;
  final String? palette;

  @override
  String toString() => '${rule.name} at $where${scene == null ? '' : ' (${scene!.name})'}${palette == null ? '' : ' [$palette]'}: $message';
}

/// A picture as OpenDash re-encoded it: straight RGBA, scaled to the room it fills.
class PackPicture {
  const PackPicture(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;
}

class PackCredits {
  const PackCredits(this.author, this.license, this.note, this.thirdParty);
  final String author, license, note;
  final List<PackThirdParty> thirdParty;
}

class PackThirdParty {
  const PackThirdParty(this.what, this.author, this.license, this.url);
  final String what, author, license, url;
}

class PackPalette {
  const PackPalette(this.id, this.colors);
  final String id;
  final PackColors colors;
  bool get light => colors.light;
}

class PackAsset {
  const PackAsset(this.type, this.data);
  final String type;
  final Uint8List data;
}

sealed class PackGround {
  const PackGround();
}

class PackSolid extends PackGround {
  const PackSolid(this.color);
  final String color;
}

class PackGradient extends PackGround {
  const PackGradient(this.colors, this.stops, this.begin, this.end);
  final List<String> colors;
  final List<double>? stops;
  final String begin, end;
}

class PackImage extends PackGround {
  const PackImage(this.asset);
  final String asset;
}

/// A ground per side; one given is both.
class PackBackground {
  const PackBackground(this.id, this.name, this.dark, this.light);
  final String id, name;
  final PackGround dark, light;
}

/// `HostChoices`, as names.
class PackHost {
  const PackHost({
    this.statusStrip = 'top',
    this.quickControls = 'rightEdge',
    this.appsEntry = const {'swipeUp'},
    this.telltales = 'belowStatus',
    this.nav = 'bar',
    this.shade = false,
    this.shadeRadius = 16,
    this.shadeFamily,
    this.shadeAccent,
    this.settingsKey = false,
  });
  final String statusStrip, quickControls, telltales, nav;
  final Set<String> appsEntry;
  final bool shade, settingsKey;
  final double shadeRadius;
  final String? shadeFamily, shadeAccent;

  static const strips = {'top', 'bottom'};
  static const pulls = {'rightEdge', 'topPull', 'topRightPull'};
  static const entries = {'swipeUp', 'clusterKey'};
  static const anchors = {'belowStatus', 'inStatus', 'statusLeft'};
  static const navs = {'bar', 'cluster'};

  /// The rules of `HostChoices.validate()` this subset can break, held equal by a test.
  List<String> validate() => [
        if (appsEntry.isEmpty) 'no way into Apps',
        if (statusStrip == 'bottom' && quickControls != 'rightEdge') 'quick controls pulled from the top need the status strip at the top',
        if (statusStrip == 'bottom' && telltales != 'belowStatus') 'tell-tales in a bottom strip would sit at the edge furthest from the road',
        if (shade && quickControls == 'topRightPull') 'a quick shade has no room in the panel pulled from the top-right',
      ];
}

sealed class PackDash {
  const PackDash();
}

class PackBase extends PackDash {
  const PackBase(this.id);
  final String id;
}

class PackElements extends PackDash {
  const PackElements(this.elements);
  final List<PackElement> elements;
}

class PackLock {
  const PackLock(this.background, this.elements);
  final PackBackground? background;
  final List<PackElement> elements;
}

sealed class PackElement {
  const PackElement(this.path, this.rect, this.when, this.entrance);
  final String path;
  final Rect rect;
  final PackWhen? when;
  final String entrance;
}

class PackReadout extends PackElement {
  const PackReadout(super.path, super.rect, super.when, super.entrance,
      {required this.bind, required this.size, required this.family, required this.weight, required this.color, required this.align, required this.tabular});
  final String bind, family, color, align;
  final double size;
  final int weight;
  final bool tabular;
}

class PackLabel extends PackElement {
  const PackLabel(super.path, super.rect, super.when, super.entrance,
      {required this.text, required this.size, required this.family, required this.weight, required this.color, required this.align});
  final String text, family, color, align;
  final double size;
  final int weight;
}

class PackGauge extends PackElement {
  const PackGauge(super.path, super.rect, super.when, super.entrance,
      {required this.kind,
      required this.bind,
      required this.track,
      required this.fill,
      required this.fillByLevel,
      required this.thickness,
      required this.start,
      required this.sweep,
      required this.axis,
      required this.count});

  /// arc, bar or segments.
  final String kind, bind, fill, axis;
  final String? track;
  final bool fillByLevel;
  final double thickness, start, sweep;
  final int count;
}

class PackShape extends PackElement {
  const PackShape(super.path, super.rect, super.when, super.entrance,
      {required this.shape, required this.fill, required this.stroke, required this.strokeWidth, required this.radius, required this.points});
  final String shape;
  final String? fill, stroke;
  final double strokeWidth, radius;
  final List<Offset> points;
}

class PackImageElement extends PackElement {
  const PackImageElement(super.path, super.rect, super.when, super.entrance, {required this.asset, required this.fit, required this.opacity});
  final String asset, fit;
  final double opacity;
}

class PackControl extends PackElement {
  const PackControl(super.path, super.rect, super.when, super.entrance,
      {required this.name, required this.style, required this.child, required this.childOpen, required this.figure, required this.reset});
  final String name;
  final Map<String, Object> style;

  /// Rects relative to the control's own.
  final List<PackElement> child, childOpen, figure, reset;

  Iterable<PackElement> get inner => [...child, ...childOpen, ...figure, ...reset];
}

class PackPages extends PackElement {
  const PackPages(super.path, super.rect, super.when, super.entrance,
      {required this.id, required this.pages, required this.dotActive, required this.dotIdle});
  final String id, dotActive, dotIdle;

  /// Rects relative to the pages' own.
  final List<List<PackElement>> pages;
}

class PackArt extends PackElement {
  const PackArt(super.path, super.rect, super.when, super.entrance, {required this.name, required this.colors});
  final String name;
  final List<String> colors;

  static const names = {'pulse', 'ember', 'blades', 'ribbon', 'terrain'};
}

class Pack {
  const Pack({
    required this.format,
    required this.id,
    required this.version,
    required this.name,
    required this.blurb,
    required this.credits,
    required this.minOpenDash,
    required this.appearance,
    required this.family,
    required this.baseable,
    required this.ownPicture,
    required this.palettes,
    required this.assets,
    required this.backgrounds,
    required this.host,
    required this.dash,
    required this.charging,
    required this.lock,
    required this.preview,
  });
  final int format, version;
  final String id, name, blurb, appearance;
  final PackCredits credits;
  final int? minOpenDash;
  final String? family, preview;
  final bool baseable, ownPicture;
  final List<PackPalette> palettes;
  final Map<String, PackAsset> assets;
  final List<PackBackground> backgrounds;
  final PackHost host;
  final PackDash dash;
  final List<PackElement>? charging;
  final PackLock? lock;
}

/// Reads a pack file. Never throws: a file that cannot be ridden with comes
/// back with no pack and the reasons.
({Pack? pack, List<PackRefusal> refusals}) parsePack(List<int> bytes) {
  if (bytes.length > PackCore.maxBytes) {
    return (pack: null, refusals: [const PackRefusal(PackRule.tooBig, 'file', 'A pack may be at most 3 MB.')]);
  }
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return (pack: null, refusals: [const PackRefusal(PackRule.unreadable, 'file', 'The file is not UTF-8 text.')]);
  }
  if (_tooDeep(text, 13)) {
    return (pack: null, refusals: [const PackRefusal(PackRule.unreadable, 'file', 'The file nests deeper than a pack can.')]);
  }
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return (pack: null, refusals: [const PackRefusal(PackRule.unreadable, 'file', 'The file is not JSON.')]);
  }
  final r = _Reader();
  Pack? pack;
  try {
    pack = r.pack(json);
  } on _Stop {
    pack = null;
  }
  return (pack: r.refusals.isEmpty ? pack : null, refusals: capRefusals(r.refusals));
}

/// At most 50, then one line saying how many more: an author fixes the first
/// ones and checks again.
List<PackRefusal> capRefusals(List<PackRefusal> all) => all.length <= 50
    ? all
    : [...all.take(50), PackRefusal(PackRule.cap, 'pack', 'And ${all.length - 50} more.')];

/// Brackets deeper than [limit], outside strings, found without building anything.
bool _tooDeep(String text, int limit) {
  var depth = 0;
  var inString = false;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (inString) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inString = false;
      }
    } else if (c == 0x22) {
      inString = true;
    } else if (c == 0x5B || c == 0x7B) {
      if (++depth > limit) return true;
    } else if (c == 0x5D || c == 0x7D) {
      depth--;
    }
  }
  return false;
}

class _Stop implements Exception {}

final _id = RegExp(r'^[a-z][a-z0-9-]{2,23}$');
final _key = RegExp(r'^[a-z][a-zA-Z0-9-]{0,23}$');
final _hex = RegExp(r'^#[0-9A-Fa-f]{6}$');
final _unsafe = RegExp(r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]', unicode: true);
final _anyDigit = RegExp(r'\p{N}', unicode: true);

const _roles = PackColors.roles;
const _signals = {'critical', 'warning'};
const _alignments = {'topLeft', 'topCenter', 'topRight', 'centerLeft', 'center', 'centerRight', 'bottomLeft', 'bottomCenter', 'bottomRight'};
const _wrapping = {'modeBadge', 'temps', 'shortcutKey', 'chargeLimitKey', 'volumeKey'};
const _styleKeys = {'fill', 'foreground', 'border', 'radius', 'fontFamily', 'labelSize', 'upperCase', 'onGround'};
const _common = {'kind', 'rect', 'when', 'entrance'};

const _newer = 'needs a newer OpenDash';

class _Reader {
  final refusals = <PackRefusal>[];
  Set<String> extras = {};
  Set<String> assetKeys = {};
  bool complete = false;
  final usedAssets = <(String, String)>[];

  void refuse(PackRule rule, String where, String message) => refusals.add(PackRefusal(rule, where, message));
  void bad(String where, String message) => refuse(PackRule.badValue, where, message);

  /// A map with only [allowed] keys; [required] must be there.
  Map<String, dynamic>? map(Object? v, String where, Set<String> allowed, {Set<String> required = const {}}) {
    if (v is! Map<String, dynamic>) {
      bad(where, 'Expected an object.');
      return null;
    }
    for (final k in v.keys) {
      if (!allowed.contains(k)) refuse(PackRule.unknownKey, _join(where, k), '"$k" is not something this OpenDash knows: the pack $_newer.');
    }
    for (final k in required) {
      if (!v.containsKey(k)) bad(_join(where, k), 'Missing.');
    }
    return v;
  }

  String? str(Map<String, dynamic> m, String key, String where, {bool required = false, int max = 120, RegExp? pattern, Set<String>? oneOf}) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! String) {
      bad(at, 'Expected text.');
      return null;
    }
    if (v.runes.length > max) {
      bad(at, 'At most $max characters.');
      return null;
    }
    if (_unsafe.hasMatch(v)) {
      bad(at, 'Holds a control or direction character.');
      return null;
    }
    if (pattern != null && !pattern.hasMatch(v)) {
      bad(at, '"$v" is not of the form ${pattern.pattern}.');
      return null;
    }
    if (oneOf != null && !oneOf.contains(v)) {
      bad(at, '"$v" is not one of ${oneOf.join(', ')}.');
      return null;
    }
    return v;
  }

  double? number(Map<String, dynamic> m, String key, String where, {bool required = false, double min = 0, double max = 1e6}) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! num || !v.isFinite || v < min || v > max) {
      bad(at, 'Expected a number from $min to $max.');
      return null;
    }
    return v.toDouble();
  }

  int? integer(Map<String, dynamic> m, String key, String where, {bool required = false, int min = 0, int max = 1 << 31}) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! int || v < min || v > max) {
      bad(at, 'Expected a whole number from $min to $max.');
      return null;
    }
    return v;
  }

  bool? boolean(Map<String, dynamic> m, String key, String where) {
    final v = m[key];
    if (v == null) return null;
    if (v is! bool) {
      bad(_join(where, key), 'Expected true or false.');
      return null;
    }
    return v;
  }

  List<dynamic>? list(Map<String, dynamic> m, String key, String where, {required int max, bool required = false}) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! List) {
      bad(at, 'Expected a list.');
      return null;
    }
    if (v.length > max) {
      refuse(PackRule.cap, at, 'At most $max; this has ${v.length}.');
      return null;
    }
    return v;
  }

  Color? hex(Object? v, String where) {
    if (v is! String || !_hex.hasMatch(v)) {
      bad(where, 'Expected a colour as #RRGGBB.');
      return null;
    }
    return Color(0xFF000000 | int.parse(v.substring(1), radix: 16));
  }

  /// A colour by name: a role, an extra, or the live `accent` / `mode`.
  String? colour(Map<String, dynamic> m, String key, String where, {bool required = false, bool live = true}) {
    final v = str(m, key, where, required: required, max: 24);
    if (v == null) return null;
    final at = _join(where, key);
    if (_signals.contains(v)) {
      bad(at, 'The warning and fault colours are core\'s: use fillByLevel for a level.');
      return null;
    }
    final known = _roles.contains(v) || v == 'brand' || v == 'diy' || extras.contains(v) || (live && (v == 'accent' || v == 'mode'));
    if (!known) {
      bad(at, '"$v" is not a colour of this pack.');
      return null;
    }
    return v;
  }

  Rect? rect(Object? v, String where) {
    if (v is! List || v.length != 4 || v.any((n) => n is! num || !n.isFinite)) {
      bad(where, 'A rect is four numbers: [x, y, width, height].');
      return null;
    }
    final n = [for (final x in v) (x as num).toDouble()];
    if (n[2] <= 0 || n[3] <= 0 || n.any((x) => x.abs() > 100000)) {
      bad(where, 'A rect needs a width and a height above 0.');
      return null;
    }
    return Rect.fromLTWH(n[0], n[1], n[2], n[3]);
  }

  String? asset(Map<String, dynamic> m, String key, String where, {bool required = false}) {
    final v = str(m, key, where, required: required, max: 24);
    if (v != null) usedAssets.add((v, _join(where, key)));
    return v;
  }

  Pack? pack(Object? json) {
    if (json is Map && json.containsKey('licensed')) {
      refuse(PackRule.licensed, 'licensed', 'Paid themes are not taken by this OpenDash.');
      throw _Stop();
    }
    final m = map(json, '', const {
      'format', 'id', 'version', 'name', 'blurb', 'credits', 'minOpenDash', 'appearance', 'family', 'baseable', 'ownPicture', //
      'palettes', 'assets', 'background', 'backgrounds', 'host', 'dash', 'charging', 'lock', 'preview',
    }, required: const {'format', 'id', 'version', 'name', 'credits', 'appearance', 'palettes', 'dash'});
    if (m == null) throw _Stop();
    final format = m['format'];
    if (format is int && format > 1) {
      refuse(PackRule.format, 'format', 'Format $format: the pack $_newer.');
      throw _Stop();
    }
    if (format != 1) bad('format', 'Expected 1.');
    if (refusals.any((r) => r.rule == PackRule.unknownKey)) throw _Stop();

    final id = str(m, 'id', '', required: true, max: 24, pattern: _id);
    if (id != null && PackCore.builtInIds.contains(id)) bad('id', '"$id" is a built-in theme\'s.');
    final version = integer(m, 'version', '', required: true, min: 1);
    final name = str(m, 'name', '', required: true, max: 24);
    final blurb = str(m, 'blurb', '', max: 80) ?? '';
    final credits = _credits(m['credits']);
    final minOpenDash = integer(m, 'minOpenDash', '');
    final appearance = str(m, 'appearance', '', required: true, oneOf: const {'dark', 'light', 'both'});
    final family = str(m, 'family', '', max: 24, pattern: _id);
    final baseable = boolean(m, 'baseable', '') ?? false;
    final ownPicture = boolean(m, 'ownPicture', '') ?? false;

    final assets = _assets(m['assets']);
    final palettes = _palettes(m);
    final palettesComplete = complete && palettes.isNotEmpty;
    if (appearance != null && palettesComplete) {
      final lights = palettes.where((p) => p.light).length;
      final fits = switch (appearance) {
        'dark' => lights == 0,
        'light' => lights == palettes.length,
        _ => lights > 0 && lights < palettes.length,
      };
      if (!fits) refuse(PackRule.appearance, 'appearance', 'Says "$appearance", but the palettes are $lights light of ${palettes.length}.');
    }

    if (m.containsKey('background') && m.containsKey('backgrounds')) bad('background', 'Give "background" or "backgrounds", not both.');
    final backgrounds = <PackBackground>[];
    if (m['background'] != null) {
      if (_background(m['background'], 'background', 'default', '') case final b?) backgrounds.add(b);
    } else if (list(m, 'backgrounds', '', max: PackCore.maxBackgrounds) case final l?) {
      final ids = <String>{};
      for (final (i, b) in l.indexed) {
        final at = 'backgrounds[$i]';
        final bm = map(b, at, const {'id', 'name', 'color', 'gradient', 'image', 'dark', 'light'}, required: const {'id', 'name'});
        if (bm == null) continue;
        final bid = str(bm, 'id', at, required: true, max: 24, pattern: _key);
        final bname = str(bm, 'name', at, required: true, max: 24);
        if (bid != null && !ids.add(bid)) bad(_join(at, 'id'), 'Two backgrounds are "$bid".');
        final rest = {...bm}..remove('id')..remove('name');
        if (bid != null && bname != null) {
          if (_background(rest, at, bid, bname) case final g?) backgrounds.add(g);
        }
      }
    }

    final host = _host(m['host']);
    final dash = _dash(m['dash'], id);
    final charging = m['charging'] == null ? null : _face(m['charging'], 'charging', PackFace.charging);
    PackLock? lock;
    if (m['lock'] != null) {
      final lm = map(m['lock'], 'lock', const {'background', 'elements'});
      if (lm != null) {
        final bg = lm['background'] == null ? null : _background(lm['background'], 'lock.background', 'lock', '');
        lock = PackLock(bg, _face(lm['elements'] ?? const [], 'lock.elements', PackFace.lock));
      }
    }
    final preview = asset(m, 'preview', '');

    for (final (key, at) in usedAssets) {
      if (!assetKeys.contains(key)) bad(at, '"$key" is not one of the pack\'s pictures.');
    }

    if (refusals.isNotEmpty) return null;
    return Pack(
      format: 1,
      id: id!,
      version: version!,
      name: name!,
      blurb: blurb,
      credits: credits!,
      minOpenDash: minOpenDash,
      appearance: appearance!,
      family: family,
      baseable: baseable,
      ownPicture: ownPicture,
      palettes: palettes,
      assets: assets,
      backgrounds: backgrounds,
      host: host ?? const PackHost(),
      dash: dash!,
      charging: charging,
      lock: lock,
      preview: preview,
    );
  }

  PackCredits? _credits(Object? v) {
    final m = map(v, 'credits', const {'author', 'license', 'note', 'thirdParty'}, required: const {'author', 'license'});
    if (m == null) return null;
    final author = str(m, 'author', 'credits', required: true);
    final license = str(m, 'license', 'credits', required: true);
    final note = str(m, 'note', 'credits') ?? '';
    final third = <PackThirdParty>[];
    if (list(m, 'thirdParty', 'credits', max: PackCore.maxThirdParty) case final l?) {
      for (final (i, t) in l.indexed) {
        final at = 'credits.thirdParty[$i]';
        final tm = map(t, at, const {'what', 'author', 'license', 'url'}, required: const {'what', 'author', 'license'});
        if (tm == null) continue;
        final what = str(tm, 'what', at, required: true), a = str(tm, 'author', at, required: true);
        final l2 = str(tm, 'license', at, required: true), url = str(tm, 'url', at) ?? '';
        if (what != null && a != null && l2 != null) third.add(PackThirdParty(what, a, l2, url));
      }
    }
    if (author == null || license == null) return null;
    return PackCredits(author, license, note, third);
  }

  Map<String, PackAsset> _assets(Object? v) {
    final out = <String, PackAsset>{};
    if (v == null) return out;
    if (v is! Map<String, dynamic>) {
      bad('assets', 'Expected an object of pictures.');
      return out;
    }
    if (v.length > PackCore.maxAssets) {
      refuse(PackRule.cap, 'assets', 'At most ${PackCore.maxAssets} pictures; this has ${v.length}.');
      assetKeys.addAll(v.keys);
      return out;
    }
    for (final MapEntry(:key, :value) in v.entries) {
      final at = 'assets.$key';
      if (!_key.hasMatch(key)) {
        bad(at, 'A picture\'s name is of the form ${_key.pattern}.');
        continue;
      }
      assetKeys.add(key);
      final am = map(value, at, const {'type', 'data'}, required: const {'type', 'data'});
      if (am == null) continue;
      final type = str(am, 'type', at, required: true, oneOf: const {'image/jpeg', 'image/png', 'image/webp'});
      final data = am['data'];
      if (type == null || data is! String) {
        if (data is! String) bad(_join(at, 'data'), 'Expected base64.');
        continue;
      }
      final Uint8List bytes;
      try {
        bytes = base64.decode(data);
      } on FormatException {
        bad(at, 'The picture is not valid base64.');
        continue;
      }
      if (!_looksLike(type, bytes)) {
        bad(at, 'The picture is not the $type it says it is.');
        continue;
      }
      out[key] = PackAsset(type, bytes);
    }
    return out;
  }

  static bool _looksLike(String type, Uint8List b) => switch (type) {
        'image/jpeg' => b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF,
        'image/png' => b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47,
        _ => b.length > 12 && String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP',
      };

  List<PackPalette> _palettes(Map<String, dynamic> m) {
    final out = <PackPalette>[];
    final l = list(m, 'palettes', '', max: PackCore.maxPalettes, required: true);
    if (l == null) throw _Stop();
    if (l.isEmpty) bad('palettes', 'At least one palette.');
    final ids = <String>{};
    Set<String>? extraNames;
    for (final (i, p) in l.indexed) {
      final pm0 = p is Map ? p : null;
      final label = pm0?['id'] is String ? pm0!['id'] as String : '$i';
      final at = 'palettes[$label]';
      final pm = map(p, at, const {'id', 'light', 'colors', 'extras'}, required: const {'id', 'light', 'colors'});
      if (pm == null) continue;
      final pid = str(pm, 'id', at, required: true, max: 24, pattern: _key);
      if (pid != null && !ids.add(pid)) bad(_join(at, 'id'), 'Two palettes are "$pid".');
      final light = boolean(pm, 'light', at);
      final cm = map(pm['colors'], _join(at, 'colors'), {..._roles, 'brand', 'diy'}, required: _roles.toSet());
      final extrasMap = <String, Color>{};
      if (pm['extras'] != null) {
        final em = pm['extras'];
        if (em is! Map<String, dynamic>) {
          bad(_join(at, 'extras'), 'Expected an object of colours.');
        } else if (em.length > PackCore.maxExtras) {
          refuse(PackRule.cap, _join(at, 'extras'), 'At most ${PackCore.maxExtras} colours of the pack\'s own; this has ${em.length}.');
          extras.addAll(em.keys);
          continue;
        } else {
          for (final MapEntry(:key, :value) in em.entries) {
            final reserved = _roles.contains(key) || const {'brand', 'diy', 'accent', 'mode'}.contains(key);
            if (reserved || !RegExp(r'^[a-z][a-zA-Z0-9]{0,15}$').hasMatch(key)) {
              bad('$at.extras.$key', 'A colour of the pack\'s own needs a name of its own.');
              continue;
            }
            if (hex(value, '$at.extras.$key') case final c?) extrasMap[key] = c;
          }
        }
      }
      if (extraNames == null) {
        extraNames = extrasMap.keys.toSet();
      } else if (extraNames.length != extrasMap.length || !extraNames.containsAll(extrasMap.keys)) {
        bad(_join(at, 'extras'), 'Every palette names the same colours of the pack\'s own.');
      }
      if (cm == null || pid == null || light == null) continue;
      Color? c(String role) => cm[role] == null ? null : hex(cm[role], '$at.colors.$role');
      final got = {for (final r in [..._roles, 'brand', 'diy']) r: c(r)};
      if (_roles.any((r) => got[r] == null)) continue;
      out.add(PackPalette(
        pid,
        PackColors(
          light: light,
          ink: got['ink']!,
          inkLift: got['inkLift']!,
          bone: got['bone']!,
          ash: got['ash']!,
          slate: got['slate']!,
          eco: got['eco']!,
          normal: got['normal']!,
          sport: got['sport']!,
          hyper: got['hyper']!,
          charging: got['charging']!,
          parked: got['parked']!,
          critical: got['critical']!,
          warning: got['warning']!,
          brand: got['brand'],
          diyColor: got['diy'],
          extras: extrasMap,
        ),
      ));
    }
    extras = {...extras, ...?extraNames};
    complete = out.length == l.length;
    return out;
  }

  PackGround? _ground(Map<String, dynamic> m, String at) {
    final given = ['color', 'gradient', 'image'].where(m.containsKey).toList();
    if (given.length != 1) {
      bad(at, 'A ground is one of "color", "gradient" or "image".');
      return null;
    }
    switch (given.single) {
      case 'color':
        final c = colour(m, 'color', at, required: true, live: false);
        return c == null ? null : PackSolid(c);
      case 'image':
        final a = asset(m, 'image', at, required: true);
        return a == null ? null : PackImage(a);
      default:
        final gat = _join(at, 'gradient');
        final gm = map(m['gradient'], gat, const {'colors', 'stops', 'begin', 'end'}, required: const {'colors'});
        if (gm == null) return null;
        final cl = list(gm, 'colors', gat, max: 4, required: true);
        if (cl == null) return null;
        if (cl.length < 2) {
          bad(_join(gat, 'colors'), 'A gradient has 2 to 4 colours.');
          return null;
        }
        final colors = <String>[];
        for (final (i, c) in cl.indexed) {
          if (colour({'c': c}, 'c', '$gat.colors[$i]', required: true, live: false) case final s?) colors.add(s);
        }
        List<double>? stops;
        if (list(gm, 'stops', gat, max: 4) case final sl?) {
          if (sl.length != cl.length || sl.any((s) => s is! num || !s.isFinite || s < 0 || s > 1)) {
            bad(_join(gat, 'stops'), 'One stop from 0 to 1 for each colour.');
          } else {
            stops = [for (final s in sl) (s as num).toDouble()];
          }
        }
        final begin = str(gm, 'begin', gat, oneOf: _alignments) ?? 'topCenter';
        final end = str(gm, 'end', gat, oneOf: _alignments) ?? 'bottomCenter';
        return colors.length == cl.length ? PackGradient(colors, stops, begin, end) : null;
    }
  }

  PackBackground? _background(Object? v, String at, String id, String name) {
    if (v is! Map<String, dynamic>) {
      bad(at, 'Expected a ground.');
      return null;
    }
    if (v.containsKey('dark') || v.containsKey('light')) {
      final m = map(v, at, const {'dark', 'light'}, required: const {'dark', 'light'});
      if (m == null) return null;
      final dm = map(m['dark'], _join(at, 'dark'), const {'color', 'gradient', 'image'});
      final lm = map(m['light'], _join(at, 'light'), const {'color', 'gradient', 'image'});
      final d = dm == null ? null : _ground(dm, _join(at, 'dark'));
      final l = lm == null ? null : _ground(lm, _join(at, 'light'));
      return d == null || l == null ? null : PackBackground(id, name, d, l);
    }
    final m = map(v, at, const {'color', 'gradient', 'image'});
    final g = m == null ? null : _ground(m, at);
    return g == null ? null : PackBackground(id, name, g, g);
  }

  PackHost? _host(Object? v) {
    if (v == null) return null;
    final m = map(v, 'host', const {'statusStrip', 'quickControls', 'appsEntry', 'telltales', 'nav', 'shade', 'settingsKey'});
    if (m == null) return null;
    final entries = <String>{};
    if (list(m, 'appsEntry', 'host', max: 2) case final l?) {
      for (final (i, e) in l.indexed) {
        if (str({'e': e}, 'e', 'host.appsEntry[$i]', required: true, oneOf: PackHost.entries) case final s?) entries.add(s);
      }
    }
    var shade = false;
    double radius = 16;
    String? shadeFamily, shadeAccent;
    if (m['shade'] != null) {
      final sm = map(m['shade'], 'host.shade', const {'radius', 'fontFamily', 'accent'});
      if (sm != null) {
        shade = true;
        radius = number(sm, 'radius', 'host.shade', max: 64) ?? 16;
        shadeFamily = str(sm, 'fontFamily', 'host.shade', oneOf: PackCore.families.toSet());
        shadeAccent = colour(sm, 'accent', 'host.shade', live: false);
      }
    }
    return PackHost(
      statusStrip: str(m, 'statusStrip', 'host', oneOf: PackHost.strips) ?? 'top',
      quickControls: str(m, 'quickControls', 'host', oneOf: PackHost.pulls) ?? 'rightEdge',
      appsEntry: m.containsKey('appsEntry') ? entries : const {'swipeUp'},
      telltales: str(m, 'telltales', 'host', oneOf: PackHost.anchors) ?? 'belowStatus',
      nav: str(m, 'nav', 'host', oneOf: PackHost.navs) ?? 'bar',
      shade: shade,
      shadeRadius: radius,
      shadeFamily: shadeFamily,
      shadeAccent: shadeAccent,
      settingsKey: boolean(m, 'settingsKey', 'host') ?? false,
    );
  }

  PackDash? _dash(Object? v, String? ownId) {
    final m = map(v, 'dash', const {'base', 'elements'});
    if (m == null) return null;
    if (m.containsKey('base') == m.containsKey('elements')) {
      bad('dash', 'A dash is "base" or "elements", one of the two.');
      return null;
    }
    if (m.containsKey('base')) {
      final base = str(m, 'base', 'dash', required: true, max: 24);
      if (base == null) return null;
      if (base != 'classic' && !_id.hasMatch(base) || base == ownId || (base != 'classic' && PackCore.builtInIds.contains(base))) {
        bad('dash.base', '"$base" cannot be a base: Classic or another pack.');
        return null;
      }
      return PackBase(base);
    }
    return PackElements(_face(m['elements'], 'dash.elements', PackFace.dash));
  }

  /// A face's element list, with its caps.
  List<PackElement> _face(Object? v, String at, PackFace face) {
    if (v is! List) {
      bad(at, 'Expected a list of elements.');
      return const [];
    }
    final ctx = _Face(face);
    final out = _elements(v, at, ctx, _Nest.top);
    final faceName = at.split('.').first;
    if (ctx.count > PackCore.maxElements) {
      refuse(PackRule.cap, faceName, 'At most ${PackCore.maxElements} elements on a face; this has ${ctx.count}.');
    }
    if (ctx.labels > PackCore.maxLabels) {
      refuse(PackRule.cap, '$faceName: labels', 'At most ${PackCore.maxLabels} labels on a face; this has ${ctx.labels}.');
    }
    return out;
  }

  List<PackElement> _elements(List<dynamic> l, String at, _Face ctx, _Nest nest, {String? inside}) => [
        for (final (i, e) in l.indexed)
          ?_element(e, '$at[$i]', ctx, nest, inside),
      ];

  PackElement? _element(Object? v, String at0, _Face ctx, _Nest nest, String? inside) {
    ctx.count++;
    if (v is! Map<String, dynamic>) {
      bad(at0, 'Expected an element.');
      return null;
    }
    final kind = v['kind'];
    const kinds = {'readout', 'label', 'arc', 'bar', 'segments', 'shape', 'image', 'control', 'pages', 'art'};
    if (kind is! String || !kinds.contains(kind)) {
      refuse(PackRule.unknownKind, at0, '"$kind" is not an element this OpenDash knows: the pack $_newer.');
      return null;
    }
    final desc = switch (kind) {
      'readout' || 'arc' || 'bar' || 'segments' => '$kind ${v['bind']}',
      'label' => 'label "${v['text']}"',
      'shape' => 'shape ${v['shape']}',
      'control' => 'control ${v['name']}',
      'pages' => 'pages ${v['id']}',
      'art' => 'art ${v['name']}',
      _ => kind,
    };
    final at = '$at0 ($desc)';
    if (kind == 'pages' && nest != _Nest.top) {
      bad(at, 'Pages go only on the face itself, never inside pages or a control.');
      return null;
    }
    if ((kind == 'control' || kind == 'art') && nest == _Nest.control) {
      bad(at, 'A control holds what it draws, never another control or art.');
      return null;
    }
    if (kind == 'art' && nest != _Nest.top) {
      bad(at, 'Art goes only on the face itself.');
      return null;
    }
    final allowed = {
      ..._common,
      ...switch (kind) {
        'readout' => const {'bind', 'size', 'family', 'weight', 'color', 'align', 'tabular'},
        'label' => const {'text', 'size', 'family', 'weight', 'color', 'align'},
        'arc' => const {'bind', 'track', 'fill', 'fillByLevel', 'thickness', 'start', 'sweep'},
        'bar' => const {'bind', 'track', 'fill', 'fillByLevel', 'thickness', 'axis'},
        'segments' => const {'bind', 'track', 'fill', 'fillByLevel', 'thickness', 'axis', 'count'},
        'shape' => const {'shape', 'fill', 'stroke', 'strokeWidth', 'radius', 'points'},
        'image' => const {'asset', 'fit', 'opacity'},
        'control' => const {'name', 'style', 'child', 'childOpen', 'figure', 'reset'},
        'pages' => const {'id', 'children', 'dot'},
        _ => const {'name', 'colors'},
      },
    };
    final m = map(v, at, allowed, required: const {'rect'});
    if (m == null) return null;
    final unknownBefore = refusals.where((r) => r.rule == PackRule.unknownKey).length;
    final rect = m.containsKey('rect') ? this.rect(m['rect'], _join(at, 'rect')) : null;
    PackWhen? when;
    if (m['when'] != null) {
      final w = m['when'];
      when = w is String ? PackWhen.parse(w) : null;
      if (when == null) bad(_join(at, 'when'), '"$w" is not one of parked, riding, navActive, mediaHasTrack, charging, mode:<MODE>.');
    }
    final entrance = str(m, 'entrance', at, oneOf: const {'none', 'fade', 'sweep'}) ?? 'none';
    if (refusals.where((r) => r.rule == PackRule.unknownKey).length > unknownBefore) return null;

    String? bind(BindKind want) {
      final b = m['bind'];
      if (b is! String || !packBindings.containsKey(b)) {
        refuse(PackRule.unknownBinding, _join(at, 'bind'), '"$b" is not a readout this OpenDash knows: the pack $_newer.');
        return null;
      }
      final binding = packBindings[b]!;
      if (binding.kind != want) {
        bad(_join(at, 'bind'), want == BindKind.text ? '"$b" is a gauge\'s 0 to 1, not text.' : '"$b" is text, not a gauge\'s 0 to 1.');
        return null;
      }
      if (!binding.faces.contains(ctx.face)) {
        bad(_join(at, 'bind'), '"$b" is not shown on the ${ctx.face.name} face.');
        return null;
      }
      if (binding.onlyInside != null && binding.onlyInside != inside) {
        bad(_join(at, 'bind'), '"$b" is drawn only inside a ${binding.onlyInside} control.');
        return null;
      }
      return b;
    }

    double size() => number(m, 'size', at, required: true, min: 1, max: 400) ?? 0;
    String family() => str(m, 'family', at, oneOf: PackCore.families.toSet()) ?? PackCore.families.first;
    int weight() {
      final w = integer(m, 'weight', at, min: 100, max: 900) ?? 500;
      if (w % 100 != 0) bad(_join(at, 'weight'), 'A weight is a hundred from 100 to 900.');
      return w;
    }

    String align() => str(m, 'align', at, oneOf: const {'left', 'center', 'right'}) ?? 'left';

    switch (kind) {
      case 'readout':
        final b = bind(BindKind.text);
        final s = size(), f = family(), w = weight(), a = align();
        final c = colour(m, 'color', at, required: true);
        final tab = boolean(m, 'tabular', at) ?? true;
        if (b == null || c == null || rect == null) return null;
        return PackReadout(at, rect, when, entrance, bind: b, size: s, family: f, weight: w, color: c, align: a, tabular: tab);
      case 'label':
        ctx.labels++;
        final t = m['text'];
        if (t is! String || t.isEmpty) {
          bad(_join(at, 'text'), 'A label needs its word.');
          return null;
        }
        if (_unsafe.hasMatch(t)) {
          bad(_join(at, 'text'), 'Holds a control or direction character.');
          return null;
        }
        if (t.runes.length > PackCore.maxLabelChars) {
          refuse(PackRule.label, _join(at, 'text'), 'A label is at most ${PackCore.maxLabelChars} characters; "$t" has ${t.runes.length}.');
          return null;
        }
        if (_anyDigit.hasMatch(t)) {
          refuse(PackRule.label, _join(at, 'text'), 'The label "$t" has a digit; a label may not, so it never reads as a figure.');
          return null;
        }
        final s = size(), f = family(), w = weight(), a = align();
        final c = colour(m, 'color', at, required: true);
        if (c == null || rect == null) return null;
        return PackLabel(at, rect, when, entrance, text: t, size: s, family: f, weight: w, color: c, align: a);
      case 'arc' || 'bar' || 'segments':
        final b = bind(BindKind.fraction);
        final track = colour(m, 'track', at);
        final byLevel = boolean(m, 'fillByLevel', at) ?? false;
        final fill = colour(m, 'fill', at, required: !byLevel) ?? 'accent';
        final thickness = number(m, 'thickness', at, min: 1, max: 200) ?? 12;
        final start = number(m, 'start', at, min: -360, max: 360) ?? 135;
        final sweep = number(m, 'sweep', at, min: 1, max: 360) ?? 270;
        final axis = str(m, 'axis', at, oneOf: const {'horizontal', 'vertical'}) ?? 'horizontal';
        final count = integer(m, 'count', at, min: 2, max: 40) ?? 10;
        if (b == null || rect == null) return null;
        return PackGauge(at, rect, when, entrance,
            kind: kind, bind: b, track: track, fill: fill, fillByLevel: byLevel, thickness: thickness, start: start, sweep: sweep, axis: axis, count: count);
      case 'shape':
        final shape = str(m, 'shape', at, required: true, oneOf: const {'rect', 'rrect', 'circle', 'line', 'poly'});
        final fill = colour(m, 'fill', at), stroke = colour(m, 'stroke', at);
        final strokeWidth = number(m, 'strokeWidth', at, min: 0, max: 64) ?? (stroke == null ? 0 : 2);
        final radius = number(m, 'radius', at, max: 400) ?? 0;
        final points = <Offset>[];
        if (shape == 'poly') {
          if (list(m, 'points', at, max: PackCore.maxPolyPoints, required: true) case final pl?) {
            for (final (i, p) in pl.indexed) {
              if (p is! List || p.length != 2 || p.any((n) => n is! num || !n.isFinite)) {
                bad('$at.points[$i]', 'A point is [x, y] inside the shape\'s rect.');
                continue;
              }
              final o = Offset((p[0] as num).toDouble(), (p[1] as num).toDouble());
              if (rect != null && !(Offset.zero & rect.size).inflate(0.01).contains(o)) {
                bad('$at.points[$i]', 'A point is [x, y] inside the shape\'s rect.');
                continue;
              }
              points.add(o);
            }
            if (pl.length < 3) bad(_join(at, 'points'), 'A poly has 3 to ${PackCore.maxPolyPoints} points.');
          }
        } else if (m.containsKey('points')) {
          bad(_join(at, 'points'), 'Only a poly has points.');
        }
        if (fill == null && stroke == null) bad(at, 'A shape is filled, stroked or both.');
        if (shape == null || rect == null) return null;
        return PackShape(at, rect, when, entrance, shape: shape, fill: fill, stroke: stroke, strokeWidth: strokeWidth, radius: radius, points: points);
      case 'image':
        final a = asset(m, 'asset', at, required: true);
        final fit = str(m, 'fit', at, oneOf: const {'cover', 'contain', 'fill'}) ?? 'cover';
        final opacity = number(m, 'opacity', at, max: 1) ?? 1;
        if (a == null || rect == null) return null;
        return PackImageElement(at, rect, when, entrance, asset: a, fit: fit, opacity: opacity);
      case 'control':
        final name = m['name'];
        if (name is! String || !PackCore.controlFloors.containsKey(name)) {
          refuse(PackRule.unknownKind, _join(at, 'name'), '"$name" is not a control this OpenDash knows: the pack $_newer.');
          return null;
        }
        final style = <String, Object>{};
        if (m['style'] != null) {
          final sm = map(m['style'], _join(at, 'style'), _styleKeys);
          if (sm != null) {
            for (final k in const ['fill', 'foreground', 'border']) {
              if (colour(sm, k, _join(at, 'style')) case final c?) style[k] = c;
            }
            if (number(sm, 'radius', _join(at, 'style'), max: 400) case final r?) style['radius'] = r;
            if (number(sm, 'labelSize', _join(at, 'style'), min: 1, max: 400) case final s?) style['labelSize'] = s;
            if (str(sm, 'fontFamily', _join(at, 'style'), oneOf: PackCore.families.toSet()) case final f?) style['fontFamily'] = f;
            for (final k in const ['upperCase', 'onGround']) {
              if (boolean(sm, k, _join(at, 'style')) case final b?) style[k] = b;
            }
          }
        }
        List<PackElement> inner(String key, {required bool allowed}) {
          if (m[key] == null) return const [];
          if (!allowed) {
            bad(_join(at, key), 'A $name control holds no "$key".');
            return const [];
          }
          final l = m[key];
          if (l is! List) {
            bad(_join(at, key), 'Expected a list of elements.');
            return const [];
          }
          return _elements(l, _join(at, key), ctx, _Nest.control, inside: name);
        }

        final child = inner('child', allowed: _wrapping.contains(name));
        final childOpen = inner('childOpen', allowed: name == 'modeBadge');
        final figure = inner('figure', allowed: name == 'trip');
        final reset = inner('reset', allowed: name == 'trip');
        if (rect == null) return null;
        return PackControl(at, rect, when, entrance, name: name, style: style, child: child, childOpen: childOpen, figure: figure, reset: reset);
      case 'pages':
        final id = str(m, 'id', at, required: true, max: 24, pattern: _key);
        final dm = m['dot'] == null ? <String, dynamic>{} : map(m['dot'], _join(at, 'dot'), const {'active', 'idle'});
        final active = dm == null ? null : colour(dm, 'active', _join(at, 'dot'));
        final idle = dm == null ? null : colour(dm, 'idle', _join(at, 'dot'));
        final pl = list(m, 'children', at, max: PackCore.maxPages, required: true);
        final pages = <List<PackElement>>[];
        if (pl != null) {
          for (final (i, p) in pl.indexed) {
            if (p is! List) {
              bad('$at.children[$i]', 'A page is a list of elements.');
              continue;
            }
            pages.add(_elements(p, '$at.children[$i]', ctx, _Nest.pages));
          }
        }
        if (id == null || rect == null || pl == null) return null;
        return PackPages(at, rect, when, entrance, id: id, pages: pages, dotActive: active ?? 'bone', dotIdle: idle ?? 'slate');
      default:
        final name = m['name'];
        if (name is! String || !PackArt.names.contains(name)) {
          refuse(PackRule.unknownKind, _join(at, 'name'), '"$name" is not an art this OpenDash knows: the pack $_newer.');
          return null;
        }
        final colors = <String>[];
        if (list(m, 'colors', at, max: 4) case final cl?) {
          for (final (i, c) in cl.indexed) {
            if (colour({'c': c}, 'c', '$at.colors[$i]', required: true) case final s?) colors.add(s);
          }
        }
        if (rect == null) return null;
        return PackArt(at, rect, when, entrance, name: name, colors: colors);
    }
  }
}

enum _Nest { top, pages, control }

class _Face {
  _Face(this.face);
  final PackFace face;
  int count = 0;
  int labels = 0;
}

String _join(String where, String key) => where.isEmpty ? key : '$where.$key';
