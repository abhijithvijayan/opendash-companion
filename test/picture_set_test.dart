import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/store/own_pack.dart';
import 'package:opendash_companion/store/picture.dart';
import 'package:opendash_companion/store/picture_set.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';

/// A made photo: a sky of [top] over ground of [bottom], with [noise] of
/// random dots (a picture that compresses badly).
Future<ui.Image> photo(Color top, Color bottom, {int noise = 0, int seed = 1, Size size = const Size(800, 480)}) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  c.drawRect(
    Offset.zero & size,
    Paint()
      ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [top, bottom]),
  );
  final rnd = math.Random(seed);
  for (var i = 0; i < noise; i++) {
    c.drawRect(
      Rect.fromLTWH(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height, 2, 2),
      Paint()..color = Color(0xFF000000 | rnd.nextInt(0xFFFFFF)),
    );
  }
  return rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
}

SetPicture pic(String name, int group, {String type = 'image/png'}) => (
  name: name,
  bytes: base64.decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNkYPhfDwAChwGA60e6kgAAAABJRU5ErkJggg=='),
  type: type,
  group: group,
);

void main() {
  group('picture names', () {
    test('come from the file name, short, numbered when there is none', () {
      expect(pictureNameFrom('1-coast.jpg'), 'Coast');
      expect(pictureNameFrom('/sdcard/Download/evening_ride.webp'), 'Evening ride');
      expect(pictureNameFrom('IMG_20241201_123456.jpg'), 'IMG 20241201');
      expect(pictureNameFrom('a-very-long-mountain-name.png').runes.length, lessThanOrEqualTo(kPictureNameMax));
      expect(pictureNameFrom('supercalifragilistic.png'), 'Supercalifra');
      expect(pictureNameFrom('___.png', number: 3), 'Picture 3');
      expect(pictureNameFrom('2024.jpg'), '2024');
      expect(kPictureNameMax, PackCore.maxLabelChars);
    });
  });

  group('palette groups', () {
    test('each picture has its own pair while they fit, then the nearest hues share', () {
      final own = paletteGroups([10, 120, 240, null], 2);
      expect(own.groups, [0, 1, 2, 3]);
      final eight = paletteGroups([0, 5, 100, 110, 200, 210, null, null], 2);
      expect(eight.hues.length, PackCore.maxPalettes ~/ 2);
      expect(eight.groups[0], eight.groups[1]);
      expect(eight.groups[2], eight.groups[3]);
      expect(eight.groups[4], eight.groups[5]);
      expect(eight.groups[6], eight.groups[7]);
      final oneSide = paletteGroups([0, 5, 100, 110, 200, 210, null, null], 1);
      expect(oneSide.groups, [0, 1, 2, 3, 4, 5, 6, 7]);
    });

    test('a hue across red is near red', () {
      final g = paletteGroups([350, 5, 120, 240, 60], 2);
      expect(g.groups[0], g.groups[1]);
    });
  });

  group('a set file', () {
    test('pairs each background with its palettes; the lock shows the chosen one', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final bytes = await pictureSetBytes(
        id: 'my-set',
        version: 2,
        name: 'My set',
        side: 'both',
        photoFirst: false,
        lock: true,
        pictures: [pic('Coast', 0), pic('Forest', 1), pic('City', 0)],
        groupHues: [200, 100],
      );
      final parsed = parsePack(bytes);
      expect(parsed.refusals, isEmpty);
      final pack = parsed.pack!;
      expect(pack.backgrounds.map((b) => b.name), ['Coast', 'Forest', 'City']);
      expect(pack.backgrounds.every((b) => b.paired), isTrue);
      expect(pack.backgrounds[0].darkPalette, pack.backgrounds[2].darkPalette);
      expect(pack.backgrounds[0].darkPalette, isNot(pack.backgrounds[1].darkPalette));
      expect(pack.palettes, hasLength(4));
      // A palette two pictures wear is named for its colour, not one of them.
      expect(pack.palettes.map((p) => p.name), containsAll(['Blue night', 'Blue day', 'Forest night', 'Forest day']));
      expect(pack.lock, isNull, reason: 'no lock picture: OpenDash shows the chosen one there');
      expect(isEditablePictureSet(pack), isTrue);
      expect(isEditableCompanionPack(pack), isFalse);
      expect(setPictures(pack).map((p) => p.name), ['Coast', 'Forest', 'City']);
    });

    test('a one-sided set names one palette per background; Photo First keeps its layout', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final bytes = await pictureSetBytes(
        id: 'night-set',
        version: 1,
        name: 'Night set',
        side: 'dark',
        photoFirst: true,
        lock: false,
        pictures: [for (var i = 0; i < 8; i++) pic('P$i', i)],
        groupHues: [for (var i = 0; i < 8; i++) i * 40.0],
      );
      final parsed = parsePack(bytes);
      expect(parsed.refusals, isEmpty);
      final pack = parsed.pack!;
      expect(pack.backgrounds, hasLength(8));
      expect(pack.palettes, hasLength(8));
      expect(pack.palettes.every((p) => !p.light), isTrue);
      expect(pack.dash, isA<PackElements>());
      expect(pack.lock!.background!.dark, isA<PackSolid>(), reason: 'the picture off the lock: plain');
      expect(isEditablePictureSet(pack), isTrue);
    });

    test('a palette keeps its lightness when it takes a picture\'s hue', () {
      final base = ownPalettes('both');
      final tinted = setPalettes('both', 30, 'set1', 'Warm');
      for (final (i, p) in tinted.indexed) {
        final a = HSLColor.fromColor(base[i].colors.ink), b = HSLColor.fromColor(p.colors.ink);
        expect(b.lightness, closeTo(a.lightness, 0.01));
        expect(b.hue, closeTo(30, 8));
        expect(p.colors.bone, base[i].colors.bone);
      }
      expect(setPalettes('dark', null, 'set1', 'Grey').single.colors.ink, ownPalettes('dark').single.colors.ink);
    });
  });

  testWidgets('a set is tuned and built: each picture passes, the file within 4 MB', (t) async {
    await t.runAsync(() async {
      final images = [
        await photo(const Color(0xFF0A1630), const Color(0xFF020306)),
        await photo(const Color(0xFFF4F7FB), const Color(0xFFE9E2D0)),
        await photo(const Color(0xFF2E7D32), const Color(0xFF795548)),
      ];
      final photos = [for (final i in images) SetPhoto(i, CropFrame(Size(i.width.toDouble(), i.height.toDouble())).rect)];
      final tuner = PictureSetTuner();
      final tuning = await tuner.tune(photos, lock: true);
      expect(tuning.passes, isTrue, reason: '${tuning.photos.map((p) => p.result.refusals)}');
      expect(tuning.side, 'both');
      final built = await buildPictureSet(
        id: 'tuned-set',
        version: 1,
        name: 'Tuned',
        photos: photos,
        names: const ['Night', 'Snow', 'Field'],
        tuning: tuning,
        lock: true,
      );
      expect(built.refusal, isNull);
      final bytes = built.bytes!;
      expect(bytes.length, lessThanOrEqualTo(PackCore.maxBytes));
      final checked = await checkPackBytes(bytes);
      expect(checked.refusals, isEmpty);
      final pack = checked.pack!;
      expect(pack.assets.values.every((a) => a.type == 'image/jpeg'), isTrue);
      expect(pack.backgrounds.map((b) => b.name), ['Night', 'Snow', 'Field']);

      // Moving one photo checks that photo again, not the others.
      final again = await tuner.tune([photos[0], photos[1], SetPhoto(images[2], photos[2].crop.translate(1, 0))], lock: true);
      expect(again.photos[0].shade, tuning.photos[0].shade);
      // A shade the rider chose is kept.
      final manual = await tuner.tune([SetPhoto(images[0], photos[0].crop, shade: 0.4), photos[1]], lock: false);
      expect(manual.photos[0].shade, 0.4);
    });
  }, timeout: const Timeout(Duration(minutes: 5)));

  testWidgets('eight busy pictures are made smaller in file until the set fits 4 MB', (t) async {
    await t.runAsync(() async {
      final photos = <SetPhoto>[];
      for (var i = 0; i < 8; i++) {
        final img = await photo(Color(0xFF203040 + i * 0x081008), const Color(0xFF101418), noise: 400000, seed: i, size: const Size(1280, 768));
        photos.add(SetPhoto(img, const Rect.fromLTWH(0, 0, 1280, 768), shade: 0.6));
      }
      // As they are, they would not fit.
      final first = await renderCrop(photos.first.image, photos.first.crop, png: false);
      final big = (await encodeJpeg(shadePicture(first.rgba, 0.6))).length;
      expect(big * 8 * 4 / 3, greaterThan(PackCore.maxBytes));
      final tuning = await PictureSetTuner().tune(photos, lock: false, photoFirst: false, side: 'dark');
      final built = await buildPictureSet(
        id: 'busy-set',
        version: 1,
        name: 'Busy',
        photos: photos,
        names: [for (var i = 0; i < 8; i++) 'Busy $i'],
        tuning: tuning,
        lock: false,
      );
      expect(built.bytes, isNotNull, reason: built.refusal);
      expect(built.bytes!.length, lessThanOrEqualTo(PackCore.maxBytes));
      expect(parsePack(built.bytes!).pack!.backgrounds, hasLength(8));
    });
  }, timeout: const Timeout(Duration(minutes: 5)));

  test('a set holds no more pictures than OpenDash takes backgrounds and pictures', () {
    expect(kSetMaxPictures, 8);
    expect(kSetMaxPictures, lessThanOrEqualTo(PackCore.maxBackgrounds));
    expect(kSetMaxPictures, lessThanOrEqualTo(PackCore.maxAssets));
  });

  test('a JPEG is what OpenDash takes', () async {
    final jpeg = await encodeJpeg(PackPicture(4, 2, Uint8List.fromList(List.filled(32, 200))));
    expect(jpeg.sublist(0, 3), [0xFF, 0xD8, 0xFF]);
  });
}
