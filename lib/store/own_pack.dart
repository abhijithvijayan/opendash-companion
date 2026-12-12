import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/services.dart';

import '../theme_pack/ground_check.dart';
import '../theme_pack/pack_check.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/palette_check.dart';
import 'pack_handoff.dart' show cleanText, sha256Hex;
import 'builtin_grounds.dart';
import 'picture.dart';

typedef PackChecked = ({Pack? pack, List<PackRefusal> refusals});
typedef GroundChecked = ({
  List<PackRefusal> refusals,
  Map<String, double> scrims,
});

String? _photoFirstTemplate;

Future<String> loadPhotoFirstTemplate() async {
  final cached = _photoFirstTemplate;
  if (cached != null) return cached;
  final loaded = await rootBundle.loadString(
    'assets/theme-templates/photo-first.json',
  );
  return _photoFirstTemplate ??= loaded;
}

/// An id for a pack named [name]: lower case, dashes, 3 to 24, starting with
/// a letter and never a built-in theme's. Null when [name] has no letter or
/// digit to make one from.
String? packIdFrom(String name) {
  var id = name
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  if (id.isEmpty) return null;
  if (!RegExp(r'^[a-z]').hasMatch(id) || PackCore.builtInIds.contains(id)) {
    id = 'my-$id';
  }
  if (id.length < 3) id = '$id-theme';
  if (id.length > 24) id = id.substring(0, 24).replaceAll(RegExp(r'-+$'), '');
  return id;
}

/// A new theme's id: [packIdFrom]'s, with [suffix] (four hex, made once per
/// theme) so a second theme of the same name never replaces the first.
String newOwnPackId(String base, String suffix) {
  final room = 24 - suffix.length - 1;
  final head = base.length > room
      ? base.substring(0, room).replaceAll(RegExp(r'-+$'), '')
      : base;
  return '$head-$suffix';
}

/// Where a theme file the rider opened is kept on the scooter: apart from
/// the themes they made here (`local`), so a file never replaces one of
/// theirs by sharing its id.
final kOpenedFileSpace = sha256Hex(utf8.encode('opendash-companion:opened-file')).substring(0, 16);

String _hex(Color c) =>
    '#${c.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

Map<String, String> packColorsJson(PackColors c) => {
  for (final r in PackColors.roles) r: _hex(c.role(r)!),
  'diy': _hex(c.diy),
  if (c.brand case final b?) 'brand': _hex(b),
};

/// Palette a picture theme uses for [side] (`dark` or `light`). The day
/// variant separates NORMAL and HYPER for riders with deuteranopia.
PackPalette ownPalette(String side) =>
    side == 'light' ? BuiltInGrounds.wallpaperDay : BuiltInGrounds.classicNight;

/// Mirrors OpenDash's local-glass range for wallpaper readability surfaces.
double wallpaperGlassOpacity(double strength) => strength <= 0
    ? 0
    : 0.10 + (0.90 - 0.10) * strength.clamp(0.0, 1.0).toDouble();

/// The palettes a wallpaper pack carries under [side]. A `both` pack keeps
/// one stable theme id and switches palettes with OpenDash's day/night mode.
List<PackPalette> ownPalettes(String side) => switch (side) {
  'light' => [BuiltInGrounds.wallpaperDay],
  'both' => [BuiltInGrounds.classicNight, BuiltInGrounds.wallpaperDay],
  _ => [BuiltInGrounds.classicNight],
};

bool _hasOwnPalettes(Pack pack) {
  final expected = ownPalettes(pack.appearance);
  return expected.length == pack.palettes.length &&
      expected.every(
        (palette) => pack.palettes.any(
          (actual) =>
              actual.id == (palette.light ? 'day' : 'night') &&
              actual.light == palette.light,
        ),
      );
}

List<Map<String, Object>> _paletteJson(String side) => [
  for (final palette in ownPalettes(side))
    {
      'id': palette.light ? 'day' : 'night',
      'light': palette.light,
      'colors': packColorsJson(palette.colors),
    },
];

bool _isOwnPictureGround(PackGround? ground) => switch (ground) {
  PackImage(asset: 'picture') => true,
  _ => false,
};

