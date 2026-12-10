// Copied from OpenDash's lib/theme_pack/ground_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'color_maths.dart';
import 'core_data.dart';
import 'pack_format.dart';
import 'picture_check.dart';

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
    final c = p.colors;
    final weakest = c.stockModes.values.reduce(
      (a, b) => contrast(a, c.ink) <= contrast(b, c.ink) ? a : b,
    );
    for (final region in regions) {
      final (name, ink, need) = region.kind == 'text'
          ? ('ash', c.ash, PackCore.textContrast)
          : ('the weakest mode accent', weakest, PackCore.gaugeContrast);
      final worst = scrimFor(
        picture,
        region.rect,
        room: room,
        ink: c.ink,
        foreground: ink,
        floor: need,
      );
      final at = '$where.${region.id}';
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
      }
    }
  }
  return (
    refusals: capRefusals(refusals),
    scrims: {
      for (final MapEntry(:key, :value) in scrims.entries)
        key: math.min(1.0, double.parse((value + extra).toStringAsFixed(2))),
    },
  );
}
