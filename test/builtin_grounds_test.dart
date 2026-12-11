import 'dart:typed_data';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/store/builtin_grounds.dart';
import 'package:opendash_companion/theme_pack/ground_check.dart';
import 'package:opendash_companion/theme_pack/pack_format.dart';
import 'package:opendash_companion/theme_pack/palette_check.dart';

PackPicture flat(int r, int g, int b) => PackPicture(
  16,
  16,
  Uint8List.fromList([
    for (var i = 0; i < 256; i++) ...[r, g, b, 255],
  ]),
);

String hex(Color c) =>
    c.toARGB32().toRadixString(16).substring(2).toUpperCase();

String roles(PackColors c) => [
  for (final r in [...PackColors.roles, 'diy', 'brand'])
    c.role(r) == null ? '-' : hex(c.role(r)!),
].join(' ');

/// The values OpenDash had on 2026-12-08 (theme-packs-2a). A change in
/// OpenDash is copied by hand into lib/store/builtin_grounds.dart and here.
void main() {
  test("Apex's protected regions", () {
    expect(
      [
        for (final r in BuiltInGrounds.apexProtected)
          '${r.id} ${r.kind} ${r.rect.left} ${r.rect.top} ${r.rect.width} ${r.rect.height}',
      ],
      [
        'power gauge 40.0 84.0 1194.0 76.0',
        'hero text 20.0 188.0 620.0 300.0',
        'mode text 820.0 188.0 420.0 96.0',
        'panel text 820.0 296.0 420.0 264.0',
        'card text 40.0 528.0 720.0 100.0',
      ],
    );
  });

  test('the palettes', () {
    expect(
      {
        for (final p in [
          ...BuiltInGrounds.classicPalettes,
          ...BuiltInGrounds.apexPalettes,
        ])
          '${p.id}${p.light ? ' light' : ''}': roles(p.colors),
      },
      {
        'dark': '05070A 0B0E13 ECEEF1 8A919C 232932 35D39E 78AEFF FF7A1A D65CFF 4CE0D2 6E7886 FF3B4E FFC53D F0559A -',
        'midnight': '0A0A14 10101E D8DCE6 787E98 1E1E32 2EC48A 6B9EFF FF6B2C C44DFF 40D6C8 5C6278 FF3040 FFB830 E0457B -',
        'ember': '0C0806 141008 F0E8DC 9A8E7E 2A2218 4EC87A E8A040 FF5522 E04CC8 60C8A0 7A6E5E FF2828 FFF04A E0457B -',
        'carbon-gt': '090A0D 14171E F5F7FA 8C95A6 292F3B 2ED573 FFB020 FF6A00 FF2D55 38BDF8 6C7485 FF3B30 FFCC00 F0559A -',
        'neon-pulse': '060814 0F142B EEF6FF 7C8FB8 23305E 00FFA3 00F0FF 9B6BFF FF2E93 38F9D7 5D6B94 FF3366 FFD166 F080F0 -',
        'emerald-stealth': '050B08 0D1A14 ECFDF5 7EA695 1F3B2E 22E58B 38BDF8 F59E0B A855F7 6EF3B5 5A7A6B FF4D4F FBBF24 E0457B -',
        'crimson-track': '0D0709 1A0F13 FFF1F2 A8858B 3A2228 4ADE80 FF47C2 FF5536 FF9500 38BDF8 7D5F66 FF1744 FFA726 F0559A -',
        'light light': 'F2F4F7 FFFFFF 1A1D23 686E7C E5E7EB 1E9D6F 4A8AE6 E5651A B84CE0 2C9A91 838B9A D52222 A55A05 B0245A -',
        'glacier-light light': 'EAF1F8 FFFFFF 0B1220 4B5C74 CBD7E6 059669 0066FF EA580C 9333EA 0891B2 798BA2 C81E1E AF5109 B0245A -',
        'apex': '0A0A0A 161616 F2F2F2 9A9A9A 262626 39D353 5AA9FF FF6600 FF2EC4 33C3F5 8A8A8A FF3B30 FFC53D E0457B FF6600',
        'apex-light light': 'F2F2F2 FFFFFF 0D0D0D 4B4B4B D4D4D4 127534 1858BD A54700 A6158F 066991 6A6A6A A80C24 7A5C00 B0245A A54700',
      },
    );
  });

  test('a side picks its palettes; the regions follow the theme', () {
    expect(BuiltInGrounds.palettes('classic', 'light').map((p) => p.id), [
      'light',
      'glacier-light',
    ]);
    expect(BuiltInGrounds.palettes('apex', 'dark').map((p) => p.id), ['apex']);
    expect(BuiltInGrounds.palettes('apex', 'both'), hasLength(2));
    expect(BuiltInGrounds.regions('classic'), PackCore.classicProtected);
    expect(BuiltInGrounds.regions('apex'), BuiltInGrounds.apexProtected);
  });

  test(
    'near-ink pictures pass and local glass uses safe built-in palettes',
    () {
      for (final theme in ['classic', 'apex']) {
        expect(
          checkGroundUnder(
            BuiltInGrounds.regions(theme),
            BuiltInGrounds.palettes(theme, 'dark'),
            flat(8, 10, 14),
          ).refusals,
          isEmpty,
        );
        final white = checkGroundUnder(
          BuiltInGrounds.regions(theme),
          BuiltInGrounds.palettes(theme, 'dark'),
          flat(255, 255, 255),
        );
        if (theme == 'classic') {
          expect(white.refusals, isNotEmpty, reason: theme);
          expect(
            white.refusals.every((r) => r.rule == PackRule.picture),
            isTrue,
            reason: theme,
          );
        } else {
          expect(white.refusals, isEmpty, reason: white.refusals.join('\n'));
          expect(white.scrims.values.any((strength) => strength > 0), isTrue);
        }
        expect(
          white.scrims.values.every((s) => s <= PackCore.scrimMax),
          isTrue,
        );
      }
    },
  );
}
