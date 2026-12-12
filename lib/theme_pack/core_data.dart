// Copied from OpenDash's lib/theme_pack/core_data.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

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

/// A ground of a pack under one of its palettes, as [scrimKey] names it.
String groundKey(String background, String palette) => '$background/$palette';

/// The strength [path] needs over the one [ground] ([groundKey]) alone; the
/// plain [path] holds the most any ground needs.
String scrimKey(String path, String ground) => '$path@$ground';

/// A built-in theme's protected region, as data.
class CoreRegion {
  const CoreRegion(this.id, this.rect, this.kind, {this.inks = const {}, this.ring});
  final String id;
  final Rect rect;

  /// `text`, `gauge` or `accentText`, as `RegionKind` names them.
  final String kind;

  /// What is drawn there, by palette role (`accent`: the weakest stock mode
  /// accent), with the contrast each is held to; empty: the kind's own, the
  /// caption grey at 4.5:1 for text, the weakest accent at 3:1 otherwise.
  final Map<String, double> inks;

  /// Where in [rect] the region lies, when it is a ring; its glass is that
  /// ring.
  final CoreRing? ring;

  /// The same region over [to].
  CoreRegion moved(Rect to) => CoreRegion(id, to, kind, inks: inks, ring: ring);

  /// Whether [at] is in the region.
  bool contains(Offset at) => rect.contains(at) && (ring?.contains(at) ?? true);
}

/// A band around [center] from [inner] to [outer], from [start] degrees
/// clockwise through [sweep], cut square at its ends.
class CoreRing {
  const CoreRing(this.center, this.inner, this.outer, this.start, this.sweep);
  final Offset center;
  final double inner, outer, start, sweep;

  Offset _at(double degrees, double r) {
    final a = degrees * math.pi / 180;
    return center + Offset(math.cos(a), math.sin(a)) * r;
  }

  bool contains(Offset at) {
    final d = at - center;
    final r = d.distance;
    var a = math.atan2(d.dy, d.dx) * 180 / math.pi;
    while (a < start) {
      a += 360;
    }
    return r >= inner && r <= outer && a <= start + sweep;
  }

  Path get path {
    final rad = math.pi / 180;
    final end = _at(start + sweep, inner);
    return Path()
      ..arcTo(
        Rect.fromCircle(center: center, radius: outer),
        start * rad,
        sweep * rad,
        true,
      )
      ..lineTo(end.dx, end.dy)
      ..arcTo(
        Rect.fromCircle(center: center, radius: inner),
        (start + sweep) * rad,
        -sweep * rad,
        false,
      )
      ..close();
  }

  /// Its bounds: [path]'s own take in its arcs' control points.
  Rect get bounds {
    var b = Rect.fromPoints(_at(start, inner), _at(start, outer));
    for (var d = 0.0; d <= sweep; d += 0.25) {
      for (final r in [inner, outer]) {
        final p = _at(start + d, r);
        b = b.expandToInclude(Rect.fromPoints(p, p));
      }
    }
    return b;
  }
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
  // Keep the photo across the screen and shade only the local reading areas.
  /// The maximum remains translucent so the photo still shows through locally.
  static const glassBlur = 12.0, glassMinOpacity = 0.10, glassMaxOpacity = 0.90;
  static const scrimStep = 0.05, scrimMax = 1.0;

  /// How far core's halo (`haloShadows`, and the dial's under its marks)
  /// darkens, or under dark text lightens, the picture right at a glyph's
  /// or mark's edge: the 10th percentile of the pixels touching a word,
  /// measured on rendered pixels (`test/themes/halo_model_test.dart`).
  /// Glyph coverage differs by rasteriser: macOS measured words at
  /// 0.61-0.64, Linux's (FreeType, as Android's Skia) below 0.6. Held well
  /// under both, so the check never trusts a halo the scooter draws
  /// thinner; the test asks the halo for [haloModelMargin] more.
  static const haloOpacity = 0.4;
  static const haloModelMargin = 0.05;

  /// A halo is held to its floor this much over: where it only just
  /// reaches it on a busy picture, the glyph reads smudgy and gets a pill.
  static const haloMargin = 1.15;

