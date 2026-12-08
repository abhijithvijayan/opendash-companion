// Copied from OpenDash's lib/theme_pack/palette_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'color_maths.dart';

/// A palette's colours by role, as a pack or a built-in theme gives them.
class PackColors {
  const PackColors({
    required this.light,
    required this.ink,
    required this.inkLift,
    required this.bone,
    required this.ash,
    required this.slate,
    required this.eco,
    required this.normal,
    required this.sport,
    required this.hyper,
    required this.charging,
    required this.parked,
    required this.critical,
    required this.warning,
    this.brand,
    this.diyColor,
    this.extras = const {},
  });

  /// `DashTheme.diyNight` and `DashTheme.diyDay`, held equal by a test.
  static const diyNight = Color(0xFFE0457B);
  static const diyDay = Color(0xFFB0245A);

  static const roles = [
    'ink', 'inkLift', 'bone', 'ash', 'slate', 'eco', 'normal', 'sport', 'hyper', 'charging', 'parked', 'critical', 'warning', //
  ];

  final bool light;
  final Color ink, inkLift, bone, ash, slate, eco, normal, sport, hyper, charging, parked, critical, warning;
  final Color? brand;
  final Color? diyColor;
  final Map<String, Color> extras;

  Color get diy => diyColor ?? (light ? diyDay : diyNight);

  PackColors withExtras(Map<String, Color> extras) => PackColors(
        light: light, ink: ink, inkLift: inkLift, bone: bone, ash: ash, slate: slate, eco: eco, normal: normal, sport: sport, //
        hyper: hyper, charging: charging, parked: parked, critical: critical, warning: warning, brand: brand, diyColor: diyColor, extras: extras,
      );

  Color? role(String name) => switch (name) {
        'ink' => ink,
        'inkLift' => inkLift,
        'bone' => bone,
        'ash' => ash,
        'slate' => slate,
        'eco' => eco,
        'normal' => normal,
        'sport' => sport,
        'hyper' => hyper,
        'charging' => charging,
        'parked' => parked,
        'critical' => critical,
        'warning' => warning,
        'brand' => brand,
        'diy' => diy,
        _ => extras[name],
      };

  Map<String, Color> get stockModes => {'ECO': eco, 'NORMAL': normal, 'SPORT': sport, 'HYPER': hyper};
  Map<String, Color> get modes => {...stockModes, 'DIY': diy};
  Map<String, Color> get accents => {...modes, 'CHARGING': charging, 'PARKED': parked};
}

/// How far apart (CIE76, as seen) a mode accent must be from another mode
/// accent and from the fault red. Protanopia and deuteranopia are the common
/// deficiencies (about one man in twelve); tritanopia is rare and held only
/// against the fault red. A mode is also always a word on screen, so
/// accents among themselves are held lower than against the red.
const modesApart = {ColorVision.typical: 15.0, ColorVision.protanopia: 5.0, ColorVision.deuteranopia: 5.0};
const apartFromCritical = {
  ColorVision.typical: 10.0,
  ColorVision.protanopia: 10.0,
  ColorVision.deuteranopia: 10.0,
  ColorVision.tritanopia: 5.0,
};

/// Mode accents too near each other or the fault red, as `<vision> A~B`.
Set<String> modeGaps(PackColors c) {
  final gaps = <String>{};
  final modes = c.modes;
  final names = modes.keys.toList();
  for (final v in ColorVision.values) {
    final floor = modesApart[v];
    if (floor != null) {
      for (var i = 0; i < names.length; i++) {
        for (var j = i + 1; j < names.length; j++) {
          if (v.deltaE(modes[names[i]]!, modes[names[j]]!) < floor) gaps.add('${v.name} ${names[i]}~${names[j]}');
        }
      }
    }
    for (final e in modes.entries) {
      if (v.deltaE(e.value, c.critical) < apartFromCritical[v]!) gaps.add('${v.name} ${e.key}~critical');
    }
  }
  return gaps;
}

/// Every pairing that falls below its contrast floor, in words.
List<String> readabilityGaps(PackColors t) {
  final gaps = <String>[];
  void atLeast(String what, Color fg, Color bg, double min) {
    final got = contrast(fg, bg);
    if (got < min) gaps.add('$what: ${got.toStringAsFixed(2)}:1, needs $min:1');
  }

  atLeast('text on the ground', t.bone, t.ink, 7);
  atLeast('text on a card', t.bone, t.inkLift, 7);
  for (final (name, ground) in [('ground', t.ink), ('card', t.inkLift)]) {
    atLeast('captions on the $name', t.ash, ground, 4.5);
    atLeast('fault red on the $name', t.critical, ground, 4.5);
    atLeast('warning amber on the $name', t.warning, ground, 4.5);
    final weakest = [for (final m in t.stockModes.values) contrast(m, ground)].reduce(math.min);
    atLeast('DIY accent on the $name, as the stock modes', t.diy, ground, math.min(weakest, 4.5));
  }
  for (final e in t.accents.entries) {
    atLeast('${e.key} accent on the ground', e.value, t.ink, 3);
  }
  atLeast('idle mode names', Color.lerp(t.ink, t.ash, 0.8)!, t.ink, 3);
  return gaps;
}

/// Accents whose hue is within 12 degrees of the fault red's.
List<String> hueGaps(PackColors t) {
  final c = HSLColor.fromColor(t.critical);
  return [
    for (final e in t.accents.entries)
      if (HSLColor.fromColor(e.value) case final a when a.saturation >= 0.25)
        if (math.min((a.hue - c.hue).abs(), 360 - (a.hue - c.hue).abs()) < 12) '${e.key} has the hue of the fault red',
  ];
}

/// A pack's own colours may not be taken for the fault red or the warning
/// amber by any colour vision.
List<String> extrasGaps(PackColors t) => [
      for (final e in t.extras.entries)
        for (final (name, signal) in [('critical', t.critical), ('warning', t.warning)])
          if (ColorVision.values.any((v) => v.deltaE(e.value, signal) < apartFromCritical[v]!)) '${e.key} is too near the $name colour',
    ];
