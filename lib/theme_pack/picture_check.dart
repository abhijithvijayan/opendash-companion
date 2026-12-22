// Copied from OpenDash's lib/theme_pack/picture_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'pack_check.dart';
import 'pack_format.dart';

double _lin(double c) =>
    c <= 0.04045 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

/// What shows through a picture's transparent pixels, at a point of the panel.
typedef Backdrop = Color Function(Offset at);

/// [picture], filling [room] at [opacity], over [under]: what a picture laid
/// on top of it shows through its own transparent pixels.
Backdrop pictureOver(
  PackPicture picture,
  Rect room,
  Backdrop under, {
  double opacity = 1,
}) => (at) {
  final below = under(at);
  if (!room.contains(at)) return below;
  final x = ((at.dx - room.left) * picture.width / room.width)
      .floor()
      .clamp(0, picture.width - 1);
  final y = ((at.dy - room.top) * picture.height / room.height)
      .floor()
      .clamp(0, picture.height - 1);
  final o = (y * picture.width + x) * 4;
  final a = picture.rgba[o + 3] / 255 * opacity;
  return Color.from(
    alpha: 1,
    red: picture.rgba[o] / 255 * a + below.r * (1 - a),
    green: picture.rgba[o + 1] / 255 * a + below.g * (1 - a),
    blue: picture.rgba[o + 2] / 255 * a + below.b * (1 - a),
  );
};

