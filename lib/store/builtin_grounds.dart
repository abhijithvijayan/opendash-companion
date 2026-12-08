import 'package:flutter/painting.dart';

import '../theme_pack/core_data.dart';
import '../theme_pack/pack_format.dart';
import '../theme_pack/palette_check.dart';

/// What OpenDash checks a rider's own picture under Classic or Apex against,
/// copied as data: Apex's `protectedRegions` (its `lib/themes/apex/
/// apex_theme.dart`) and both themes' palettes (`DashTheme` in its
/// `lib/theme/dash_theme.dart`, `ApexTheme.night` / `day`). Classic's regions
/// come with the copied `PackCore`. Pinned by test/builtin_grounds_test.dart;
/// copy again when OpenDash changes them.
abstract final class BuiltInGrounds {
  static const apexProtected = <CoreRegion>[
    CoreRegion('power', Rect.fromLTWH(40, 84, 1194, 76), 'gauge'),
    CoreRegion('hero', Rect.fromLTWH(20, 188, 620, 300), 'text'),
    CoreRegion('mode', Rect.fromLTWH(820, 188, 420, 96), 'text'),
    CoreRegion('panel', Rect.fromLTWH(820, 296, 420, 264), 'text'),
    CoreRegion('card', Rect.fromLTWH(40, 528, 720, 100), 'text'),
  ];

  static const _diyNight = Color(0xFFE0457B), _diyDay = Color(0xFFB0245A);

  static const classicNight = PackPalette('dark', PackColors(
    light: false, ink: Color(0xFF05070A), inkLift: Color(0xFF0B0E13), bone: Color(0xFFECEEF1), ash: Color(0xFF8A919C), //
    slate: Color(0xFF232932), eco: Color(0xFF35D39E), normal: Color(0xFF78AEFF), sport: Color(0xFFFF7A1A), hyper: Color(0xFFD65CFF),
    charging: Color(0xFF4CE0D2), parked: Color(0xFF6E7886), critical: Color(0xFFFF3B4E), warning: Color(0xFFFFC53D), diyColor: Color(0xFFF0559A),
  ));

  static const classicDay = PackPalette('light', PackColors(
    light: true, ink: Color(0xFFF2F4F7), inkLift: Color(0xFFFFFFFF), bone: Color(0xFF1A1D23), ash: Color(0xFF686E7C), //
    slate: Color(0xFFE5E7EB), eco: Color(0xFF1E9D6F), normal: Color(0xFF4A8AE6), sport: Color(0xFFE5651A), hyper: Color(0xFFB84CE0),
    charging: Color(0xFF2C9A91), parked: Color(0xFF838B9A), critical: Color(0xFFD52222), warning: Color(0xFFA55A05), diyColor: _diyDay,
  ));

