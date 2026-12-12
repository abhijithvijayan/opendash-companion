import 'dart:convert';
import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:image/image.dart' as img;

import '../theme_pack/ground_check.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/palette_check.dart';
import 'own_pack.dart';
import 'pack_handoff.dart' show cleanText;
import 'picture.dart';

const kSetBlurb = 'My pictures under Classic';
const kPhotoFirstSetBlurb = 'A photo-first layout with my pictures';

/// The most pictures a set holds: each is one background and one picture.
const kSetMaxPictures = PackCore.maxBackgrounds < PackCore.maxAssets
    ? PackCore.maxBackgrounds
    : PackCore.maxAssets;

/// A picture's name, as OpenDash writes it under its tile.
const kPictureNameMax = PackCore.maxLabelChars;

/// Live checks measure each crop at a quarter of the panel each way.
const kSetLiveSize = Size(320, 192);

const kSetShades = [
  0.0, 0.05, 0.10, 0.15, 0.20, 0.25, 0.30, 0.35, 0.40, //
  0.45, 0.50, 0.55, 0.60, 0.65, 0.70, 0.75, 0.80,
];

/// A short name for a picture from its file's: no extension, no leading
/// number, words kept whole within [kPictureNameMax]. `Picture <number>`
/// when there is nothing to make one from.
String pictureNameFrom(String fileName, {int number = 1}) {
  var base = fileName.split(RegExp(r'[/\\]')).last;
  base = base
      .replaceFirst(RegExp(r'\.[A-Za-z0-9]{1,5}$'), '')
      .replaceAll(RegExp(r'[_\-.+~]+'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .replaceFirst(RegExp(r'^\d+ (?=\D)'), '');
  base = cleanText(base, 200);
  if (!RegExp(r'[\p{L}\p{N}]', unicode: true).hasMatch(base)) {
    return 'Picture $number';
  }
  if (base.runes.length > kPictureNameMax) {
    var out = '';
    for (final w in base.split(' ')) {
      final next = out.isEmpty ? w : '$out $w';
      if (next.runes.length > kPictureNameMax) break;
      out = next;
    }
    base = out.isEmpty ? cleanText(base, kPictureNameMax) : out;
  }
  return base[0].toUpperCase() + base.substring(1);
}

/// The hue [p] leans to, for its palettes' ink: each pixel's hue weighted
/// by its colourfulness. Null for a picture too grey for one to show.
double? pictureHue(PackPicture p) {
  var x = 0.0, y = 0.0, n = 0;
  for (var i = 0; i < p.rgba.length; i += 16) {
    final hsv = HSVColor.fromColor(
      Color.fromARGB(255, p.rgba[i], p.rgba[i + 1], p.rgba[i + 2]),
    );
    final w = hsv.saturation * hsv.value;
    x += w * math.cos(hsv.hue * math.pi / 180);
    y += w * math.sin(hsv.hue * math.pi / 180);
    n++;
  }
  if (n == 0 || math.sqrt(x * x + y * y) / n < 0.04) return null;
  return (math.atan2(y, x) * 180 / math.pi) % 360;
}

double _hueGap(double? a, double? b) {
  if (a == null || b == null) return a == b ? 0 : 181;
  final d = (a - b).abs() % 360;
  return d > 180 ? 360 - d : d;
}

double? _meanHue(Iterable<double?> hues) {
  final known = hues.whereType<double>().toList();
  if (known.isEmpty) return null;
  var x = 0.0, y = 0.0;
  for (final h in known) {
    x += math.cos(h * math.pi / 180);
    y += math.sin(h * math.pi / 180);
  }
  return (math.atan2(y, x) * 180 / math.pi) % 360;
}

/// Which palettes each picture wears: its own where they fit in
/// [PackCore.maxPalettes] ([perGroup] each), else shared with the picture
/// nearest in hue. Group numbers follow the pictures' order.
({List<int> groups, List<double?> hues}) paletteGroups(
  List<double?> hues,
  int perGroup,
) {
  final max = PackCore.maxPalettes ~/ perGroup;
  final groups = [
    for (var i = 0; i < hues.length; i++) [i],
  ];
  double? hueOf(List<int> g) => _meanHue(g.map((i) => hues[i]));
  while (groups.length > max) {
    var best = (0, 1);
    var gap = double.infinity;
    for (var a = 0; a < groups.length; a++) {
      for (var b = a + 1; b < groups.length; b++) {
        final d = _hueGap(hueOf(groups[a]), hueOf(groups[b]));
        if (d < gap) {
          gap = d;
          best = (a, b);
        }
      }
    }
    groups[best.$1].addAll(groups.removeAt(best.$2));
  }
  final of = List.filled(hues.length, 0);
  for (final (n, g) in groups.indexed) {
    for (final i in g) {
      of[i] = n;
    }
  }
  return (groups: of, hues: [for (final g in groups) hueOf(g)]);
}

PackColors _withInk(PackColors c, Color ink) => PackColors(
  light: c.light,
  ink: ink,
  inkLift: c.inkLift,
  bone: c.bone,
  ash: c.ash,
  slate: c.slate,
  eco: c.eco,
  normal: c.normal,
  sport: c.sport,
  hyper: c.hyper,
  charging: c.charging,
  parked: c.parked,
  critical: c.critical,
  warning: c.warning,
  brand: c.brand,
  diyColor: c.diyColor,
  extras: c.extras,
);

/// A picture's own palettes for [side]: a picture theme's, their ground
/// turned to [hue] at the same lightness, so its glass sits in the
/// picture's colour.
List<PackPalette> setPalettes(String side, double? hue, String group, String name) => [
  for (final base in ownPalettes(side))
    PackPalette(
      '$group-${base.light ? 'day' : 'night'}',
      hue == null
          ? base.colors
          : _withInk(
              base.colors,
              HSLColor.fromColor(base.colors.ink).withHue(hue).toColor(),
            ),
      name: '$name ${base.light ? 'day' : 'night'}',
    ),
];

String _hueName(double? hue) {
  if (hue == null) return 'Grey';
  const names = [
    (15.0, 'Red'), (45.0, 'Orange'), (70.0, 'Yellow'), (160.0, 'Green'), //
    (195.0, 'Teal'), (255.0, 'Blue'), (290.0, 'Purple'), (335.0, 'Pink'),
  ];
  for (final (to, name) in names) {
    if (hue < to) return name;
  }
  return 'Red';
}

/// A picture of a set as it goes in the file.
typedef SetPicture = ({String name, Uint8List bytes, String type, int group});

/// A picture set: [pictures] in order, each a background with its group's
/// palettes ([groupHues]), on Classic's layout or Photo First's. [lock]
/// lets the lock screen show the chosen picture; without it the lock is
/// plain.
Future<Uint8List> pictureSetBytes({
  required String id,
  required int version,
  required String name,
  required String side,
  required bool photoFirst,
  required bool lock,
  required List<SetPicture> pictures,
  required List<double?> groupHues,
}) async {
  // A palette worn by one picture is named after it; one that pictures
  // share, after its colour, so its name never points at another picture.
  final members = <int, int>{};
  for (final p in pictures) {
    members[p.group] = (members[p.group] ?? 0) + 1;
  }
  final groupNames = <int, String>{};
  final taken = <String>{};
  for (final p in pictures) {
    if (groupNames.containsKey(p.group)) continue;
    final base = members[p.group] == 1 ? p.name : _hueName(groupHues[p.group]);
    var n = base;
    for (var k = 2; taken.contains(n); k++) {
      n = '$base $k';
    }
    taken.add(n);
    groupNames[p.group] = n;
  }
  final palettes = [
    for (final MapEntry(key: g, value: n) in groupNames.entries)
      ...setPalettes(side, groupHues[g], 'set${g + 1}', n),
  ];
  String paletteOf(int g, bool light) =>
      'set${g + 1}-${light ? 'day' : 'night'}';
  final j = photoFirst
      ? jsonDecode(await loadPhotoFirstTemplate()) as Map<String, dynamic>
      : <String, dynamic>{'format': 1, 'dash': {'base': 'classic'}};
  j.remove('background');
  j.remove('lock');
  j['id'] = id;
  j['version'] = version;
  j['name'] = cleanText(name, 24);
  j['blurb'] = photoFirst ? kPhotoFirstSetBlurb : kSetBlurb;
  j['credits'] = {'author': 'Me', 'license': 'All rights reserved'};
  j['appearance'] = side;
  j['palettes'] = [
    for (final p in palettes)
      {
        'id': p.id,
        'name': p.name,
        'light': p.light,
        'colors': packColorsJson(p.colors),
      },
  ];
  j['assets'] = {
    for (final (i, p) in pictures.indexed)
      'picture${i + 1}': {'type': p.type, 'data': base64.encode(p.bytes)},
  };
  j['backgrounds'] = [
    for (final (i, p) in pictures.indexed)
      {
        'id': 'picture${i + 1}',
        'name': cleanText(p.name, kPictureNameMax),
        'image': 'picture${i + 1}',
        'palette': switch (side) {
          'both' => {
            'dark': paletteOf(p.group, false),
            'light': paletteOf(p.group, true),
          },
          'light' => paletteOf(p.group, true),
          _ => paletteOf(p.group, false),
        },
      },
  ];
  // With the picture on the lock, OpenDash shows the chosen one there (a
  // set without lock.background); without, the lock stays plain.
  if (!lock) {
    j['lock'] = {
      'background': {'color': 'ink'},
    };
  }
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

/// Whether [pack] is a picture set made here, so it can be edited again.
bool isEditablePictureSet(Pack pack) {
  if ((pack.blurb != kSetBlurb && pack.blurb != kPhotoFirstSetBlurb) ||
      pack.credits.author != 'Me' ||
      pack.credits.license != 'All rights reserved' ||
      pack.credits.note.isNotEmpty ||
      pack.credits.thirdParty.isNotEmpty ||
      pack.backgrounds.length < 2 ||
      pack.assets.length != pack.backgrounds.length) {
    return false;
  }
  final photoFirst = pack.blurb == kPhotoFirstSetBlurb;
  if (photoFirst
      ? pack.dash is! PackElements
      : pack.dash is! PackBase || (pack.dash as PackBase).id != 'classic') {
    return false;
  }
  for (final (i, b) in pack.backgrounds.indexed) {
    final key = 'picture${i + 1}';
    if (!b.paired ||
        b.dark is! PackImage ||
        (b.dark as PackImage).asset != key ||
        b.light is! PackImage ||
        (b.light as PackImage).asset != key ||
        pack.assets[key] == null) {
      return false;
    }
  }
  final lock = pack.lock;
  if (lock == null) return true;
  if (lock.elements.isNotEmpty) return false;
  // Plain (made here since 2026-12-13), or the first picture (before).
  final dark = lock.background?.dark;
  return dark is PackSolid || (dark is PackImage && dark.asset == 'picture1');
}

/// A set's pictures in order, each with its name.
List<({String name, Uint8List bytes})> setPictures(Pack pack) => [
  for (final (i, b) in pack.backgrounds.indexed)
    (name: b.name, bytes: pack.assets['picture${i + 1}']!.data),
];

/// [p] as a JPEG, encoded in a worker isolate.
Future<Uint8List> encodeJpeg(PackPicture p, {int quality = 85}) {
  final rgba = Uint8List.fromList(p.rgba);
  final w = p.width, h = p.height;
  return Isolate.run(
    () => img.encodeJpg(
      img.Image.fromBytes(
        width: w,
        height: h,
        bytes: rgba.buffer,
        numChannels: 4,
      ),
      quality: quality,
    ),
  );
}

/// A photo of a set as the rider placed it. [shade]: the dark overlay they
/// chose; null for the least that passes.
class SetPhoto {
  const SetPhoto(this.image, this.crop, {this.shade});
  final ui.Image image;
  final Rect crop;
  final double? shade;
}

typedef PhotoTuned = ({double shade, GroundChecked result});

/// What a set was tuned to: one layout and side, each photo's shade and
/// check, and the palettes each wears.
class SetTuning {
  const SetTuning({
    required this.photoFirst,
    required this.side,
    required this.groups,
    required this.groupHues,
    required this.photos,
  });
  final bool photoFirst;
  final String side;
  final List<int> groups;
  final List<double?> groupHues;
  final List<PhotoTuned> photos;

  bool get passes => photos.every((p) => p.result.refusals.isEmpty);

  /// The first photo that does not pass, or null.
  int? get failing {
    for (final (i, p) in photos.indexed) {
      if (p.result.refusals.isNotEmpty) return i;
    }
    return null;
  }

  double get totalShade => photos.fold(0, (t, p) => t + p.shade);
  double get glass => photos.fold(
    0,
    (t, p) => t + p.result.scrims.values.fold(0.0, (a, b) => a + b),
  );
  int get refusals => photos.fold(0, (t, p) => t + p.result.refusals.length);
}

const _stand = 'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg==';

/// Tunes a set as the single-photo editor tunes one picture: for each photo
/// the least dark overlay with which OpenDash's check passes, under its own
/// palettes, and the layout and side for the whole set that dim the photos
/// least. Each photo is checked alone: OpenDash judges each background only
/// with its own palettes, on the dash and, with the picture on the lock, on
/// the lock screen too, where OpenDash shows the chosen one. Results are
/// kept, so moving one photo checks that photo again, not the set.
class PictureSetTuner {
  final _base = <String, ({PackPicture rgba, double? hue})>{};
  final _packs = <String, Pack?>{};
  final _done = <String, PhotoTuned>{};

  String _baseKey(SetPhoto p) => '${identityHashCode(p.image)}|${p.crop}';

  Future<SetTuning> tune(
    List<SetPhoto> photos, {
    required bool lock,
    bool? photoFirst,
    String? side,
    Size size = kSetLiveSize,
  }) async {
    final bases = <({PackPicture rgba, double? hue})>[];
    for (final p in photos) {
      final key = '${_baseKey(p)}|$size';
      bases.add(
        _base[key] ??= await () async {
          final r = await renderCrop(p.image, p.crop, size: size, png: false);
          return (rgba: r.rgba, hue: pictureHue(r.rgba));
        }(),
      );
    }
    final hues = [for (final b in bases) b.hue];
    final options = [
      for (final pf in photoFirst == null ? const [true, false] : [photoFirst])
        for (final sd in side == null ? const ['both', 'dark', 'light'] : [side])
          (photoFirst: pf, side: sd),
    ];

    final jobs = <_Job>[];
    final tunings = <(({bool photoFirst, String side}), List<int>, List<double?>, List<String>)>[];
    for (final o in options) {
      final g = paletteGroups(hues, o.side == 'both' ? 2 : 1);
      final keys = <String>[];
      for (final (i, p) in photos.indexed) {
        final gh = g.hues[g.groups[i]];
        final pack = await _pack(o.photoFirst, o.side, gh);
        final key = [
          _baseKey(p),
          size,
          o.photoFirst,
          o.side,
          gh?.toStringAsFixed(1),
          p.shade,
          if (lock) 'lock',
        ].join('|');
        keys.add(key);
        if (_done.containsKey(key) || jobs.any((j) => j.key == key)) continue;
        jobs.add(
          _Job(
            key,
            pack,
            bases[i].rgba,
            p.shade,
            lock ? setPalettes(o.side, gh, 'set${g.groups[i] + 1}', 'set ${g.groups[i] + 1}') : null,
          ),
        );
      }
      tunings.add((o, g.groups, g.hues, keys));
    }
    await _run(jobs);

    SetTuning? best;
    for (final (o, groups, groupHues, keys) in tunings) {
      final t = SetTuning(
        photoFirst: o.photoFirst,
        side: o.side,
        groups: groups,
        groupHues: groupHues,
        photos: [for (final k in keys) _done[k]!],
      );
      if (best == null || _better(t, best)) best = t;
    }
    return best!;
  }

  static bool _better(SetTuning a, SetTuning b) {
    if (a.passes != b.passes) return a.passes;
    final aFail = a.photos.where((p) => p.result.refusals.isNotEmpty).length;
    final bFail = b.photos.where((p) => p.result.refusals.isNotEmpty).length;
    if (aFail != bFail) return aFail < bFail;
    if (!a.passes && a.refusals != b.refusals) return a.refusals < b.refusals;
    if ((a.totalShade - b.totalShade).abs() > 1e-6) {
      return a.totalShade < b.totalShade;
    }
    // A set's pictures differ: a pair of palettes, day and night, suits
    // them before the least glass does.
    if ((a.side == 'both') != (b.side == 'both')) return a.side == 'both';
    if ((a.glass - b.glass).abs() > 1e-6) return a.glass < b.glass;
    if (a.photoFirst != b.photoFirst) return a.photoFirst;
    return false;
  }

  Future<Pack?> _pack(bool photoFirst, String side, double? hue) async {
    final key = '$photoFirst|$side|${hue?.toStringAsFixed(1)}';
    if (_packs.containsKey(key)) return _packs[key];
    final bytes = await pictureSetBytes(
      id: 'set-preview',
      version: 1,
      name: 'Set preview',
      side: side,
      photoFirst: photoFirst,
      lock: false,
      pictures: [
        (name: 'Picture', bytes: base64.decode(_stand), type: 'image/png', group: 0),
      ],
      groupHues: [hue],
    );
    return _packs[key] = parsePack(bytes).pack;
  }

  /// Checks each job at its shade, or finds the least shade that passes:
  /// none, then the most, then halves between; every job's next check goes
  /// in one batch.
  Future<void> _run(List<_Job> jobs) async {
    for (final j in jobs) {
      j.at = j.manual == null ? 0 : -1;
    }
    var pending = jobs.toList();
    while (pending.isNotEmpty) {
      final results = await _check(pending);
      final next = <_Job>[];
      for (final (k, j) in pending.indexed) {
        final r = results[k];
        final passes = r.refusals.isEmpty;
        if (j.manual != null) {
          _done[j.key] = (shade: j.manual!, result: r);
          continue;
        }
        final last = kSetShades.length - 1;
        if (passes) {
          j.hi = j.at;
          j.passed = r;
        } else {
          j.lo = j.at;
          if (j.failed == null || r.refusals.length <= j.failed!.refusals.length) {
            j.failed = r;
          }
        }
        if (j.at == 0 && passes) {
          _done[j.key] = (shade: 0, result: r);
        } else if (j.at == 0) {
          j.at = last;
          next.add(j);
        } else if (j.at == last && !passes) {
          _done[j.key] = (shade: kSetShades[last], result: j.failed!);
        } else if (j.hi - j.lo <= 1) {
          _done[j.key] = (shade: kSetShades[j.hi], result: j.passed!);
        } else {
          j.at = (j.lo + j.hi) ~/ 2;
          next.add(j);
        }
      }
      pending = next;
    }
  }

  Future<List<GroundChecked>> _check(List<_Job> jobs) async {
    PackPicture pictureOf(_Job j) {
      final shade = j.manual ?? kSetShades[j.at];
      return shade == 0 ? j.base : shadePicture(j.base, shade);
    }

    final pictures = [for (final j in jobs) pictureOf(j)];
    final valid = [
      for (final (k, j) in jobs.indexed)
        if (j.pack != null) (j.pack!, {'picture1': pictures[k]}),
    ];
    final checked = await checkPackJobsOffThread(valid);
    final locks = [
      for (final (k, j) in jobs.indexed)
        if (j.lockPalettes != null) (k, j.lockPalettes!, pictures[k]),
    ];
    final lockResults = locks.isEmpty
        ? const <GroundChecked>[]
        : await _locksOffThread([for (final (_, p, pic) in locks) (p, pic)]);
    final lockChecked = [
      for (final (n, (k, _, _)) in locks.indexed) (k, lockResults[n]),
    ];
    var v = 0;
    final out = <GroundChecked>[];
    for (final (k, j) in jobs.indexed) {
      GroundChecked r = j.pack == null
          ? (
              refusals: const [PackRefusal(PackRule.format, 'file', 'The theme could not be made.')],
              scrims: const <String, double>{},
            )
          : checked[v++];
      for (final (lk, l) in lockChecked) {
        if (lk != k) continue;
        r = (
          refusals: [...r.refusals, ...l.refusals],
          scrims: {
            ...r.scrims,
            for (final e in l.scrims.entries) 'lock.${e.key}': e.value,
          },
        );
      }
      out.add(r);
    }
    return out;
  }
}

/// Each picture under the lock screen's places, with each palette.
Future<List<GroundChecked>> _locksOffThread(
  List<(List<PackPalette>, PackPicture)> jobs,
) => Isolate.run(
  () => [
    for (final (palettes, picture) in jobs)
      checkGroundUnder(PackCore.lockRegions, palettes, picture, where: 'lock'),
  ],
);

class _Job {
  _Job(this.key, this.pack, this.base, this.manual, this.lockPalettes);
  final String key;
  final Pack? pack;
  final PackPicture base;
  final double? manual;
  final List<PackPalette>? lockPalettes;
  int at = 0, lo = 0, hi = kSetShades.length - 1;
  GroundChecked? passed, failed;
}

/// A set ready to send, or why it cannot be.
typedef SetBuilt = ({Uint8List? bytes, String? refusal, List<double> shades});

/// The set as sent: each photo drawn at the panel's size with its tuned
/// shade, as a JPEG, each checked again as OpenDash will decode it. A photo
/// with an automatic shade that fails at full size is darkened until it
/// passes. Pictures are made smaller in file (then in size) until the whole
/// fits in [PackCore.maxBytes].
Future<SetBuilt> buildPictureSet({
  required String id,
  required int version,
  required String name,
  required List<SetPhoto> photos,
  required List<String> names,
  required SetTuning tuning,
  required bool lock,
  Future<PackPicture?> Function(Uint8List) decode = recodeCover,
}) async {
  final shades = [for (final t in tuning.photos) t.shade];
  final lockPalettes = [
    for (final (n, h) in tuning.groupHues.indexed)
      ...setPalettes(tuning.side, h, 'set${n + 1}', 'set ${n + 1}'),
  ];
  const ladder = [(1.0, 85), (1.0, 75), (1.0, 65), (1.0, 55), (0.8, 70), (0.8, 55)];

  Future<Uint8List> jpegOf(int i, double scale, int quality) async {
    final r = await renderCrop(
      photos[i].image,
      photos[i].crop,
      size: kPanel * scale,
      scrim: const Color(0xFF000000),
      scrimAlpha: shades[i],
      png: false,
    );
    return encodeJpeg(r.rgba, quality: quality);
  }

  List<SetPicture> picturesOf(List<Uint8List> jpegs) => [
    for (final (i, b) in jpegs.indexed)
      (name: names[i], bytes: b, type: 'image/jpeg', group: tuning.groups[i]),
  ];

  Future<Uint8List> setOf(List<Uint8List> jpegs) => pictureSetBytes(
    id: id,
    version: version,
    name: name,
    side: tuning.side,
    photoFirst: tuning.photoFirst,
    lock: lock,
    pictures: picturesOf(jpegs),
    groupHues: tuning.groupHues,
  );

  /// Photo [i] alone, checked as OpenDash will: null when it passes.
  Future<PackRefusal?> alone(int i, Uint8List jpeg) async {
    final bytes = await pictureSetBytes(
      id: id,
      version: version,
      name: name,
      side: tuning.side,
      photoFirst: tuning.photoFirst,
      lock: false,
      pictures: [(name: names[i], bytes: jpeg, type: 'image/jpeg', group: 0)],
      groupHues: [tuning.groupHues[tuning.groups[i]]],
    );
    final pack = parsePack(bytes).pack;
    final picture = await decode(jpeg);
    if (pack == null || picture == null) {
      return const PackRefusal(PackRule.picture, 'assets', 'The picture could not be read.');
    }
    final r = (await checkPackJobsOffThread([(pack, {'picture1': picture})])).single;
    if (r.refusals.isNotEmpty) return r.refusals.first;
    if (lock && i == 0) {
      final l = (await _locksOffThread([(lockPalettes, picture)])).single;
      if (l.refusals.isNotEmpty) return l.refusals.first;
    }
    return null;
  }

  var verified = List.filled(photos.length, false);
  for (final (scale, quality) in ladder) {
    final jpegs = [
      for (var i = 0; i < photos.length; i++) await jpegOf(i, scale, quality),
    ];
    if ((await setOf(jpegs)).length > PackCore.maxBytes) continue;
    for (var i = 0; i < photos.length; i++) {
      if (verified[i]) continue;
      var refusal = await alone(i, jpegs[i]);
      if (refusal != null && photos[i].shade == null && shades[i] < kSetShades.last) {
        var lo = shades[i], hi = kSetShades.last;
        shades[i] = hi;
        var top = await jpegOf(i, scale, quality);
        if (await alone(i, top) == null) {
          for (var k = 0; k < 4; k++) {
            final mid = (lo + hi) / 2;
            shades[i] = mid;
            final b = await jpegOf(i, scale, quality);
            if (await alone(i, b) == null) {
              hi = mid;
              top = b;
            } else {
              lo = mid;
            }
          }
          shades[i] = hi;
          jpegs[i] = top;
          refusal = null;
        }
      }
      if (refusal != null) {
        return (
          bytes: null,
          refusal: '“${names[i]}”: ${plainRefusal(refusal)}',
          shades: shades,
        );
      }
      verified[i] = true;
    }
    final bytes = await setOf(jpegs);
    if (bytes.length > PackCore.maxBytes) {
      verified = List.filled(photos.length, false);
      continue;
    }
    final checked = await checkPackBytes(bytes, decode: decode);
    if (checked.refusals.isNotEmpty) {
      return (bytes: null, refusal: plainRefusal(checked.refusals.first), shades: shades);
    }
    return (bytes: bytes, refusal: null, shades: shades);
  }
  return (
    bytes: null,
    refusal: 'These pictures are too detailed to fit in one theme file. Try fewer pictures, or zoom in on the busiest.',
    shades: shades,
  );
}