/// Whether [pack] is one of the Companion's editable picture themes. Editing
/// can preserve its one picture, name, side and dashboard/lock placement; a
/// general theme file may contain details this editor cannot represent.
bool isEditableOwnPack(Pack pack) {
  if (pack.blurb != 'My picture under Classic' ||
      pack.family != null ||
      pack.baseable ||
      pack.ownPicture ||
      pack.minOpenDash != null ||
      pack.preview != null ||
      pack.charging != null ||
      pack.credits.author != 'Me' ||
      pack.credits.license != 'All rights reserved' ||
      pack.credits.note.isNotEmpty ||
      pack.credits.thirdParty.isNotEmpty ||
      pack.assets.length != 1 ||
      pack.assets['picture']?.type != 'image/png' ||
      !_hasOwnPalettes(pack)) {
    return false;
  }
  if (pack.dash is! PackBase || (pack.dash as PackBase).id != 'classic') {
    return false;
  }

  final hasDashPicture =
      pack.backgrounds.length == 1 &&
      _isOwnPictureGround(pack.backgrounds.single.dark);
  final hasLightDashPicture =
      pack.backgrounds.length == 1 &&
      _isOwnPictureGround(pack.backgrounds.single.light);
  if (hasDashPicture != hasLightDashPicture) return false;
  if (pack.backgrounds.isNotEmpty && !hasDashPicture) return false;

  final lock = pack.lock;
  final hasLockPicture =
      lock != null &&
      lock.elements.isEmpty &&
      _isOwnPictureGround(lock.background?.dark);
  final hasLightLockPicture =
      lock != null &&
      lock.elements.isEmpty &&
      _isOwnPictureGround(lock.background?.light);
  if (hasLockPicture != hasLightLockPicture) return false;
  if (lock != null && !hasLockPicture) return false;

  // A generated pack always has at least one destination for the picture.
  return hasDashPicture || hasLockPicture;
}

/// Whether [pack] is the Companion's editable Photo First layout. It has a
/// named layout so its compact readings leave more of the wallpaper visible.
bool isEditablePhotoFirstPack(Pack pack) {
  if (pack.blurb != 'A photo-first layout with compact readings' ||
      pack.credits.author != 'Me' ||
      pack.credits.license != 'All rights reserved' ||
      pack.credits.note.isNotEmpty ||
      pack.credits.thirdParty.isNotEmpty ||
      pack.assets.length != 1 ||
      pack.assets['picture']?.type != 'image/png' ||
      !_hasOwnPalettes(pack) ||
      pack.dash is! PackElements) {
    return false;
  }
  final dashPicture =
      pack.backgrounds.length == 1 &&
      _isOwnPictureGround(pack.backgrounds.single.dark) &&
      _isOwnPictureGround(pack.backgrounds.single.light);
  final lock = pack.lock;
  final lockPicture =
      lock != null &&
      lock.elements.isEmpty &&
      _isOwnPictureGround(lock.background?.dark) &&
      _isOwnPictureGround(lock.background?.light);
  if (!dashPicture && !lockPicture) return false;
  final elements = (pack.dash as PackElements).elements;
  // The unit stands on the speed's baseline now; before 2026-12-12 it was
  // a readout of its own under it.
  return elements.any((e) => e is PackReadout && e.bind == 'hero.text') &&
      elements.any(
        (e) =>
            e is PackReadout &&
            (e.bind == 'hero.unit' ||
                e.suffix.any((s) => s.bind == 'hero.unit')),
      ) &&
      elements.any((e) => e is PackControl && e.name == 'modeBadge');
}

bool isEditableCompanionPack(Pack pack) =>
    isEditableOwnPack(pack) || isEditablePhotoFirstPack(pack);

/// Measures text with Flutter on the main isolate, then checks all picture
/// pixels off the UI thread. TextPainter is not available in a worker isolate.
Future<GroundChecked> checkPackPictureOffThread(
  Pack pack,
  Map<String, PackPicture> pictures,
) async => (await checkPackPicturesOffThread(pack, [pictures])).single;

/// Measures the layout once, then checks several candidate image treatments
/// in one worker isolate.
Future<List<GroundChecked>> checkPackPicturesOffThread(
  Pack pack,
  List<Map<String, PackPicture>> pictures,
) async => (await checkPackOptionPicturesOffThread([pack], [pictures])).single;