  static const classicPalettes = <PackPalette>[
    classicNight,
    PackPalette('midnight', PackColors(
      light: false, ink: Color(0xFF0A0A14), inkLift: Color(0xFF10101E), bone: Color(0xFFD8DCE6), ash: Color(0xFF787E98), //
      slate: Color(0xFF1E1E32), eco: Color(0xFF2EC48A), normal: Color(0xFF6B9EFF), sport: Color(0xFFFF6B2C), hyper: Color(0xFFC44DFF),
      charging: Color(0xFF40D6C8), parked: Color(0xFF5C6278), critical: Color(0xFFFF3040), warning: Color(0xFFFFB830), diyColor: _diyNight,
    )),
    PackPalette('ember', PackColors(
      light: false, ink: Color(0xFF0C0806), inkLift: Color(0xFF141008), bone: Color(0xFFF0E8DC), ash: Color(0xFF9A8E7E), //
      slate: Color(0xFF2A2218), eco: Color(0xFF4EC87A), normal: Color(0xFFE8A040), sport: Color(0xFFFF5522), hyper: Color(0xFFE04CC8),
      charging: Color(0xFF60C8A0), parked: Color(0xFF7A6E5E), critical: Color(0xFFFF2828), warning: Color(0xFFFFF04A), diyColor: _diyNight,
    )),
    PackPalette('carbon-gt', PackColors(
      light: false, ink: Color(0xFF090A0D), inkLift: Color(0xFF14171E), bone: Color(0xFFF5F7FA), ash: Color(0xFF8C95A6), //
      slate: Color(0xFF292F3B), eco: Color(0xFF2ED573), normal: Color(0xFFFFB020), sport: Color(0xFFFF6A00), hyper: Color(0xFFFF2D55),
      charging: Color(0xFF38BDF8), parked: Color(0xFF6C7485), critical: Color(0xFFFF3B30), warning: Color(0xFFFFCC00), diyColor: Color(0xFFF0559A),
    )),
    PackPalette('neon-pulse', PackColors(
      light: false, ink: Color(0xFF060814), inkLift: Color(0xFF0F142B), bone: Color(0xFFEEF6FF), ash: Color(0xFF7C8FB8), //
      slate: Color(0xFF23305E), eco: Color(0xFF00FFA3), normal: Color(0xFF00F0FF), sport: Color(0xFF9B6BFF), hyper: Color(0xFFFF2E93),
      charging: Color(0xFF38F9D7), parked: Color(0xFF5D6B94), critical: Color(0xFFFF3366), warning: Color(0xFFFFD166), diyColor: Color(0xFFF080F0),
    )),
    PackPalette('emerald-stealth', PackColors(
      light: false, ink: Color(0xFF050B08), inkLift: Color(0xFF0D1A14), bone: Color(0xFFECFDF5), ash: Color(0xFF7EA695), //
      slate: Color(0xFF1F3B2E), eco: Color(0xFF22E58B), normal: Color(0xFF38BDF8), sport: Color(0xFFF59E0B), hyper: Color(0xFFA855F7),
      charging: Color(0xFF6EF3B5), parked: Color(0xFF5A7A6B), critical: Color(0xFFFF4D4F), warning: Color(0xFFFBBF24), diyColor: _diyNight,
    )),
    PackPalette('crimson-track', PackColors(
      light: false, ink: Color(0xFF0D0709), inkLift: Color(0xFF1A0F13), bone: Color(0xFFFFF1F2), ash: Color(0xFFA8858B), //
      slate: Color(0xFF3A2228), eco: Color(0xFF4ADE80), normal: Color(0xFFFF47C2), sport: Color(0xFFFF5536), hyper: Color(0xFFFF9500),
      charging: Color(0xFF38BDF8), parked: Color(0xFF7D5F66), critical: Color(0xFFFF1744), warning: Color(0xFFFFA726), diyColor: Color(0xFFF0559A),
    )),
    classicDay,
    PackPalette('glacier-light', PackColors(
      light: true, ink: Color(0xFFEAF1F8), inkLift: Color(0xFFFFFFFF), bone: Color(0xFF0B1220), ash: Color(0xFF4B5C74), //
      slate: Color(0xFFCBD7E6), eco: Color(0xFF059669), normal: Color(0xFF0066FF), sport: Color(0xFFEA580C), hyper: Color(0xFF9333EA),
      charging: Color(0xFF0891B2), parked: Color(0xFF798BA2), critical: Color(0xFFC81E1E), warning: Color(0xFFAF5109), diyColor: _diyDay,
    )),
  ];

  static const apexPalettes = <PackPalette>[
    PackPalette('apex', PackColors(
      light: false, ink: Color(0xFF0A0A0A), inkLift: Color(0xFF161616), bone: Color(0xFFF2F2F2), ash: Color(0xFF9A9A9A), //
      slate: Color(0xFF262626), eco: Color(0xFF39D353), normal: Color(0xFF5AA9FF), sport: Color(0xFFFF6600), hyper: Color(0xFFFF2EC4),
      charging: Color(0xFF33C3F5), parked: Color(0xFF8A8A8A), critical: Color(0xFFFF3B30), warning: Color(0xFFFFC53D),
      brand: Color(0xFFFF6600), diyColor: _diyNight,
    )),
    PackPalette('apex-light', PackColors(
      light: true, ink: Color(0xFFF2F2F2), inkLift: Color(0xFFFFFFFF), bone: Color(0xFF0D0D0D), ash: Color(0xFF4B4B4B), //
      slate: Color(0xFFD4D4D4), eco: Color(0xFF127534), normal: Color(0xFF1858BD), sport: Color(0xFFA54700), hyper: Color(0xFFA6158F),
      charging: Color(0xFF066991), parked: Color(0xFF6A6A6A), critical: Color(0xFFA80C24), warning: Color(0xFF7A5C00),
      brand: Color(0xFFA54700), diyColor: _diyDay,
    )),
  ];

  /// What [theme]'s dash draws over a picture.
  static List<CoreRegion> regions(String theme) => theme == 'apex' ? apexProtected : PackCore.classicProtected;

  /// [theme]'s palettes a picture for [side] (`dark`, `light`, `both`) shows under.
  static List<PackPalette> palettes(String theme, String side) => [
        for (final p in theme == 'apex' ? apexPalettes : classicPalettes)
          if (side == 'both' || p.light == (side == 'light')) p,
      ];
}
