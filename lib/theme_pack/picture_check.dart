// Copied from OpenDash's lib/theme_pack/picture_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'pack_check.dart';
import 'pack_format.dart';

double _lin(double c) => c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// The least scrim of [ink], in steps of 5 %, under which [foreground] holds
/// [floor] over all but the worst 5 % of the picture's pixels under [rect];
/// null when even an opaque theme-colour surface is not enough. [room] is
/// what the picture fills; on the move the picture is first darkened by core's
/// riding dim.
double? scrimFor(PackPicture picture, Rect rect,
    {Rect room = const Rect.fromLTWH(0, 0, 1280, 768), required Color ink, required Color foreground, required double floor, required bool riding}) {
  final sx = picture.width / room.width, sy = picture.height / room.height;
  final x0 = ((rect.left - room.left) * sx).floor().clamp(0, picture.width - 1);
  final y0 = ((rect.top - room.top) * sy).floor().clamp(0, picture.height - 1);
  final x1 = math.max(x0 + 1, ((rect.right - room.left) * sx).ceil().clamp(0, picture.width));
  final y1 = math.max(y0 + 1, ((rect.bottom - room.top) * sy).ceil().clamp(0, picture.height));
  final dim = riding ? 1 - PackCore.ridingDim : 1.0;
  final pixels = <(double, double, double)>[];
  for (var y = y0; y < y1; y++) {
    for (var x = x0; x < x1; x++) {
      final o = (y * picture.width + x) * 4;
      pixels.add((picture.rgba[o] / 255 * dim, picture.rgba[o + 1] / 255 * dim, picture.rgba[o + 2] / 255 * dim));
    }
  }
  final fg = foreground.computeLuminance();
  final allowed = (pixels.length * 0.05).floor();
  final steps = (PackCore.scrimMax / PackCore.scrimStep).round();
  for (var i = 0; i <= steps; i++) {
    final s = i * PackCore.scrimStep;
    var low = 0;
    for (final (r, g, b) in pixels) {
      final l = 0.2126 * _lin(r * (1 - s) + ink.r * s) + 0.7152 * _lin(g * (1 - s) + ink.g * s) + 0.0722 * _lin(b * (1 - s) + ink.b * s);
      final c = (math.max(l, fg) + 0.05) / (math.min(l, fg) + 0.05);
      if (c < floor && ++low > allowed) break;
    }
    if (low <= allowed) return double.parse(s.toStringAsFixed(2));
  }
  return null;
}

/// Per element path, the scrim the installer must store under it. Meant for
/// a pack [checkPack] passed.
Map<String, double> scrimsFor(Pack pack, Map<String, PackPicture> pictures) => checkPackFully(pack, pictures: pictures).scrims;

/// The room a picture of the pack is made for, at install, and what is
/// measured under: the panel, to cover, when a ground uses it; otherwise
/// the rect and the fit of the first element that shows it. A picture is
/// made once: a second element of another shape stretches it to its rect.
({Size size, String fit}) pictureRoom(Pack pack, String asset) {
  const panel = (size: Size(1280, 768), fit: 'cover');
  bool grounds(PackBackground b) => [b.dark, b.light].any((g) => g is PackImage && g.asset == asset);
  if (pack.backgrounds.any(grounds) || (pack.lock?.background != null && grounds(pack.lock!.background!))) return panel;
  PackImageElement? first(List<PackElement> list) {
    for (final e in list) {
      final found = switch (e) {
        PackImageElement() when e.asset == asset => e,
        PackControl() => first(e.inner.toList()),
        PackPages(:final pages) => pages.map(first).nonNulls.firstOrNull,
        _ => null,
      };
      if (found != null) return found;
    }
    return null;
  }

  final e = first([if (pack.dash case PackElements(:final elements)) ...elements, ...?pack.charging, ...?pack.lock?.elements]);
  if (e == null) return panel;
  return (size: Size(e.rect.width.ceilToDouble(), e.rect.height.ceilToDouble()), fit: e.fit);
}

/// Where a picture element's pixels land in [rect]: all of it, or for
/// `contain` the picture's own shape, centred.
Rect pictureRect(PackImageElement e, Rect rect, PackPicture picture) {
  if (e.fit != 'contain') return rect;
  final fitted = applyBoxFit(BoxFit.contain, Size(picture.width.toDouble(), picture.height.toDouble()), rect.size).destination;
  return Alignment.center.inscribe(fitted, rect);
}