/// Measures each layout on the UI isolate, then checks all layout and picture
/// combinations together in one worker isolate.
Future<List<List<GroundChecked>>> checkPackOptionPicturesOffThread(
  List<Pack> packs,
  List<List<Map<String, PackPicture>>> picturesByPack,
) async {
  final flat = await checkPackJobsOffThread([
    for (var i = 0; i < packs.length; i++)
      for (final pictures in picturesByPack[i]) (packs[i], pictures),
  ]);
  var at = 0;
  return [
    for (var i = 0; i < packs.length; i++)
      [for (final _ in picturesByPack[i]) flat[at++]],
  ];
}

/// Text sizes measured on the UI isolate, for checks in a worker: the same
/// text in the same face measures the same whatever the palette.
final _sizes = <String, Size>{};
final _measuredPacks = Expando<bool>();

Size _measured(
  String text, {
  required String family,
  required double size,
  required int weight,
  required bool tabular,
  double spacing = 0,
  double? height,
}) => _sizes[_measureKey(text, family, size, weight, tabular, spacing, height)] ??=
    painterMeasure(
      text,
      family: family,
      size: size,
      weight: weight,
      tabular: tabular,
      spacing: spacing,
      height: height,
    );

/// Each pack checked over its pictures, in one worker isolate. Each pack's
/// text is measured here first, with stand-in pictures: a pack whose layout
/// and palettes were measured before is not measured again.
Future<List<GroundChecked>> checkPackJobsOffThread(
  List<(Pack, Map<String, PackPicture>)> jobs,
) async {
  const pixel = [0, 0, 0, 255];
  for (final (pack, pictures) in jobs) {
    if (_measuredPacks[pack] ?? false) continue;
    _measuredPacks[pack] = true;
    checkPackFully(
      pack,
      pictures: {
        for (final key in pictures.keys)
          key: PackPicture(1, 1, Uint8List.fromList(pixel)),
      },
      measure: _measured,
    );
  }
  final sizes = Map.of(_sizes);
  return Isolate.run(
    () => [
      for (final (pack, pictures) in jobs)
        checkPackFully(
          pack,
          pictures: pictures,
          measure:
              (
                text, {
                required family,
                required size,
                required weight,
                required tabular,
                spacing = 0,
                height,
              }) =>
                  sizes[_measureKey(
                    text,
                    family,
                    size,
                    weight,
                    tabular,
                    spacing,
                    height,
                  )] ??
                  Size.infinite,
        ),
    ],
  );
}

String _measureKey(
  String text,
  String family,
  double size,
  int weight,
  bool tabular,
  double spacing,
  double? height,
) => '$family|$size|$weight|$tabular|$spacing|$height|$text';

/// Builds a Photo First theme with the supplied wallpaper and one palette.
/// The layout and its element positions come from the checked template.
Future<Uint8List> photoFirstPackBytes({
  required String id,
  required int version,
  required String name,
  required String side,
  required Uint8List png,
  required bool dash,
  required bool lock,
}) async {
  final j = jsonDecode(await loadPhotoFirstTemplate()) as Map<String, dynamic>;
  final palettes = _paletteJson(side);
  j['id'] = id;
  j['version'] = version;
  j['name'] = cleanText(name, 24);
  j['appearance'] = side;
  j['palettes'] = palettes;
  j['assets'] = {
    'picture': {'type': 'image/png', 'data': base64.encode(png)},
  };
  if (dash) {
    j['background'] = {'image': 'picture'};
  } else {
    j.remove('background');
  }
  if (lock) {
    j['lock'] = {
      'background': {'image': 'picture'},
    };
  } else {
    j.remove('lock');
  }
  return Uint8List.fromList(utf8.encode(jsonEncode(j)));
}

/// A reopened theme advances past its file version, this phone's send/save
/// history and the version the scooter says it has ([onScooter]: after a
/// reinstall, from a second phone, or a send whose answer never came).
int nextOwnPackVersion(int nextLocal, {int? previous, int? onScooter}) => [
  nextLocal,
  (previous ?? 0) + 1,
  (onScooter ?? 0) + 1,
].reduce((a, b) => a > b ? a : b);

