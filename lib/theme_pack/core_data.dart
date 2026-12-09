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
  static const maxSystemClassicPalettes = 9;

  static const textFloor = 20.0, ridingLabel = 20.0, ridingValue = 26.0;
  static const touchMin = 80.0,
      touchControl = 64.0,
      touchPrimary = 88.0,
      touchCritical = 112.0;
  static const textContrast = 4.5, gaugeContrast = 3.0;
  // A photo is decoration. If needed, a reading's safe surface may cover it
  // completely; the rest of the photo remains visible around that surface.
  static const scrimStep = 0.05, scrimMax = 1.0, ridingDim = 0.30;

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
      maxSlotElements = 8,
      maxInstalledBytes = 40 * 1024 * 1024;

  static const families = ['Archivo', 'Barlow Condensed', 'Chakra Petch'];

  /// `VolumeLook.meterSize`.
  static const volumeMeter = Size(120, 196);
  static const builtInIds = {
    'classic',
    'apex',
    'pulse',
    'ember',
    'blades',
    'ribbon',
    'terrain',
    'cockpit',
  };

  /// Built-in gallery themes, in the order the picker and gallery use.
  /// Their definitions live in the signed theme gallery, not in OpenDash.
  /// Classic is reserved for the bundled system pack and never enters the
  /// public gallery.
  static const galleryThemeIds = [
    'apex',
    'pulse',
    'ember',
    'blades',
    'ribbon',
    'terrain',
    'cockpit',
  ];
  static const galleryIds = {
    'apex',
    'pulse',
    'ember',
    'blades',
    'ribbon',
    'terrain',
    'cockpit',
  };

  /// The least room each of core's controls takes a touch in.
  static const controlFloors = <String, Size>{
    'modeBadge': Size(touchMin, touchMin),
    // Five rows of at least touchMin, 8 apart.
    'modePicker': Size(touchMin, 5 * touchMin + 4 * 8),
    'trip': Size(touchMin, touchControl),
    'temps': Size(touchMin, touchMin),
    'appsKey': Size(touchMin, touchMin),
    'settingsKey': Size(touchMin, touchMin),
    'trunkKey': Size(touchMin, touchMin),
    'shortcutKey': Size(touchMin, touchMin),
    // Previous, play / pause, next, 8 apart.
    'mediaTransport': Size(3 * touchMin + 2 * 8, touchMin),
    'navClose': Size(touchMin, touchControl),
    // Drawn, never tapped.
    'turnArrow': Size.zero,
    'volumeKey': Size(touchMin, touchMin),
    'chargeLimitKey': Size(touchMin, touchMin),
  };

  /// `StripStyle.rectOf`: the slots of the bottom strip, on the canvas.
  static const stripSlots = <String, Rect>{
    'leading': Rect.fromLTWH(24, 696, 216, 72),
    'centre': Rect.fromLTWH(480, 696, 320, 72),
  };

  /// `StripStyle.band`.
  static const stripBand = Rect.fromLTWH(0, 696, 1280, 72);

  /// `StripStyle.slotControls`, and the least room each takes a touch in
  /// there: the strip's height, never under the trip's floor.
  static const slotControls = {
    'appsKey',
    'settingsKey',
    'trunkKey',
    'shortcutKey',
  };
  static const slotTouch = Size(touchMin, touchControl);

  /// The colours core draws the strip's icons, words and clock in, with the
  /// contrast each is held to over a ground it does not band.
  static const stripInks = {
    'bone': textContrast,
    'ash': textContrast,
    'warning': textContrast,
    'critical': textContrast,
  };

  /// `LockStyle().faceRect`: where a lock face is drawn.
  static const lockFace = Rect.fromLTRB(96, 88, 676, 592);

  /// `LockStyle(layout: LockLayout.centre).faceRect`: the band under the keys.
  static const lockFaceCentre = Rect.fromLTRB(96, 672, 1144, 752);

  /// [faceLeft]: `LockStyle.faceLeft`, the side layout's left edge.
  static Rect lockFaceFor(String layout, {double faceLeft = 96}) =>
      layout == 'centre'
      ? lockFaceCentre
      : Rect.fromLTRB(faceLeft, lockFace.top, lockFace.right, lockFace.bottom);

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
    bool stripOnCharging = false,
  }) {
    final dash = scene.face == PackFace.dash;
    final bottom =
        stripAtBottom &&
        (dash || (scene.face == PackFace.charging && stripOnCharging));
    return [
      if (bottom) ...[
        const CoreLayer('turn signals and tell-tales', _top),
        const CoreLayer('status strip', _bottom),
      ] else
        const CoreLayer('status strip', _top),
      if (dash && !bottom && telltales == 'belowStatus')
        CoreLayer(
          'tell-tales',
          Rect.fromLTWH(64, 72 + scene.shift, _telltaleWidth, 36),
        ),
      if (dash && quickControls == 'rightEdge')
        const CoreLayer(
          'quick controls handle',
          Rect.fromLTRB(1236, 220, 1280, 572),
        ),
      if (dash && quickControls == 'topRightPull')
        const CoreLayer(
          'quick controls handle',
          Rect.fromLTRB(1016, 0, 1072, 116),
        ),
      if (dash && nav == 'bar' && scene.nav)
        const CoreLayer('nav bar', Rect.fromLTRB(0, 632, 1280, 696)),
      if (dash && !bottom && appsEntry.contains('swipeUp') && !scene.moving)
        const CoreLayer('apps handle', Rect.fromLTRB(572, 748, 708, 768)),
    ];
  }

  /// How far the banner and call bar reach, under the top band, for either
  /// strip: an element here is faded while one is up, and a must-have may
  /// not lie here.
  static Rect alertReach({required bool stripAtBottom}) =>
      const Rect.fromLTRB(0, 72, 1280, 72 + 88 + 56);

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

  /// [lockRegions] with the keys in the middle: Emergency left of them, the
  /// way out and Lock handlebar right of them, the face in a band under.
  static const lockRegionsCentre = <CoreRegion>[
    CoreRegion('keypad', Rect.fromLTWH(452, 160, 376, 496), 'text'),
    CoreRegion('emergency', Rect.fromLTRB(96, 544, 247, 656), 'text'),
    CoreRegion('way-out', Rect.fromLTRB(852, 160, 1184, 656), 'text'),
    CoreRegion('heading', Rect.fromLTRB(452, 40, 828, 96), 'text'),
    CoreRegion('brightness', Rect.fromLTRB(1168, 662, 1248, 742), 'gauge'),
    CoreRegion('face', lockFaceCentre, 'text'),
  ];

  /// With [faceLeft], the face and Emergency start there and the way out
  /// follows Emergency, as `LockStyle.emergencyRoom` moves them.
  static List<CoreRegion> lockRegionsFor(
    String layout, {
    double faceLeft = 96,
  }) => layout == 'centre'
      ? lockRegionsCentre
      : faceLeft == 96
      ? lockRegions
      : [
          for (final r in lockRegions)
            switch (r.id) {
              'emergency' => CoreRegion(
                r.id,
                Rect.fromLTRB(
                  faceLeft,
                  r.rect.top,
                  faceLeft + r.rect.width,
                  r.rect.bottom,
                ),
                r.kind,
              ),
              'way-out' => CoreRegion(
                r.id,
                Rect.fromLTRB(
                  faceLeft + 151,
                  r.rect.top,
                  r.rect.right,
                  r.rect.bottom,
                ),
                r.kind,
              ),
              'face' => CoreRegion(
                r.id,
                Rect.fromLTRB(
                  faceLeft,
                  r.rect.top,
                  r.rect.right,
                  r.rect.bottom,
                ),
                r.kind,
              ),
              _ => r,
            },
        ];

  /// Classic's protected regions, held equal to its system pack and code
  /// fallback by conformance checks.
  static const classicProtected = <CoreRegion>[
    CoreRegion('speed', Rect.fromLTWH(300, 90, 680, 560), 'gauge'),
    CoreRegion('mode-ladder', Rect.fromLTWH(72, 120, 200, 360), 'accentText'),
    CoreRegion('widget-pages', Rect.fromLTWH(960, 100, 300, 560), 'text'),
    CoreRegion('trip-strip', Rect.fromLTWH(0, 668, 1280, 100), 'text'),
  ];
}
