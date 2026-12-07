import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/store/picture.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';

PackPicture flat(int w, int h, int r, int g, int b) =>
    PackPicture(w, h, Uint8List.fromList([for (var i = 0; i < w * h; i++) ...[r, g, b, 255]]));

Future<Uint8List> pngOf(int w, int h, Color left, Color right) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(Rect.fromLTWH(0, 0, w / 2, h.toDouble()), Paint()..color = left);
  c.drawRect(Rect.fromLTWH(w / 2, 0, w / 2, h.toDouble()), Paint()..color = right);
  final img = await rec.endRecording().toImage(w, h);
  final data = await img.toByteData(format: ui.ImageByteFormat.png);
  img.dispose();
  return data!.buffer.asUint8List();
}

void main() {
  group('the crop', () {
    test('starts as the largest 5:3 in the middle of a wide picture', () {
      final f = CropFrame(const Size(2000, 600));
      expect(f.rect, const Rect.fromLTWH(500, 0, 1000, 600));
    });

    test('and of a tall one', () {
      final f = CropFrame(const Size(600, 2000));
      expect(f.rect, const Rect.fromLTWH(0, 820, 600, 360));
    });

    test('zooming in narrows it around its centre, never below the whole or past 8x', () {
      final f = CropFrame(const Size(2000, 600)).zoomed(2);
      expect(f.rect, const Rect.fromLTWH(750, 150, 500, 300));
      expect(CropFrame(const Size(2000, 600)).zoomed(0.2).zoom, 1);
      expect(CropFrame(const Size(2000, 600)).zoomed(30).zoom, 8);
    });

    test('a drag moves the picture under the frame, and stops at its edge', () {
      final f = CropFrame(const Size(2000, 600));
      // A 500 px wide viewport over a 1000 px crop: 1 px of finger is 2 px of picture.
      expect(f.dragged(const Offset(100, 0), 500).rect, const Rect.fromLTWH(300, 0, 1000, 600));
      expect(f.dragged(const Offset(-10000, 50), 500).rect, const Rect.fromLTWH(1000, 0, 1000, 600));
    });
  });

  test('a picture is made smaller for the live check by averaging', () {
    final p = PackPicture(4, 2, Uint8List.fromList([
      0, 0, 0, 255, 255, 255, 255, 255, 10, 10, 10, 255, 10, 10, 10, 255, //
      255, 255, 255, 255, 0, 0, 0, 255, 10, 10, 10, 255, 10, 10, 10, 255,
    ]));
    final s = shrink(p, 2);
    expect([s.width, s.height], [2, 1]);
    expect(s.rgba, [128, 128, 128, 255, 10, 10, 10, 255]);
  });

  test('the side follows how light the picture is', () {
    expect(sideFor(flat(8, 8, 20, 20, 30)), 'dark');
    expect(sideFor(flat(8, 8, 230, 230, 220)), 'light');
    expect(meanLuminance(flat(8, 8, 255, 255, 255)), closeTo(1, 1e-9));
  });

  testWidgets('a picture decodes, and its crop is drawn at 1280x768', (tester) async {
    await tester.runAsync(() async {
      final bytes = await pngOf(2000, 600, const Color(0xFF000000), const Color(0xFFFFFFFF));
      final img = await decodePicture(bytes);
      expect(img, isNotNull);
      expect([img!.width, img.height], [2000, 600]);
      final out = await renderCrop(img, const Rect.fromLTWH(0, 0, 1000, 600));
      expect([out.rgba.width, out.rgba.height], [1280, 768]);
      expect(out.rgba.rgba.sublist(0, 3), [0, 0, 0]);
      expect(out.png.sublist(0, 4), [0x89, 0x50, 0x4E, 0x47]);
      final scrimmed = await renderCrop(img, const Rect.fromLTWH(1000, 0, 1000, 600), scrim: const Color(0xFF000000), scrimAlpha: 0.5);
      expect(scrimmed.rgba.rgba[(384 * 1280 + 640) * 4], inInclusiveRange(126, 129));
      img.dispose();
    });
  });

  testWidgets('what is not a picture is refused', (tester) async {
    await tester.runAsync(() async {
      expect(await decodePicture(Uint8List.fromList([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13])), isNull);
      expect(await recodeCover(Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 0, 0, 0])), isNull);
    });
  });

  testWidgets('a pack picture is drawn to cover the panel, centred, as OpenDash does', (tester) async {
    await tester.runAsync(() async {
      final bytes = await pngOf(640, 768, const Color(0xFF000000), const Color(0xFFFFFFFF));
      final coded = await recodeCover(bytes);
      expect([coded!.width, coded.height], [1280, 768]);
    });
  });
}