/// A pack of the rider's own: Classic's layout, Classic's night or day
/// palette, and [png] under the dash, the lock or both.
Uint8List ownPackBytes({
  required String id,
  required int version,
  required String name,
  required String side,
  required Uint8List png,
  required bool dash,
  required bool lock,
  String author = 'Me',
}) {
  return utf8.encode(
    jsonEncode({
      'format': 1,
      'id': id,
      'version': version,
      'name': name,
      'blurb': 'My picture under Classic',
      'credits': {'author': author, 'license': 'All rights reserved'},
      'appearance': side,
      'palettes': _paletteJson(side),
      'assets': {
        'picture': {'type': 'image/png', 'data': base64.encode(png)},
      },
      if (dash) 'background': {'image': 'picture'},
      'dash': {'base': 'classic'},
      if (lock)
        'lock': {
          'background': {'image': 'picture'},
        },
    }),
  );
}

/// A picture under built-in [theme]'s dash and / or lock, for [side], as
/// OpenDash checks it when it arrives. The dashboard photo remains visible
/// while riding and uses the same locally frosted readability surfaces.
/// [palettes] in place of [theme]'s: a pack's own, for a pack of the rider's.
GroundChecked checkOwnPicture(
  String theme,
  String side,
  PackPicture picture, {
  required bool dash,
  required bool lock,
  double extra = 0,
  List<PackPalette>? palettes,
}) {
  palettes ??= BuiltInGrounds.palettes(theme, side);
  final refusals = <PackRefusal>[];
  final scrims = <String, double>{};
  if (dash) {
    final r = checkGroundUnder(
      BuiltInGrounds.regions(theme),
      palettes,
      picture,
      where: 'picture',
      extra: extra,
    );
    refusals.addAll(r.refusals);
    scrims.addAll({for (final e in r.scrims.entries) 'dash.${e.key}': e.value});
  }
  if (lock) {
    final r = checkGroundUnder(
      PackCore.lockRegions,
      palettes,
      picture,
      where: 'lock',
      extra: extra,
    );
    refusals.addAll(r.refusals);
    scrims.addAll({for (final e in r.scrims.entries) 'lock.${e.key}': e.value});
  }
  return (refusals: refusals, scrims: scrims);
}

/// Whether OpenDash draws a pack with a layout of its own: since its phase 3.
/// A pack on another pack's layout (`dash.base` other than Classic) still
/// waits for a newer OpenDash.
const kLayoutPacks = true;

/// A `.odtheme` read and checked as OpenDash will on arrival: parsed, its
/// pictures drawn as OpenDash draws them ([decode]), then checked. A pack
/// for a newer OpenDash than [scooterBuild] is held back too.
///
/// [fromGallery]: the pack's hash is in the gallery's verified index, so it
/// may take the id of a built-in theme that moved to the gallery, as
/// OpenDash allows for such a pack.
Future<PackChecked> checkPackBytes(
  List<int> bytes, {
  Future<PackPicture?> Function(Uint8List) decode = recodeCover,
  int? scooterBuild,
  bool fromGallery = false,
}) async {
  final parsed = parsePack(bytes, fromGallery: fromGallery);
  final pack = parsed.pack;
  if (pack == null) return parsed;
  PackChecked refuse(PackRule rule, String where, String message) =>
      (pack: pack, refusals: [PackRefusal(rule, where, message)]);
  final classicBase = switch (pack.dash) {
    PackBase(id: 'classic') => true,
    _ => false,
  };
  if (!kLayoutPacks && !classicBase) {
    return refuse(
      PackRule.format,
      'dash',
      'It has a layout of its own, which OpenDash cannot draw yet.',
    );
  }
  if (pack.dash case PackBase(:final id) when id != 'classic') {
    return refuse(
      PackRule.format,
      'dash',
      "It is drawn on another theme's layout, which OpenDash cannot draw yet.",
    );
  }
  if (pack.minOpenDash case final min?
      when scooterBuild != null && scooterBuild < min) {
    return refuse(
      PackRule.format,
      'minOpenDash',
      'It needs a newer OpenDash than the one on the scooter.',
    );
  }
  final pictures = <String, PackPicture>{};
  for (final MapEntry(:key, :value) in pack.assets.entries) {
    final p = await decode(value.data);
    if (p == null) {
      return refuse(
        PackRule.picture,
        'assets.$key',
        'The picture "$key" could not be read.',
      );
    }
    pictures[key] = p;
  }
  final checked = checkPackFully(pack, pictures: pictures);
  if (checked.refusals.isNotEmpty) {
    return (pack: pack, refusals: checked.refusals);
  }
  if (pack.lock?.background case final lockBg?) {
    for (final p in pack.palettes) {
      if ((p.light ? lockBg.light : lockBg.dark) case PackImage(:final asset)) {
        final picture = pictures[asset];
        if (picture == null) {
          return refuse(
            PackRule.picture,
            'assets.$asset',
            'The picture was not decoded.',
          );
        }
        final r = checkGroundUnder(
          PackCore.lockRegions,
          [p],
          picture,
          where: 'lock',
        );
        if (r.refusals.isNotEmpty) return (pack: pack, refusals: r.refusals);
      }
    }
  }
  return (pack: pack, refusals: const <PackRefusal>[]);
}

