// Copied from OpenDash's lib/theme_pack/core_data.dart by tool/theme_pack_sync.dart. Do not edit.
import 'package:flutter/painting.dart';

import 'pack_scenes.dart';

/// A rect core draws over the cluster and keeps.
class CoreLayer {
  const CoreLayer(this.name, this.rect);
  final String name;
  final Rect rect;

  @override
  String toString() => '$name $rect';
}

/// A built-in theme's protected region, as data.
class CoreRegion {
  const CoreRegion(this.id, this.rect, this.kind);
  final String id;
  final Rect rect;

  /// `text`, `gauge` or `accentText`, as `RegionKind` names them.
  final String kind;
}

/// What the pack check needs to know about core. Held equal to core by
/// `test/theme_pack/core_data_test.dart`, which measures the dashboard.
abstract final class PackCore {
  static const canvas = Size(1280, 768);

  static const textFloor = 20.0, ridingLabel = 20.0, ridingValue = 26.0;
  static const touchMin = 80.0, touchControl = 64.0, touchPrimary = 88.0, touchCritical = 112.0;
  static const textContrast = 4.5, gaugeContrast = 3.0;
  static const scrimStep = 0.05, scrimMax = 0.60, ridingDim = 0.30;

  static const maxBytes = 3 * 1024 * 1024,
      maxElements = 80,
      maxPages = 4,
      maxAssets = 4,
      maxPalettes = 8,
      maxExtras = 8,
      maxBackgrounds = 4,
      maxLabelChars = 12,
      maxLabels = 16,
      maxPolyPoints = 32,
      maxThirdParty = 16,
      maxPacks = 12,
      maxInstalledBytes = 40 * 1024 * 1024;

  static const families = ['Archivo', 'Barlow Condensed', 'Chakra Petch'];
  static const builtInIds = {'classic', 'apex', 'pulse', 'ember', 'blades', 'ribbon', 'terrain', 'cockpit'};

  /// The least room each of core's controls takes a touch in.
  static const controlFloors = <String, Size>{
    'modeBadge': Size(touchMin, touchMin),
    // Five rows of at least touchMin.
    'modePicker': Size(touchMin, 5 * touchMin),
    'trip': Size(touchMin, touchControl),
    'temps': Size(touchMin, touchMin),
    'appsKey': Size(touchMin, touchMin),
    'settingsKey': Size(touchMin, touchMin),
    'trunkKey': Size(touchMin, touchMin),
    'shortcutKey': Size(touchMin, touchMin),
    // Previous, play / pause, next.
    'mediaTransport': Size(3 * touchMin, touchMin),
    'navClose': Size(touchMin, touchControl),
    // Drawn, never tapped.
    'turnArrow': Size.zero,
    'volumeKey': Size(touchMin, touchMin),
    'chargeLimitKey': Size(touchMin, touchMin),
  };

  /// `LockStyle().faceRect`: where a lock face is drawn.
  static const lockFace = Rect.fromLTRB(96, 88, 676, 592);

  /// The charging face has the whole canvas; core's strip stays at the top.
  static const chargingCanvas = Rect.fromLTWH(0, 0, 1280, 768);

  static const _top = Rect.fromLTWH(0, 0, 1280, 72);
  static const _bottom = Rect.fromLTWH(0, 696, 1280, 72);

  /// Every lamp the tell-tale row can show at once, from the left margin.
  static const _telltaleWidth = 648.0;

  /// Rects core draws over the cluster and keeps: a pack's text, gauge or
  /// control may not lie under one. The trial bar is left out, as it is
  /// for the built-in themes: it is up for 30 s at a stop only.
  static List<CoreLayer> standing({
    required bool stripAtBottom,
    required String telltales,
    required String quickControls,
    required String nav,
    required Set<String> appsEntry,
    required PackScene scene,
  }) {
    final dash = scene.face == PackFace.dash;
    final bottom = stripAtBottom && dash;
    return [
      if (bottom) ...[const CoreLayer('turn signals and tell-tales', _top), const CoreLayer('status strip', _bottom)]
      else const CoreLayer('status strip', _top),
      if (dash && !bottom && telltales == 'belowStatus')
        CoreLayer('tell-tales', Rect.fromLTWH(64, 72 + scene.shift, _telltaleWidth, 36)),
      if (dash && quickControls == 'rightEdge') const CoreLayer('quick controls handle', Rect.fromLTRB(1236, 220, 1280, 572)),
      if (dash && quickControls == 'topRightPull') const CoreLayer('quick controls handle', Rect.fromLTRB(1016, 0, 1072, 116)),
      if (dash && nav == 'bar' && scene.nav) const CoreLayer('nav bar', Rect.fromLTRB(0, 632, 1280, 696)),
      if (dash && !bottom && appsEntry.contains('swipeUp') && !scene.moving)
        const CoreLayer('apps handle', Rect.fromLTRB(572, 748, 708, 768)),
    ];
  }

  /// How far the banner and call bar reach, under the top band, for either
  /// strip: an element here is faded while one is up, and a must-have may
  /// not lie here.
  static Rect alertReach({required bool stripAtBottom}) => const Rect.fromLTRB(0, 72, 1280, 72 + 88 + 56);

  /// What the lock screen draws over its ground, where a picture under it
  /// is measured: the keypad, Emergency and the way out beside it, the
  /// heading over the keys, brightness, and the face. Held to the lock
  /// screen by `core_data_test.dart`.
  static const lockRegions = <CoreRegion>[
    CoreRegion('keypad', Rect.fromLTWH(772, 160, 376, 496), 'text'),
    CoreRegion('emergency', Rect.fromLTRB(96, 592, 247, 704), 'text'),
    CoreRegion('way-out', Rect.fromLTRB(247, 592, 676, 704), 'text'),
    CoreRegion('heading', Rect.fromLTRB(772, 40, 1148, 96), 'text'),
    CoreRegion('brightness', Rect.fromLTRB(1168, 662, 1248, 742), 'gauge'),
    CoreRegion('face', Rect.fromLTRB(96, 88, 676, 592), 'text'),
  ];

  /// `ClassicTheme().protectedRegions`.
  static const classicProtected = <CoreRegion>[
    CoreRegion('speed', Rect.fromLTWH(300, 90, 680, 560), 'gauge'),
    CoreRegion('mode-ladder', Rect.fromLTWH(72, 120, 200, 360), 'accentText'),
    CoreRegion('widget-pages', Rect.fromLTWH(960, 100, 300, 560), 'text'),
    CoreRegion('trip-strip', Rect.fromLTWH(0, 668, 1280, 100), 'text'),
  ];
}