  /// Set to 1 beside a region's path ([pill]) when a halo alone does not
  /// hold it over that picture: the item gets its own pill.
  static const pillMark = '#pill';
  static String pill(String path) => '$path$pillMark';

  /// Set to 1 beside a lock region's path ([solid]) when what core draws
  /// there in the fault red holds its floor over that picture neither by
  /// its halo nor through the most glass: core backs each such item (the
  /// Emergency key, the dots and the line of a wrong passcode, a low
  /// battery's figure) with a solid pill in the palette's ink, on which
  /// the palette holds the red at 4.5:1. The region's other inks keep
  /// their glass.
  static const solidMark = '#solid';
  static String solid(String path) => '$path$solidMark';

  /// The ink a [solid] pill backs, and the lock regions core draws it in.
  static const solidInk = 'critical';
  static const solidBacked = {
    'emergency',
    'pin-dots',
    'pin-hint',
    'face-figures',
  };

  /// Whether core backs [ink] in the region at [path] with a solid pill.
  static bool solidBacks(String path, String ink) =>
      ink == solidInk &&
      solidBacked.contains(path.substring(path.indexOf('.') + 1));

  /// Regions core draws no halo in (the page dots, the brightness key): a
  /// picture that needs anything there gets a pill.
  static const unhaloed = {'page-dots', 'brightness'};

  /// Whether core draws a halo on what lies in the region at [path].
  static bool haloed(String path) =>
      !unhaloed.contains(path.substring(path.indexOf('.') + 1));

  static double glassOpacity(double strength) => strength <= 0
      ? 0
      : glassMinOpacity +
            (glassMaxOpacity - glassMinOpacity) *
                strength.clamp(0.0, 1.0).toDouble();

  /// [maxBytes]: [maxAssets] full-screen WebP photos of ~250 KB, base64 in
  /// the file (4/3), are ~2.7 MB; the rest is the layout and room for a
  /// photo that compresses worse. `FETCH_BYTES_CAP` in PlatformPlugin.kt
  /// is the same number.
  static const maxBytes = 4 * 1024 * 1024,
      maxElements = 80,
      maxPages = 4,
      maxAssets = 8,
      maxPalettes = 8,
      maxExtras = 8,
      maxBackgrounds = 8,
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

  /// Core's fallback Trunk key for layout packs that do not provide one.
  /// The left gutter below the hero readout is reserved across dashboard
  /// layouts; navigation arrows begin below it. Inset from the screen's edge,
  /// not flush against it (owner, 2026-12-13); its right edge is the gutter's.
  static const trunkKeyRect = Rect.fromLTWH(16, 488, 96, 80);
  static const trunkKeyGlassStrength = 0.68;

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
    bool reserveTrunkKey = true,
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
      if (dash && reserveTrunkKey)
        const CoreLayer('core trunk key', trunkKeyRect),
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
  /// heading, the dots and the line under them over the keys, a message in
  /// their place, brightness, the version, and the face. Held to the lock
  /// screen by `core_data_test.dart`.
  static final lockRegions = <CoreRegion>[
    for (var row = 0; row < 4; row++)
      for (var col = 0; col < 3; col++)
        if (row != 3 || col != 0)
          CoreRegion(
            'keypad-$row-$col',
            Rect.fromLTWH(772 + col * 132, 160 + row * 128, 112, 112),
            'text',
          ),
    CoreRegion(
      'emergency',
      Rect.fromLTRB(96, 592, 247, 704),
      'text',
      inks: _emergency,
    ),
    CoreRegion('way-out', Rect.fromLTRB(247, 592, 676, 704), 'text', inks: _wayOut),
    ..._overKeys(960),
    CoreRegion('brightness', Rect.fromLTRB(1168, 662, 1248, 742), 'gauge'),
    CoreRegion('version', Rect.fromLTRB(16, 724, 260, 760), 'text'),
    CoreRegion('face-time', Rect.fromLTRB(96, 120, 664, 258), 'text'),
    CoreRegion('face-date', Rect.fromLTRB(96, 258, 496, 296), 'text'),
    // The battery and the range are one row that flows with their widths.
    CoreRegion(
      'face-figures',
      Rect.fromLTRB(96, 356, 676, 452),
      'text',
      inks: _levels,
    ),
    CoreRegion(
      'face-charge',
      Rect.fromLTRB(96, 466, 676, 502),
      'text',
      inks: _charge,
    ),
  ];