const _areas = {
  'speed': 'the speed dial',
  'mode-ladder': 'the ride modes',
  'widget-pages': 'the side panel',
  'trip-strip': 'the trip row',
  'power': 'the power band',
  'hero': 'the speed',
  'mode': 'the ride mode',
  'panel': 'the side panel',
  'card': 'the range card',
  'emergency': 'Emergency',
  'way-out': 'the way out',
  'heading': 'the heading',
  'brightness': 'the brightness key',
  'face': 'the lock face',
  'face-time': 'the lock-screen time',
  'face-date': 'the lock-screen date',
  'face-battery': 'the lock-screen battery reading',
  'face-range': 'the lock-screen range reading',
  'face-charge': 'the lock-screen charging status',
  'face-status': 'the lock-screen status',
  'keypad': 'the passcode keypad',
};

/// [r] in words a rider can act on.
String plainRefusal(PackRefusal r) {
  if (r.rule == PackRule.textFit) {
    final block = RegExp(
      r'Core draws ([a-zA-Z]+) in at least (\d+)x(\d+); the rect is (\d+)x(\d+)\.',
    ).firstMatch(r.message);
    if (block != null) {
      final label = switch (block.group(1)) {
        'temps' => 'temperature readings',
        'todayModes' => 'ride modes',
        'chargeRanges' => 'charging ranges',
        'chargeHistory' => 'charge history',
        _ => 'this display',
      };
      return 'OpenDash needs at least ${block.group(2)} × ${block.group(3)} layout pixels for the $label; this layout gives them ${block.group(4)} × ${block.group(5)}. Choose Balanced or give these readings more room.';
    }
    final text = RegExp(r'takes (\d+)x(\d+); the rect is (\d+)x(\d+)\.')
        .firstMatch(r.message);
    if (text != null) {
      final label = _readingName(r.where);
      return 'OpenDash needs at least ${text.group(1)} × ${text.group(2)} layout pixels for the $label; its box is ${text.group(3)} × ${text.group(4)}. Choose Balanced or give this reading more room.';
    }
  }
  if (r.rule == PackRule.textFloor) {
    final sizes = RegExp(r'Text of (\d+) px; text is at least (\d+) px')
        .firstMatch(r.message);
    if (sizes != null) {
      return 'The text is ${sizes.group(1)} px high; OpenDash needs at least ${sizes.group(2)} px for a readable dashboard. Increase its size or choose Balanced.';
    }
  }
  if (r.rule != PackRule.picture) return r.message;
  if (r.message.contains('theme surface')) {
    return 'This theme’s colours do not meet contrast on its own background. Choose another palette or theme.';
  }
  if (!r.message.contains('scrim')) return r.message;
  final parts = r.where.split('.');
  final area = parts.last.startsWith('keypad-')
      ? 'the passcode keys'
      : _areas[parts.last] ?? parts.last;
  final screen = parts.first == 'lock'
      ? 'on the lock screen'
      : 'on the dashboard';
  return 'Text would not be readable over ${area.startsWith('the') ? area : 'the $area'} $screen, even under the most scrim OpenDash adds. '
      'Try a calmer part of the picture, zoom in, or the other side (dark or light).';
}

String _readingName(String where) {
  final element = RegExp(r'\((?:readout|label) ([^)]+)\)')
      .firstMatch(where)
      ?.group(1);
  final binding = element?.split(' ').first;
  return switch (binding) {
    'hero.text' => 'speed reading',
    'hero.unit' => 'speed unit',
    'battery.soc' || 'battery.value' => 'battery reading',
    'range.value' || 'range.unit' => 'range reading',
    'power.kw' => 'power reading',
    'mode.label' => 'ride mode',
    'temps.text' || 'temps.unit' => 'temperature reading',
    _ => 'reading',
  };
}
