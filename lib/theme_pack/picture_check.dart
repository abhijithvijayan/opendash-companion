// Copied from OpenDash's lib/theme_pack/picture_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'pack_check.dart';
import 'pack_format.dart';

double _lin(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// The least strength of a frosted glass surface under which [foreground]
/// holds [floor] over all but the worst 5 % of the picture under [rect]. The
/// rendered glass stays translucent; null means this palette and crop need a
/// different reading treatment. [room] is what the picture fills.
double? scrimFor(
  PackPicture picture,
  Rect rect, {
  Rect room = const Rect.fromLTWH(0, 0, 1280, 768),
  required Color ink,
  required Color foreground,
  required double floor,
}) {
  final sx = picture.width / room.width, sy = picture.height / room.height;
  final x0 = ((rect.left - room.left) * sx).floor().clamp(0, picture.width - 1);
  final y0 = ((rect.top - room.top) * sy).floor().clamp(0, picture.height - 1);
  final x1 = math.max(
    x0 + 1,
    ((rect.right - room.left) * sx).ceil().clamp(0, picture.width),
  );
  final y1 = math.max(
    y0 + 1,
    ((rect.bottom - room.top) * sy).ceil().clamp(0, picture.height),
  );
  // Sample at dashboard scale, then approximate the same 12 px local blur
  // used by WallpaperGlass. A weighted 3×3 sample avoids doing a full image
  // convolution for every label while still accounting for texture under it.
  final strideX = math.max(1, ((x1 - x0) / 48).ceil());
  final strideY = math.max(1, ((y1 - y0) / 36).ceil());
  final radiusX = math.max(1, (PackCore.glassBlur * sx).round());
  final radiusY = math.max(1, (PackCore.glassBlur * sy).round());
  (double, double, double) pixel(int x, int y) {
    final px = x.clamp(0, picture.width - 1).toInt();
    final py = y.clamp(0, picture.height - 1).toInt();
    final offset = (py * picture.width + px) * 4;
    return (
      picture.rgba[offset] / 255,
      picture.rgba[offset + 1] / 255,
      picture.rgba[offset + 2] / 255,
    );
  }

  final clearPixels = <(double, double, double)>[];
  final glassPixels = <(double, double, double)>[];
  for (var y = y0; y < y1; y += strideY) {
    for (var x = x0; x < x1; x += strideX) {
      clearPixels.add(pixel(x, y));
      var r = 0.0, g = 0.0, b = 0.0;
      const weights = [1.0, 2.0, 1.0];
      for (var iy = -1; iy <= 1; iy++) {
        for (var ix = -1; ix <= 1; ix++) {
          final c = pixel(x + ix * radiusX, y + iy * radiusY);
          final weight = weights[iy + 1] * weights[ix + 1];
          r += c.$1 * weight;
          g += c.$2 * weight;
          b += c.$3 * weight;
        }
      }
      glassPixels.add((r / 16, g / 16, b / 16));
    }
  }
  final fg = foreground.computeLuminance();
  final allowed = (clearPixels.length * 0.05).floor();
  bool passes(List<(double, double, double)> pixels, double opacity) {
    var low = 0;
    for (final (r, g, b) in pixels) {
      final l =
          0.2126 * _lin(r * (1 - opacity) + ink.r * opacity) +
          0.7152 * _lin(g * (1 - opacity) + ink.g * opacity) +
          0.0722 * _lin(b * (1 - opacity) + ink.b * opacity);
      final c = (math.max(l, fg) + 0.05) / (math.min(l, fg) + 0.05);
      if (c < floor && ++low > allowed) return false;
    }
    return low <= allowed;
  }

  // Leave a photo completely clear when the text already reads well on it.
  if (passes(clearPixels, 0)) return 0;
  final steps = (PackCore.scrimMax / PackCore.scrimStep).round();
  for (var i = 1; i <= steps; i++) {
    final strength = i * PackCore.scrimStep;
    if (passes(glassPixels, PackCore.glassOpacity(strength))) {
      return double.parse(strength.toStringAsFixed(2));
    }
  }
  return null;
}

/// Per element path, the scrim the installer must store under it. Meant for
/// a pack [checkPack] passed.
Map<String, double> scrimsFor(Pack pack, Map<String, PackPicture> pictures) =>
    checkPackFully(pack, pictures: pictures).scrims;

/// The room a picture of the pack is made for, at install, and what is
/// measured under: the panel, to cover, when a ground uses it; otherwise
/// the rect and the fit of the first element that shows it. A picture is
/// made once: a second element of another shape stretches it to its rect.
({Size size, String fit}) pictureRoom(Pack pack, String asset) {
  const panel = (size: Size(1280, 768), fit: 'cover');
  bool grounds(PackBackground b) =>
      [b.dark, b.light].any((g) => g is PackImage && g.asset == asset);
  if (pack.backgrounds.any(grounds) ||
      (pack.lock?.background != null && grounds(pack.lock!.background!))) {
    return panel;
  }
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

  final e = first([
    if (pack.dash case PackElements(:final elements)) ...elements,
    ...?pack.charging,
    ...?pack.lock?.elements,
  ]);
  if (e == null) return panel;
  return (
    size: Size(e.rect.width.ceilToDouble(), e.rect.height.ceilToDouble()),
    fit: e.fit,
  );
}

/// Where a picture element's pixels land in [rect]: all of it, or for
/// `contain` the picture's own shape, centred.
Rect pictureRect(PackImageElement e, Rect rect, PackPicture picture) {
  if (e.fit != 'contain') return rect;
  final fitted = applyBoxFit(
    BoxFit.contain,
    Size(picture.width.toDouble(), picture.height.toDouble()),
    rect.size,
  ).destination;
  return Alignment.center.inscribe(fitted, rect);
}
