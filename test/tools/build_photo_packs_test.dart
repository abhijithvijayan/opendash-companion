// Builds the picture themes Make a theme sends, for a look at them drawn by
// OpenDash (its test/tools/render_pack_test.dart). Skipped unless given:
//
//   flutter test test/tools/build_photo_packs_test.dart \
//     --dart-define=PHOTOS=a.jpg,b.jpg --dart-define=OUT=folder
//
// For each photo, each layout and each palette side it writes the pack as
// sent: the centred crop, the least shade that passes OpenDash's check (as
// the screen's automatic shade does), `<photo>-<layout>-<side>.odtheme`.
// The automatic choice is noted in `<photo>.txt`. Text is measured in the
// test font, wider than the faces the phone bundles: a fit refusal here may
// pass on the phone; OpenDash's render measures as the scooter does.
// `synth:bright` and `synth:dark` stand for a made daytime and night photo.
//
// With two or more photos it also builds them into one picture set as Make
// a theme does (`set.odtheme`, its choices in `set.txt`), dashboard and lock
// screen; --dart-define=SET_ONLY=true builds only the set, LAYOUT=balanced or
// LAYOUT=photo-first holds it to that layout.
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/store/own_pack.dart';
import 'package:opendash_companion/store/picture.dart';
import 'package:opendash_companion/store/picture_set.dart';

const _photos = String.fromEnvironment('PHOTOS');
const _out = String.fromEnvironment('OUT');
const _setOnly = bool.fromEnvironment('SET_ONLY');

/// `balanced` or `photo-first` holds the set to that layout; else the screen's choice.
const _layout = String.fromEnvironment('LAYOUT');

Future<ui.Image> _synth(bool bright) async {
  final rec = ui.PictureRecorder();
  final c = Canvas(rec);
  const size = Size(1600, 960);
  final rnd = math.Random(7);
  if (bright) {
    c.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
          const Color(0xFF8CC8F5),
          const Color(0xFFE8F4FF),
          const Color(0xFFF4E6C8),
        ], [0, 0.55, 1]),
    );
    for (var i = 0; i < 40; i++) {
      c.drawOval(
        Rect.fromCenter(
          center: Offset(rnd.nextDouble() * size.width, rnd.nextDouble() * size.height * 0.5),
          width: 120 + rnd.nextDouble() * 260,
          height: 40 + rnd.nextDouble() * 70,
        ),
        Paint()..color = const Color(0xE6FFFFFF),
      );
    }
    for (var i = 0; i < 600; i++) {
      c.drawCircle(
        Offset(rnd.nextDouble() * size.width, size.height * 0.6 + rnd.nextDouble() * size.height * 0.4),
        2 + rnd.nextDouble() * 8,
        Paint()..color = Color.fromARGB(255, 200 + rnd.nextInt(55), 170 + rnd.nextInt(60), 110 + rnd.nextInt(60)),
      );
    }
  } else {
    c.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.Gradient.linear(Offset.zero, Offset(0, size.height), [
          const Color(0xFF05070F),
          const Color(0xFF141A33),
          const Color(0xFF0A0A10),
        ], [0, 0.6, 1]),
    );
    for (var i = 0; i < 30; i++) {
      final x = rnd.nextDouble() * size.width, w = 40 + rnd.nextDouble() * 90, h = 120 + rnd.nextDouble() * 380;
      c.drawRect(Rect.fromLTWH(x, size.height - h, w, h), Paint()..color = const Color(0xFF10131C));
      for (var j = 0; j < 20; j++) {
        c.drawRect(
          Rect.fromLTWH(x + 4 + rnd.nextDouble() * (w - 10), size.height - h + 6 + rnd.nextDouble() * (h - 12), 5, 7),
          Paint()..color = Color.fromARGB(255, 240, 200 + rnd.nextInt(50), 120 + rnd.nextInt(80)),
        );
      }
    }
  }
  return rec.endRecording().toImage(size.width.toInt(), size.height.toInt());
}