/// The least strength of a frosted glass surface under which [foreground]
/// holds [floor] over all but the worst 5 % of the picture under [rect]. The
/// rendered glass stays translucent; null means this palette and crop need a
/// different reading treatment. [room] is what the picture fills, at
/// [opacity]; its transparent pixels show [under], the ink when not given,
/// as a ground picture is drawn over the ink. With [within], only the
/// points of the panel it holds are measured.
double? scrimFor(
  PackPicture picture,
  Rect rect, {
  Rect room = const Rect.fromLTWH(0, 0, 1280, 768),
  required Color ink,
  required Color foreground,
  required double floor,
  Backdrop? under,
  double opacity = 1,
  bool Function(Offset at)? within,
  bool halo = false,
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
  final key = (
    picture,
    x0,
    y0,
    x1,
    y1,
    strideX,
    strideY,
    radiusX,
    radiusY,
    room,
    opacity,
    within,
  );
  final sampled =
      _Sampled.find(key, under, ink) ??
      _Sampled.take(
        key,
        under,
        ink,
        () {
          final rgba = picture.rgba,
              width = picture.width,
              height = picture.height;
          var seeThrough = false;
          (double, double, double) pixel(int x, int y) {
            final px = x < 0 ? 0 : (x > width - 1 ? width - 1 : x);
            final py = y < 0 ? 0 : (y > height - 1 ? height - 1 : y);
            final offset = (py * width + px) * 4;
            final a = rgba[offset + 3] / 255 * opacity;
            final r = rgba[offset] / 255,
                g = rgba[offset + 1] / 255,
                b = rgba[offset + 2] / 255;
            if (a >= 1) return (r, g, b);
            seeThrough = true;
            final u = under == null
                ? ink
                : under(
                    Offset(
                      room.left + (px + 0.5) / sx,
                      room.top + (py + 0.5) / sy,
                    ),
                  );
            return (
              r * a + u.r * (1 - a),
              g * a + u.g * (1 - a),
              b * a + u.b * (1 - a),
            );
          }

          final most =
              ((x1 - x0 + strideX - 1) ~/ strideX) *
              ((y1 - y0 + strideY - 1) ~/ strideY) *
              3;
          final clear = Float64List(most), glass = Float64List(most);
          var n = 0;
          const weights = [1.0, 2.0, 1.0];
          for (var y = y0; y < y1; y += strideY) {
            for (var x = x0; x < x1; x += strideX) {
              if (within != null &&
                  !within(
                    Offset(room.left + (x + 0.5) / sx, room.top + (y + 0.5) / sy),
                  )) {
                continue;
              }
              final (cr, cg, cb) = pixel(x, y);
              clear[n] = cr;
              clear[n + 1] = cg;
              clear[n + 2] = cb;
              var r = 0.0, g = 0.0, b = 0.0;
              for (var iy = -1; iy <= 1; iy++) {
                for (var ix = -1; ix <= 1; ix++) {
                  final c = pixel(x + ix * radiusX, y + iy * radiusY);
                  final weight = weights[iy + 1] * weights[ix + 1];
                  r += c.$1 * weight;
                  g += c.$2 * weight;
                  b += c.$3 * weight;
                }
              }
              glass[n] = r / 16;
              glass[n + 1] = g / 16;
              glass[n + 2] = b / 16;
              n += 3;
            }
          }
          return (
            clear: Float64List.sublistView(clear, 0, n),
            glass: Float64List.sublistView(glass, 0, n),
            seeThrough: seeThrough,
          );
        },
      );
  final fg = foreground.computeLuminance();
  final need = halo ? floor * PackCore.haloMargin : floor;
  final allowed = (sampled.clear.length ~/ 3 * 0.05).floor();
  bool passes(bool glass, double opacity) {
    final l = sampled.luminances(glass, opacity, ink);
    var low = 0;
    for (var i = 0; i < l.length; i++) {
      final v = l[i];
      final c = (math.max(v, fg) + 0.05) / (math.min(v, fg) + 0.05);
      if (c < need && ++low > allowed) return false;
    }
    return low <= allowed;
  }

  // Leave a photo completely clear when the text already reads well on it.
  if (passes(false, 0)) return 0;
  // With [halo]: 0 when a halo on the glyph holds it; it does not blur the
  // picture, so the picture is measured sharp.
  if (halo) return passes(false, PackCore.haloOpacity) ? 0 : null;
  final steps = (PackCore.scrimMax / PackCore.scrimStep).round();
  for (var i = 1; i <= steps; i++) {
    final strength = i * PackCore.scrimStep;
    if (passes(true, PackCore.glassOpacity(strength))) {
      return double.parse(strength.toStringAsFixed(2));
    }
  }
  return null;
}

/// What [scrimFor] sampled of a picture under a rect, and the luminances of
/// those pixels by how much ink is mixed in, each found once: an element's
/// inks, its halo and every palette over the same picture sample the same
/// pixels. A photo pack's check repeated them thousands of times, most of
/// its install on the scooter. Where no pixel let anything through, what is
/// under the picture played no part, and the samples serve any backdrop.
class _Sampled {
  _Sampled(this.key, this.under, this.ink, this.clear, this.glass, this.seeThrough);
  final Object key;
  final Backdrop? under;
  final Color ink;
  final Float64List clear, glass;
  final bool seeThrough;
  final _byMix = <(bool, double, Color), _Luminances>{};

  static final _recent = <_Sampled>[];

  static _Sampled? find(Object key, Backdrop? under, Color ink) {
    for (final s in _recent) {
      if (s.key == key &&
          (!s.seeThrough || (identical(s.under, under) && s.ink == ink))) {
        return s;
      }
    }
    return null;
  }

  static _Sampled take(
    Object key,
    Backdrop? under,
    Color ink,
    ({Float64List clear, Float64List glass, bool seeThrough}) Function() sample,
  ) {
    final got = sample();
    final s = _Sampled(key, under, ink, got.clear, got.glass, got.seeThrough);
    if (_recent.length >= 16) _recent.removeAt(0);
    _recent.add(s);
    return s;
  }

  _Luminances luminances(bool glassy, double opacity, Color ink) =>
      _byMix.putIfAbsent(
        (glassy, opacity, ink),
        () => _Luminances(glassy ? glass : clear, ink, opacity),
      );
}

/// Lets go of the pictures [scrimFor] keeps, once a check is done.
void forgetScrimSamples() => _Sampled._recent.clear();

/// Each pixel's luminance with [opacity] of [ink] over it, found when first
/// asked for: a pass that fails early never pays for the rest.
class _Luminances {
  _Luminances(this.pixels, this.ink, this.opacity)
    : _l = Float64List(pixels.length ~/ 3),
      _done = Uint8List(pixels.length ~/ 3);
  final Float64List pixels;
  final Color ink;
  final double opacity;
  final Float64List _l;
  final Uint8List _done;

  int get length => _l.length;

  double operator [](int i) {
    if (_done[i] == 1) return _l[i];
    final r = pixels[i * 3], g = pixels[i * 3 + 1], b = pixels[i * 3 + 2];
    final l =
        0.2126 * _lin(r * (1 - opacity) + ink.r * opacity) +
        0.7152 * _lin(g * (1 - opacity) + ink.g * opacity) +
        0.0722 * _lin(b * (1 - opacity) + ink.b * opacity);
    _done[i] = 1;
    return _l[i] = l;
  }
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