  /// Emergency's word and edge, in the fault red.
  static const _emergency = {'critical': textContrast};

  /// The way out, and Lock handlebar with the line saying why.
  static const _wayOut = {
    'ash': textContrast,
    'bone': textContrast,
    'warning': textContrast,
  };

  /// A figure in grey or bone, or in the low battery's colours.
  static const _levels = {
    'ash': textContrast,
    'critical': textContrast,
    'warning': textContrast,
  };

  /// The charger's line: the charging colour, held as the palette holds it
  /// on the ink, or the warning amber.
  static const _charge = {
    'charging': gaugeContrast,
    'warning': textContrast,
  };

  /// Over the keys centred at [x]: the heading (or why the keys wait), a
  /// message in its place, the dots (or the lockout's line) and "Wrong
  /// passcode" under them.
  static List<CoreRegion> _overKeys(double x) => [
    CoreRegion(
      'heading',
      Rect.fromLTRB(x - 188, 40, x + 188, 96),
      'text',
      inks: {'ash': textContrast, 'warning': textContrast},
    ),
    CoreRegion('message', Rect.fromLTRB(x - 250, 16, x + 250, 74), 'text'),
    CoreRegion(
      'pin-dots',
      Rect.fromLTRB(x - 170, 96, x + 170, 126),
      'gauge',
      inks: {
        'ash': gaugeContrast,
        'parked': gaugeContrast,
        'accent': gaugeContrast,
        'critical': textContrast,
      },
    ),
    CoreRegion(
      'pin-hint',
      Rect.fromLTRB(x - 200, 128, x + 200, 158),
      'text',
      inks: {'critical': textContrast},
    ),
  ];

  /// [lockRegions] with the keys in the middle: Emergency left of them, the
  /// way out and Lock handlebar right of them, the face in a band under.
  static final lockRegionsCentre = <CoreRegion>[
    for (final r in lockRegions)
      if (r.id.startsWith('keypad-'))
        CoreRegion(r.id, r.rect.shift(const Offset(-320, 0)), r.kind),
    CoreRegion(
      'emergency',
      Rect.fromLTRB(96, 544, 247, 656),
      'text',
      inks: _emergency,
    ),
    CoreRegion('way-out', Rect.fromLTRB(852, 160, 1184, 656), 'text', inks: _wayOut),
    ..._overKeys(640),
    CoreRegion('brightness', Rect.fromLTRB(1168, 662, 1248, 742), 'gauge'),
    CoreRegion('version', Rect.fromLTRB(16, 8, 260, 44), 'text'),
    // One line that flows: the date or the charger's line follows the time,
    // and the battery and the range stand at the right. Neighbours reach
    // into each other; their plates meet as one.
    CoreRegion('face-time', Rect.fromLTRB(96, 672, 340, 752), 'text'),
    CoreRegion(
      'face-status',
      Rect.fromLTRB(300, 672, 720, 752),
      'text',
      inks: {..._charge, 'ash': textContrast},
    ),
    CoreRegion(
      'face-figures',
      Rect.fromLTRB(720, 672, 1144, 752),
      'text',
      inks: _levels,
    ),
  ];

  /// With [faceLeft], the face and Emergency move by as much from 96, and
  /// the way out follows Emergency, as `LockStyle.emergencyRoom` moves them.
  static List<CoreRegion> lockRegionsFor(
    String layout, {
    double faceLeft = 96,
  }) {
    if (layout == 'centre') return lockRegionsCentre;
    if (faceLeft == 96) return lockRegions;
    final dx = faceLeft - 96;
    return [
      for (final r in lockRegions)
        r.id == 'emergency' || r.id.startsWith('face-')
            ? r.moved(Rect.fromLTRB(r.rect.left + dx, r.rect.top, r.rect.right + dx, r.rect.bottom))
            : r.id == 'way-out'
            ? r.moved(Rect.fromLTRB(faceLeft + 151, r.rect.top, r.rect.right, r.rect.bottom))
            : r,
    ];
  }

