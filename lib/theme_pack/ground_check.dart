// Copied from OpenDash's lib/theme_pack/ground_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'color_maths.dart';
import 'core_data.dart';
import 'pack_format.dart';
import 'palette_check.dart';
import 'picture_check.dart';

/// What [region] is read in under [c]: its own inks, or its kind's, each
/// with the contrast it is held to.
List<(String, Color, double)> regionInks(CoreRegion region, PackColors c) {
  final weakest = c.stockModes.values.reduce(
    (a, b) => contrast(a, c.ink) <= contrast(b, c.ink) ? a : b,
  );
  if (region.inks.isEmpty) {
    return region.kind == 'text'
        ? [('ash', c.ash, PackCore.textContrast)]
        : [('the weakest mode accent', weakest, PackCore.gaugeContrast)];
  }
  return [
    for (final MapEntry(:key, :value) in region.inks.entries)
      key == 'accent'
          ? ('the weakest mode accent', weakest, value)
          : (key, c.role(key) ?? c.bone, value),
  ];
}

/// A picture under a layout OpenDash draws itself (Classic, Apex, the lock
/// screen): each region stands in for what core draws there. Text is held as
/// the palette's caption grey at 4.5:1, a gauge or accent text as its
/// weakest stock accent at 3:1. Since a wallpaper remains visible in every
/// dashboard state, the same frosted surface is checked for parked and riding
/// use. The strength each region needs is keyed by its id, with [extra] on top.
({List<PackRefusal> refusals, Map<String, double> scrims}) checkGroundUnder(
  List<CoreRegion> regions,
  List<PackPalette> palettes,
  PackPicture picture, {
  String where = 'picture',
  double extra = 0,
  Rect room = const Rect.fromLTWH(0, 0, 1280, 768),
}) {
  final refusals = <PackRefusal>[];
  final scrims = <String, double>{};
  if (picture.width < 1 ||
      picture.height < 1 ||
      picture.rgba.length != picture.width * picture.height * 4) {
    return (
      refusals: [
        PackRefusal(
          PackRule.picture,
          where,
          'The picture\'s pixels do not match its size.',
        ),
      ],
      scrims: scrims,
    );
  }
  for (final p in palettes) {
    for (final region in regions) {
      for (final (name, ink, need) in regionInks(region, p.colors)) {
        final worst = scrimFor(
          picture,
          region.rect,
          room: room,
          ink: p.colors.ink,
          foreground: ink,
          floor: need,
          within: region.ring?.contains,
        );
        final at = '$where.${region.id}';
        if (worst == null &&
            PackCore.solidBacks(region.id, name) &&
            contrast(ink, p.colors.ink) + 1e-9 >= need) {
          scrims[PackCore.solid(region.id)] = 1;
          scrims[region.id] ??= 0;
          continue;
        }
        if (worst == null) {
          refusals.add(
            PackRefusal(
              PackRule.picture,
              at,
              '$name over the picture does not reach ${need.toStringAsFixed(1)}:1 even over the theme surface.',
              palette: p.id,
            ),
          );
        } else {
          scrims[region.id] = math.max(scrims[region.id] ?? 0, worst);
          if (worst > 0 &&
              (!PackCore.haloed(region.id) ||
                  scrimFor(
                        picture,
                        region.rect,
                        room: room,
                        ink: p.colors.ink,
                        foreground: ink,
                        floor: need,
                        within: region.ring?.contains,
                        halo: true,
                      ) ==
                      null)) {
            scrims[PackCore.pill(region.id)] = 1;
          }
        }
      }
    }
  }
  return (
    refusals: capRefusals(refusals),
    scrims: {
      for (final MapEntry(:key, :value) in scrims.entries)
        key: key.endsWith(PackCore.pillMark) || key.endsWith(PackCore.solidMark)
            ? value
            : math.min(1.0, double.parse((value + extra).toStringAsFixed(2))),
    },
  );
}
