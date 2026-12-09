import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/theme_pack/pack_check.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';

void main() {
  test(
    'reserved gallery IDs require gallery provenance; Classic stays reserved',
    () {
      final source = jsonDecode(
        File('test/fixtures/theme_packs/minimal.odtheme').readAsStringSync(),
      ) as Map<String, dynamic>;

      expect(PackCore.galleryThemeIds.toSet(), PackCore.galleryIds);
      for (final id in PackCore.galleryThemeIds) {
        final bytes = utf8.encode(jsonEncode({...source, 'id': id}));

        expect(
          parsePack(bytes).pack,
          isNull,
          reason: '$id from an untrusted source',
        );
        final galleryCopy = parsePack(bytes, fromGallery: true);
        expect(galleryCopy.refusals, isEmpty, reason: id);
        expect(galleryCopy.pack!.galleryCopy, isTrue, reason: id);
      }

      final classic = utf8.encode(jsonEncode({...source, 'id': 'classic'}));
      expect(parsePack(classic, fromGallery: true).pack, isNull);
    },
  );

  test('only a gallery copy receives its named validation waivers', () {
    final pack = jsonDecode(
      File('test/fixtures/theme_packs/full.odtheme').readAsStringSync(),
    ) as Map<String, dynamic>;
    pack['dash']['elements'].firstWhere(
      (element) => element['bind'] == 'hero.text',
    )['rect'][1] = 90;

    final personalBytes = utf8.encode(jsonEncode({...pack, 'id': 'my-theme'}));
    final personal = parsePack(personalBytes);
    expect(personal.refusals, isEmpty);
    expect(
      checkPack(
        personal.pack!,
      ).where((refusal) => refusal.message.contains('must-have stays in view')),
      isNotEmpty,
    );

    final galleryBytes = utf8.encode(jsonEncode({...pack, 'id': 'apex'}));
    final gallery = parsePack(galleryBytes, fromGallery: true);
    expect(gallery.refusals, isEmpty);
    expect(gallery.pack!.galleryCopy, isTrue);
    expect(
      checkPack(
        gallery.pack!,
      ).where((refusal) => refusal.message.contains('must-have stays in view')),
      isEmpty,
    );
  });
}
