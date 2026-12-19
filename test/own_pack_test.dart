import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/store/builtin_grounds.dart';
import 'package:opendash_companion/store/own_pack.dart';
import 'package:opendash_companion/theme_pack/color_maths.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';
import 'package:opendash_companion/theme_pack/palette_check.dart';

PackPicture flat(int r, int g, int b) => PackPicture(
  32,
  20,
  Uint8List.fromList([
    for (var i = 0; i < 640; i++) ...[r, g, b, 255],
  ]),
);

final png = Uint8List.fromList([
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0,
  0,
  0,
  0,
]);

Future<PackPicture?> Function(Uint8List) decodesAs(PackPicture p) =>
    (_) async => p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('an id is made from the name the rider types', () {
    expect(packIdFrom('Dusk'), 'dusk');
    expect(packIdFrom('  My Night Sky!! '), 'my-night-sky');
    expect(packIdFrom('Go'), 'go-theme');
    expect(packIdFrom('2 Wheels'), 'my-2-wheels');
    expect(packIdFrom('Apex'), 'my-apex');
    expect(
      packIdFrom('A very long name for a theme indeed'),
      'a-very-long-name-for-a-t',
    );
    expect(packIdFrom('!!!'), isNull);
    expect(packIdFrom('ഇരുട്ട്'), isNull);
  });

  test("a theme of the rider's own is Classic's layout, one Classic palette and the picture", () {
    final bytes = ownPackBytes(
      id: 'dusk',
      version: 3,
      name: 'Dusk',
      side: 'dark',
      png: png,
      dash: true,
      lock: true,
    );
    final j = jsonDecode(utf8.decode(bytes)) as Map;
    expect(j['dash'], {'base': 'classic'});
    expect(j['appearance'], 'dark');
    expect(j['version'], 3);
    expect(j['background'], {'image': 'picture'});
    expect(j['lock'], {
      'background': {'image': 'picture'},
    });
    expect((j['palettes'] as List).single['colors']['ink'], '#05070A');
    final parsed = parsePack(bytes);
    expect(parsed.refusals, isEmpty);
    expect(parsed.pack!.palettes.single.light, isFalse);
    expect(isEditableOwnPack(parsed.pack!), isTrue);
  });

  test('Photo First creates a named custom-layout theme with local wallpaper and contrast checks', () async {
    final bytes = await photoFirstPackBytes(
      id: 'river-photo',
      version: 2,
      name: 'River ride',
      side: 'dark',
      png: png,
      dash: true,
      lock: true,
    );
    final parsed = parsePack(bytes);
    expect(parsed.refusals, isEmpty, reason: parsed.refusals.join('\n'));
    final pack = parsed.pack!;
    expect(pack.id, 'river-photo');
    expect(pack.name, 'River ride');
    expect(pack.appearance, 'dark');
    expect(pack.dash, isA<PackElements>());
    expect(pack.backgrounds.single.dark, isA<PackImage>());
    expect(pack.lock!.background!.dark, isA<PackImage>());
    expect(isEditableCompanionPack(pack), isTrue);
  });

  test(
    'a light one takes the day palette; a lock-only one has no dash picture',
    () {
      final j = jsonDecode(
        utf8.decode(
          ownPackBytes(
            id: 'snow',
            version: 1,
            name: 'Snow',
            side: 'light',
            png: png,
            dash: false,
            lock: true,
          ),
        ),
      ) as Map;
      expect(j['appearance'], 'light');
      expect((j['palettes'] as List).single['colors']['ink'], '#EAF1F8');
      expect(j.containsKey('background'), isFalse);
      expect(parsePack(utf8.encode(jsonEncode(j))).refusals, isEmpty);
      expect(
        isEditableOwnPack(parsePack(utf8.encode(jsonEncode(j))).pack!),
        isTrue,
      );
    },
  );

  test('only the supported own-picture shape is editable', () {
    final minimal = parsePack(
      File('test/fixtures/theme_packs/minimal.odtheme').readAsBytesSync(),
    ).pack!;
    expect(isEditableOwnPack(minimal), isFalse);

    final noPicture = parsePack(
      ownPackBytes(
        id: 'night',
        version: 1,
        name: 'Night',
        side: 'dark',
        png: png,
        dash: false,
        lock: false,
      ),
    ).pack!;
    expect(isEditableOwnPack(noPicture), isFalse);

    final altered = jsonDecode(
      utf8.decode(
        ownPackBytes(
          id: 'night',
          version: 1,
          name: 'Night',
          side: 'dark',
          png: png,
          dash: true,
          lock: true,
        ),
      ),
    ) as Map;
    altered['lock'] = {'elements': []};
    final withExtraStructure = parsePack(utf8.encode(jsonEncode(altered)))
        .pack!;
    expect(isEditableOwnPack(withExtraStructure), isFalse);
  });

  test(
    'an edited pack advances past both its file and locally recorded versions',
    () {
      expect(nextOwnPackVersion(1, previous: 4), 5);
      expect(nextOwnPackVersion(8, previous: 4), 8);
      expect(nextOwnPackVersion(1), 1);
    },
  );

  test('the scooter\'s version of a theme seeds the next one above it', () {
    expect(nextOwnPackVersion(1, onScooter: 6), 7);
    expect(nextOwnPackVersion(9, previous: 2, onScooter: 6), 9);
  });

  test('a new theme gets an id of its own; a theme file another space', () {
    expect(newOwnPackId('gta', '3f9a'), 'gta-3f9a');
    expect(newOwnPackId('a-very-long-name-for-a-th', '3f9a'), 'a-very-long-name-fo-3f9a');
    expect(newOwnPackId('a-very-long-name-for-a-th', '3f9a').length, lessThanOrEqualTo(24));
    expect(newOwnPackId('gta', '3f9a'), isNot(newOwnPackId('gta', '0b11')));
    expect(kOpenedFileSpace, matches(RegExp(r'^[0-9a-f]{16}$')));
  });

  test('own picture: local glass keeps white photos readable', () {
    expect(
      checkOwnPicture(
        'classic',
        'dark',
        flat(8, 10, 14),
        dash: true,
        lock: true,
      ).refusals,
      isEmpty,
    );
    final r = checkOwnPicture(
      'apex',
      'dark',
      flat(255, 255, 255),
      dash: false,
      lock: true,
    );
    expect(r.refusals, isEmpty, reason: r.refusals.join('\n'));
    expect(r.scrims.values.any((strength) => strength > 0), isTrue);
    expect(r.scrims.values.every((s) => s <= PackCore.scrimMax), isTrue);
  });

  test('an invalid picture still receives an actionable refusal', () {
    final r = checkOwnPicture(
      'classic',
      'dark',
      PackPicture(2, 2, Uint8List(1)),
      dash: true,
      lock: false,
    );
    expect(r.refusals, isNotEmpty);
    expect(plainRefusal(r.refusals.first), contains('pixels do not match'));
  });

  test('Photo First stacks its readings on one left edge, clear of each other and of the Trunk key', () async {
    final pack = parsePack(
      await photoFirstPackBytes(
        id: 'river-photo',
        version: 1,
        name: 'River',
        side: 'both',
        png: png,
        dash: true,
        lock: true,
      ),
    ).pack!;
    final elements = (pack.dash as PackElements).elements;
    bool waits(PackElement e, String kind) => e.whens.any((w) => w.kind == kind);
    // What is always there: not the media row (only while something plays)
    // and not the mode picker (only while the rider has it open).
    final standing = [
      for (final e in elements)
        if (!waits(e, 'mediaHasTrack') && !(e is PackControl && e.name == 'modePicker')) e,
    ];
    // The speed's figures and the readings around it start where the mode does.
    expect({for (final e in elements) if (e.rect.left < 200) e.rect.left}, {144});
    for (var i = 0; i < elements.length; i++) {
      final a = elements[i];
      if (a is PackControl && a.name == 'modePicker') continue;
      // Their plates are fitted with 10 px to spare: 24 keeps them off the key.
      expect(a.rect.overlaps(PackCore.trunkKeyRect.inflate(24)), isFalse, reason: '${a.rect}');
      for (var j = i + 1; j < elements.length; j++) {
        final b = elements[j];
        if (b is PackControl && b.name == 'modePicker') continue;
        // The power while riding and the odometer while parked share a row.
        if (waits(a, 'riding') && waits(b, 'parked')) continue;
        expect(a.rect.overlaps(b.rect), isFalse, reason: '${a.rect} ${b.rect}');
      }
    }
    // Above the nav bar, below the banner's reach.
    expect(standing.every((e) => e.rect.top >= 216 && e.rect.bottom <= 632), isTrue);
    // The media row is not drawn under the nav bar.
    for (final e in elements) {
      if (waits(e, 'mediaHasTrack')) expect(waits(e, 'navIdle'), isTrue);
    }
    // What a rider looks for besides the speed.
    final binds = {
      for (final e in elements)
        if (e is PackReadout) ...[e.bind, for (final s in e.suffix) ?s.bind],
      for (final e in elements)
        if (e is PackControl)
          for (final f in e.figure)
            if (f is PackReadout) ...[f.bind, for (final s in f.suffix) ?s.bind],
    };
    expect(binds, containsAll(['trip.value', 'ride.odo', 'power.kw', 'range.value', 'media.title']));
  });

  test('the day palette keeps its floors through the strongest glass over a black picture', () {
    final day = BuiltInGrounds.wallpaperDay.colors;
    expect(readabilityGaps(day), isEmpty);
    expect(modeGaps(day), isEmpty);
    expect(hueGaps(day), isEmpty);
    // The strongest glass lets a tenth of the picture through.
    final glass = Color.lerp(day.ink, const Color(0xFF000000), 1 - PackCore.glassMaxOpacity)!;
    for (final MapEntry(:key, :value) in day.accents.entries) {
      expect(contrast(value, glass), greaterThanOrEqualTo(PackCore.gaugeContrast), reason: key);
    }
    for (final c in [day.bone, day.warning, day.critical]) {
      expect(contrast(c, glass), greaterThanOrEqualTo(PackCore.textContrast));
    }
  });

  test('both layouts pass with both palettes and no dimming over dark, white and bright pictures', () async {
    for (final photoFirst in [false, true]) {
      final bytes = photoFirst
          ? await photoFirstPackBytes(id: 'river', version: 1, name: 'River', side: 'both', png: png, dash: true, lock: true)
          : ownPackBytes(id: 'river', version: 1, name: 'River', side: 'both', png: png, dash: true, lock: true);
      for (final picture in [flat(8, 10, 14), flat(255, 255, 255), flat(232, 150, 196), flat(120, 120, 120)]) {
        final r = await checkPackBytes(bytes, decode: decodesAs(picture));
        expect(r.refusals, isEmpty, reason: 'photo first $photoFirst: ${r.refusals.join('\n')}');
      }
    }
  });

  group('a pack file', () {
    test("OpenDash's minimal example passes", () async {
      final r = await checkPackBytes(
        File('test/fixtures/theme_packs/minimal.odtheme').readAsBytesSync(),
      );
      expect(r.refusals, isEmpty);
      expect(r.pack!.name, 'Dusk');
    });

    test(
      'one with a layout of its own passes: OpenDash draws layouts',
      () async {
        // Text is measured in the faces OpenDash bundles, as on the phone.
        for (final (family, files) in const [
          ('Archivo', ['Archivo-Variable.ttf']),
          (
            'Barlow Condensed',
            ['BarlowCondensed-Regular.ttf', 'BarlowCondensed-SemiBold.ttf'],
          ),
          ('Chakra Petch', ['ChakraPetch-Bold.ttf']),
        ]) {
          final loader = FontLoader(family);
          for (final f in files) {
            loader.addFont(
              Future.value(
                ByteData.sublistView(File('assets/fonts/$f').readAsBytesSync()),
              ),
            );
          }
          await loader.load();
        }
        final r = await checkPackBytes(
          File('test/fixtures/theme_packs/full.odtheme').readAsBytesSync(),
          decode: decodesAs(flat(8, 10, 14)),
        );
        expect(r.refusals, isEmpty);
      },
    );

    test(
      "one on another pack's layout is held back: OpenDash cannot draw one yet",
      () async {
        final j = jsonDecode(
          File('test/fixtures/theme_packs/minimal.odtheme').readAsStringSync(),
        ) as Map;
        j['dash'] = {'base': 'someone-else'};
        final r = await checkPackBytes(utf8.encode(jsonEncode(j)));
        expect(r.refusals.single.rule, PackRule.format);
      },
    );

    test("a built-in theme's id that moved to the gallery passes only as a gallery pack", () async {
      final j = jsonDecode(
        File('test/fixtures/theme_packs/minimal.odtheme').readAsStringSync(),
      ) as Map;
      j['id'] = 'cockpit';
      final bytes = utf8.encode(jsonEncode(j));
      expect((await checkPackBytes(bytes)).pack, isNull);
      expect(
        (await checkPackBytes(bytes, fromGallery: true)).refusals,
        isEmpty,
      );
    });

    test('its pictures are measured as OpenDash would draw them', () async {
      final bytes = ownPackBytes(
        id: 'dusk',
        version: 1,
        name: 'Dusk',
        side: 'dark',
        png: png,
        dash: true,
        lock: true,
      );
      expect(
        (await checkPackBytes(
          bytes,
          decode: decodesAs(flat(8, 10, 14)),
        )).refusals,
        isEmpty,
      );
      final white = await checkPackBytes(
        bytes,
        decode: decodesAs(flat(255, 255, 255)),
      );
      expect(white.refusals, isEmpty, reason: white.refusals.join('\n'));
      expect(
        (await checkPackBytes(
          bytes,
          decode: (_) async => null,
        )).refusals.single.rule,
        PackRule.picture,
      );
    });

    test('one for a newer OpenDash than the scooter has', () async {
      final j = jsonDecode(
        File('test/fixtures/theme_packs/minimal.odtheme').readAsStringSync(),
      ) as Map;
      j['minOpenDash'] = 70000;
      final bytes = utf8.encode(jsonEncode(j));
      expect(
        (await checkPackBytes(
          bytes,
          scooterBuild: 60000,
        )).refusals.single.message,
        contains('newer OpenDash'),
      );
      expect(
        (await checkPackBytes(bytes, scooterBuild: 70000)).refusals,
        isEmpty,
      );
      expect((await checkPackBytes(bytes)).refusals, isEmpty);
    });

    test('a file that is not a pack', () async {
      expect(
        (await checkPackBytes(utf8.encode('hello'))).refusals.single.rule,
        PackRule.unreadable,
      );
    });
  });
}