  /// Classic's protected regions, held equal to its system pack and code
  /// fallback by conformance checks.
  static const classicProtected = <CoreRegion>[
    // The speed's numerals sit in the centre of its dial. The ring and labels
    // are drawn with their own edge contrast; shading the entire 680 px dial
    // used to turn a rider's whole photograph into a dark circular panel.
    CoreRegion('speed', Rect.fromLTWH(470, 300, 340, 190), 'gauge'),
    // Frost the labels where they sit, leaving the gaps between gear labels
    // clear so this never becomes a tall panel over the rider's picture.
    CoreRegion('mode-ladder-0', Rect.fromLTWH(72, 128, 232, 60), 'accentText'),
    CoreRegion('mode-ladder-1', Rect.fromLTWH(72, 198, 232, 60), 'accentText'),
    CoreRegion('mode-ladder-2', Rect.fromLTWH(72, 268, 232, 60), 'accentText'),
    CoreRegion('mode-ladder-3', Rect.fromLTWH(72, 338, 232, 60), 'accentText'),
    CoreRegion('mode-ladder-4', Rect.fromLTWH(72, 408, 232, 60), 'accentText'),
    // The side panel's pages: the battery ring and each reading read by
    // their halo; a reading the halo does not hold gets its own pill, never
    // one card over the column.
    CoreRegion(
      'widget-pages',
      Rect.fromLTWH(1016, 168, 200, 428),
      'text',
      inks: {'ash': textContrast, 'accent': gaugeContrast},
    ),
    CoreRegion('trip-odometer', Rect.fromLTWH(72, 680, 290, 64), 'text'),
    // The trip's figure follows the odometer's: it starts where that one
    // may end.
    CoreRegion('trip-value', Rect.fromLTWH(340, 680, 358, 64), 'text'),
    CoreRegion('trip-aside', Rect.fromLTWH(820, 680, 396, 64), 'text'),
    // The speed's arc, as `SpeedDial` draws it (centre 640, 430; radius
    // 280, a 12 px stroke), and the scale's ticks (r 290-306). Each reads by
    // its halo; where that does not hold, the dial draws a thin band under
    // the arc's line and a sliver under each tick. The rect is the ring's
    // bounds.
    CoreRegion(
      'dial-arc',
      Rect.fromLTRB(346, 136, 934, 586),
      'gauge',
      inks: {'accent': gaugeContrast},
      ring: CoreRing(Offset(640, 430), 266, 294, 148, 244),
    ),
    CoreRegion(
      'dial-ticks',
      Rect.fromLTRB(328, 118, 952, 600),
      'gauge',
      inks: {'ash': gaugeContrast},
      ring: CoreRing(Offset(640, 430), 284, 312, 147, 246),
    ),
    // The scale's numerals, of every scale 80-200 km/h and 40-120 mph,
    // from 312 out, the widest inked to 361. Measured over the whole ring,
    // wherever a scale puts one; the dial draws a plate under each numeral
    // it shows.
    CoreRegion(
      'dial-numerals',
      Rect.fromLTRB(278, 68, 1002, 643),
      'gauge',
      inks: {'ash': gaugeContrast},
      ring: CoreRing(Offset(640, 430), 308, 362, 144, 252),
    ),
    // The unit under the speed, its line kept when a letter stands there.
    CoreRegion('speed-unit', Rect.fromLTWH(560, 498, 160, 28), 'text'),
    // The power row (caption, bar, kW) and the word under it: READY or
    // PARKED, REGEN or BATTERY LIMIT.
    CoreRegion(
      'power',
      Rect.fromLTRB(440, 546, 882, 614),
      'gauge',
      inks: {
        'ash': textContrast,
        'warning': textContrast,
        'accent': gaugeContrast,
      },
    ),
    // The shortcut and Trunk keys, which draw their own glass.
    CoreRegion('left-keys', Rect.fromLTWH(72, 492, 228, 108), 'text'),
    // The widget pages' dots, the current one in bone.
    CoreRegion(
      'page-dots',
      Rect.fromLTWH(1044, 604, 144, 32),
      'gauge',
      inks: {'bone': gaugeContrast},
    ),
  ];
}
