import 'package:flutter/painting.dart';

import '../theme_pack/core_data.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/palette_check.dart';
import 'classic_palettes.g.dart';

/// What OpenDash checks a rider's own picture under Classic or Apex against.
/// Apex's protected regions and palettes are copied here. Classic palettes
/// are generated from opendash-themes/system/classic/pack.json; its protected
/// regions come with the copied OpenDash-owned [PackCore]. Run
/// `tool/classic_palette_sync.dart` when the Classic system pack changes.
abstract final class BuiltInGrounds {
  static const apexProtected = <CoreRegion>[
    CoreRegion('power', Rect.fromLTWH(40, 84, 1194, 76), 'gauge'),
    CoreRegion('hero', Rect.fromLTWH(20, 188, 620, 300), 'text'),
    CoreRegion('mode', Rect.fromLTWH(820, 188, 420, 96), 'text'),
    CoreRegion('panel', Rect.fromLTWH(820, 296, 420, 264), 'text'),
    CoreRegion('card', Rect.fromLTWH(40, 528, 720, 100), 'text'),
  ];

  static const _diyNight = Color(0xFFE0457B), _diyDay = Color(0xFFB0245A);

  static const classicNight = classicSystemDark;
  static const classicDay = classicSystemLight;
  /// A picture theme's day palette: Classic's Glacier Light with its
  /// colours taken darker. The glass behind text over a picture lets a
  /// tenth of the picture through, and Glacier Light's parked, mode and
  /// warning colours stand at about 3:1 and 4.6:1 on its own ground, so
  /// over nearly any photo they failed and the photo was dimmed by up to
  /// 80% instead (2026-12-12). These keep a margin over a dark tenth; each
  /// keeps its hue, so NORMAL and HYPER stay apart for deuteranopia.
  static const wallpaperDay = PackPalette(
    'glacier-light',
    PackColors(
      light: true,
      ink: Color(0xFFEAF1F8),
      inkLift: Color(0xFFFFFFFF),
      bone: Color(0xFF0B1220),
      ash: Color(0xFF475569),
      slate: Color(0xFFCBD7E6),
      eco: Color(0xFF047857),
      normal: Color(0xFF0052CC),
      sport: Color(0xFFC2410C),
      hyper: Color(0xFF9333EA),
      charging: Color(0xFF0E7490),
      parked: Color(0xFF64748B),
      critical: Color(0xFFB91C1C),
      warning: Color(0xFF92400E),
      diyColor: Color(0xFFBE185D),
    ),
    name: 'Glacier Light',
  );
  static const classicPalettes = classicSystemPalettes;

  static const apexPalettes = <PackPalette>[
    PackPalette(
      'apex',
      PackColors(
        light: false,
        ink: Color(0xFF0A0A0A),
        inkLift: Color(0xFF161616),
        bone: Color(0xFFF2F2F2),
        ash: Color(0xFF9A9A9A), //
        slate: Color(0xFF262626),
        eco: Color(0xFF39D353),
        normal: Color(0xFF5AA9FF),
        sport: Color(0xFFFF6600),
        hyper: Color(0xFFFF2EC4),
        charging: Color(0xFF33C3F5),
        parked: Color(0xFF8A8A8A),
        critical: Color(0xFFFF3B30),
        warning: Color(0xFFFFC53D),
        brand: Color(0xFFFF6600),
        diyColor: _diyNight,
      ),
    ),
    PackPalette(
      'apex-light',
      PackColors(
        light: true,
        ink: Color(0xFFF2F2F2),
        inkLift: Color(0xFFFFFFFF),
        bone: Color(0xFF0D0D0D),
        ash: Color(0xFF4B4B4B), //
        slate: Color(0xFFD4D4D4),
        eco: Color(0xFF127534),
        normal: Color(0xFF1858BD),
        sport: Color(0xFFA54700),
        hyper: Color(0xFFA6158F),
        charging: Color(0xFF066991),
        parked: Color(0xFF6A6A6A),
        critical: Color(0xFFA80C24),
        warning: Color(0xFF7A5C00),
        brand: Color(0xFFA54700),
        diyColor: _diyDay,
      ),
    ),
  ];

  /// What [theme]'s dash draws over a picture.
  static List<CoreRegion> regions(String theme) =>
      theme == 'apex' ? apexProtected : PackCore.classicProtected;

  /// [theme]'s palettes a picture for [side] (`dark`, `light`, `both`) shows under.
  static List<PackPalette> palettes(String theme, String side) => [
    for (final p in theme == 'apex' ? apexPalettes : classicPalettes)
      if (side == 'both' || p.light == (side == 'light')) p,
  ];
}