void main() {
  if (_photos.isEmpty || _out.isEmpty) {
    test('build photo packs', () {}, skip: 'give --dart-define=PHOTOS=... and OUT=...');
    return;
  }
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Directory(_out)..createSync(recursive: true);
  final photos = _photos.split(',');
  if (photos.length > 1) {
    testWidgets('a picture set of ${photos.length}', (tester) async {
      await tester.runAsync(() async {
        final set = <SetPhoto>[];
        final names = <String>[];
        for (final (i, photo) in photos.indexed) {
          final img = photo.startsWith('synth:')
              ? await _synth(photo == 'synth:bright')
              : (await decodePicture(File(photo).readAsBytesSync()))!;
          set.add(SetPhoto(img, CropFrame(Size(img.width.toDouble(), img.height.toDouble())).rect));
          names.add(pictureNameFrom(photo, number: i + 1));
        }
        final watch = Stopwatch()..start();
        final tuning = await PictureSetTuner().tune(
          set,
          lock: true,
          photoFirst: _layout.isEmpty ? null : _layout == 'photo-first',
        );
        final log = StringBuffer('tuned in ${watch.elapsedMilliseconds} ms: '
            '${tuning.photoFirst ? 'photo-first' : 'balanced'} ${tuning.side}, '
            'palette groups ${tuning.groups} hues ${tuning.groupHues.map((h) => h?.round())}\n');
        for (final (i, t) in tuning.photos.indexed) {
          log.writeln('  ${names[i]}: shade ${t.shade.toStringAsFixed(2)} '
              '${t.result.refusals.isEmpty ? 'passes' : 'REFUSED ${t.result.refusals.first}'}');
        }
        watch.reset();
        final built = await buildPictureSet(
          id: 'picture-set',
          version: 1,
          name: 'Picture set',
          photos: set,
          names: names,
          tuning: tuning,
          lock: true,
        );
        log.writeln('built in ${watch.elapsedMilliseconds} ms: shades ${built.shades.map((s) => s.toStringAsFixed(2))}');
        if (built.bytes case final bytes?) {
          File('${out.path}/set.odtheme').writeAsBytesSync(bytes);
          log.writeln('set.odtheme ${bytes.length} bytes');
        } else {
          log.writeln('REFUSED ${built.refusal}');
        }
        File('${out.path}/set.txt').writeAsStringSync(log.toString());
        expect(built.bytes, isNotNull, reason: built.refusal);
      });
    }, timeout: const Timeout(Duration(minutes: 20)));
  }
  if (_setOnly) return;
  for (final photo in photos) {
    final name = photo.startsWith('synth:')
        ? photo.substring(6)
        : photo.split('/').last.replaceAll(RegExp(r'(_landscape)?\.\w+$'), '').toLowerCase();
    testWidgets('packs for $name', (tester) async {
      await tester.runAsync(() async {
        final img = photo.startsWith('synth:')
            ? await _synth(photo == 'synth:bright')
            : (await decodePicture(File(photo).readAsBytesSync()))!;
        final frame = CropFrame(Size(img.width.toDouble(), img.height.toDouble()));
        final plain = await renderCrop(img, frame.rect);
        File('${out.path}/$name.png').writeAsBytesSync(plain.png);
        final log = StringBuffer('picture side ${sideFor(plain.rgba)}\n');
        final passes = <({String layout, String side, double shade})>[];
        for (final layout in const ['balanced', 'photo-first']) {
          for (final side in const ['dark', 'light', 'both']) {
            for (var shade = 0.0; shade <= 0.81; shade += 0.05) {
              final r = await renderCrop(img, frame.rect, scrim: const Color(0xFF000000), scrimAlpha: shade);
              final bytes = layout == 'photo-first'
                  ? await photoFirstPackBytes(id: packIdFrom(name)!, version: 1, name: name, side: side, png: r.png, dash: true, lock: true)
                  : ownPackBytes(id: packIdFrom(name)!, version: 1, name: name, side: side, png: r.png, dash: true, lock: true);
              final checked = await checkPackBytes(bytes);
              if (shade == 0 && checked.refusals.isNotEmpty) {
                log.writeln('  at no shade: ${checked.refusals.take(3).join(' | ')}');
              }
              if (checked.refusals.isEmpty || shade > 0.79) {
                if (checked.refusals.isEmpty) passes.add((layout: layout, side: side, shade: shade));
                File('${out.path}/$name-$layout-$side.odtheme').writeAsBytesSync(bytes);
                log.writeln('$name $layout $side shade=${shade.toStringAsFixed(2)} '
                    '${checked.refusals.isEmpty ? 'passes' : 'REFUSED ${checked.refusals.first}'}');
                break;
              }
            }
          }
        }
        // As the screen's automatic choice: least shade, then both palettes,
        // then Photo first (it also weighs glass, which this leaves out).
        passes.sort((a, b) {
          final s = a.shade.compareTo(b.shade);
          if (s != 0) return s;
          final p = (a.side == 'both' ? 0 : 1).compareTo(b.side == 'both' ? 0 : 1);
          if (p != 0) return p;
          return (a.layout == 'photo-first' ? 0 : 1).compareTo(b.layout == 'photo-first' ? 0 : 1);
        });
        if (passes.isNotEmpty) log.writeln('auto: ${passes.first}');
        File('${out.path}/$name.txt').writeAsStringSync(log.toString());
      });
    }, timeout: const Timeout(Duration(minutes: 10)));
  }
}
