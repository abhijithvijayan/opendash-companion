import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../theme_pack/color_maths.dart';
import '../theme_pack/pack_format.dart';

const kPanel = Size(1280, 768);

/// The 5:3 part of a picture the rider keeps: the largest such rect at
/// [zoom] 1, narrowed around [center] as they zoom in, never past the
/// picture's edge.
class CropFrame {
  CropFrame(this.image, {this.zoom = 1, Offset? center}) : center = center ?? image.center(Offset.zero);
  final Size image;
  final double zoom;
  final Offset center;

  static const aspect = 5 / 3, maxZoom = 8.0;

  Size get _whole => image.width / image.height > aspect
      ? Size(image.height * aspect, image.height)
      : Size(image.width, image.width / aspect);

  Rect get rect {
    final s = _whole / zoom;
    final cx = center.dx.clamp(s.width / 2, image.width - s.width / 2);
    final cy = center.dy.clamp(s.height / 2, image.height - s.height / 2);
    return Rect.fromCenter(center: Offset(cx.toDouble(), cy.toDouble()), width: s.width, height: s.height);
  }

  CropFrame zoomed(double z) => CropFrame(image, zoom: z.clamp(1.0, maxZoom), center: rect.center);

  /// The picture moved by [delta] of the finger over a [viewportWidth] wide view.
  CropFrame dragged(Offset delta, double viewportWidth) {
    final r = rect;
    return CropFrame(image, zoom: zoom, center: CropFrame(image, zoom: zoom, center: r.center - delta * (r.width / viewportWidth)).rect.center);
  }
}

bool knownPicture(Uint8List b) =>
    (b.length > 8 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E && b[3] == 0x47) ||
    (b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF) ||
    (b.length > 12 && String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' && String.fromCharCodes(b.sublist(8, 12)) == 'WEBP');

const kPictureMaxSide = 8192;

/// [bytes] as an image no longer than [maxSide] on its long side; null for
/// what is not a JPEG, PNG or WebP within 8192 px a side.
Future<ui.Image?> decodePicture(Uint8List bytes, {int maxSide = 2560}) async {
  if (!knownPicture(bytes)) return null;
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  try {
    buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    final w = descriptor.width, h = descriptor.height;
    if (w < 1 || h < 1 || w > kPictureMaxSide || h > kPictureMaxSide) return null;
    final scale = math.min(1.0, maxSide / math.max(w, h));
    codec = await descriptor.instantiateCodec(targetWidth: math.max(1, (w * scale).round()), targetHeight: math.max(1, (h * scale).round()));
    return (await codec.getNextFrame()).image;
  } catch (_) {
    return null;
  } finally {
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// A picture as drawn here: its pixels for the check, and the PNG to send.
class RenderedPicture {
  const RenderedPicture(this.rgba, this.png);
  final PackPicture rgba;
  final Uint8List png;
}

/// [crop] of [image] drawn at [size], with [scrim] over it at [scrimAlpha].
/// [png]: false for the pixels alone, its [RenderedPicture.png] empty.
Future<RenderedPicture> renderCrop(ui.Image image, Rect crop, {Size size = kPanel, Color? scrim, double scrimAlpha = 0, bool png = true}) async {
  final rec = ui.PictureRecorder();
  final canvas = Canvas(rec);
  canvas.drawImageRect(image, crop, Offset.zero & size, Paint()..filterQuality = FilterQuality.medium);
  if (scrim != null && scrimAlpha > 0) canvas.drawRect(Offset.zero & size, Paint()..color = scrim.withValues(alpha: scrimAlpha));
  final out = await rec.endRecording().toImage(size.width.round(), size.height.round());
  try {
    final rgba = await out.toByteData(format: ui.ImageByteFormat.rawStraightRgba);
    final encoded = png ? await out.toByteData(format: ui.ImageByteFormat.png) : null;
    return RenderedPicture(PackPicture(out.width, out.height, rgba!.buffer.asUint8List()), encoded?.buffer.asUint8List() ?? Uint8List(0));
  } finally {
    out.dispose();
  }
}

/// [bytes] drawn to cover the panel, centred: the pixels OpenDash's own
/// re-encoding gives its check (its `EnginePictureCodec`). Null when refused.
Future<PackPicture?> recodeCover(Uint8List bytes) async {
  final img = await decodePicture(bytes, maxSide: kPictureMaxSide);
  if (img == null) return null;
  try {
    final scale = math.max(kPanel.width / img.width, kPanel.height / img.height);
    final from = Rect.fromCenter(center: Offset(img.width / 2, img.height / 2), width: kPanel.width / scale, height: kPanel.height / scale);
    return (await renderCrop(img, from)).rgba;
  } catch (_) {
    return null;
  } finally {
    img.dispose();
  }
}

/// [p] made [factor] times smaller each way, each pixel the mean of those it
/// stands for: the live check measures this, the send the whole.
PackPicture shrink(PackPicture p, int factor) {
  final w = p.width ~/ factor, h = p.height ~/ factor;
  final out = Uint8List(w * h * 4);
  final n = factor * factor;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      var r = 0, g = 0, b = 0;
      for (var dy = 0; dy < factor; dy++) {
        for (var dx = 0; dx < factor; dx++) {
          final o = ((y * factor + dy) * p.width + x * factor + dx) * 4;
          r += p.rgba[o];
          g += p.rgba[o + 1];
          b += p.rgba[o + 2];
        }
      }
      final o = (y * w + x) * 4;
      out[o] = (r / n).round();
      out[o + 1] = (g / n).round();
      out[o + 2] = (b / n).round();
      out[o + 3] = 255;
    }
  }
  return PackPicture(w, h, out);
}

double meanLuminance(PackPicture p) {
  var sum = 0.0;
  final n = p.width * p.height;
  for (var i = 0; i < n; i++) {
    sum += luminance8(p.rgba[i * 4], p.rgba[i * 4 + 1], p.rgba[i * 4 + 2]);
  }
  return n == 0 ? 0 : sum / n;
}

/// `light` for a picture lighter than mid-grey (L* 50), else `dark`.
String sideFor(PackPicture p) => meanLuminance(p) > 0.184 ? 'light' : 'dark';

/// [source] darkened by [shade] (0 to 1), as a black overlay at that alpha.
PackPicture shadePicture(PackPicture source, double shade) {
  final pixels = Uint8List.fromList(source.rgba);
  final brightness = 1 - shade;
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = (pixels[i] * brightness).round();
    pixels[i + 1] = (pixels[i + 1] * brightness).round();
    pixels[i + 2] = (pixels[i + 2] * brightness).round();
  }
  return PackPicture(source.width, source.height, pixels);
}
