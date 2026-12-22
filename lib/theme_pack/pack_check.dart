// Copied from OpenDash's lib/theme_pack/pack_check.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:math' as math;

import 'package:flutter/painting.dart';

import 'color_maths.dart';
import 'core_data.dart';
import 'ground_check.dart';
import 'pack_format.dart';
import 'pack_scenes.dart';
import 'palette_check.dart';
import 'picture_check.dart';

/// A picture under an element: what it is, its pixels, the room it fills,
/// what shows through it and its opacity.
typedef _PictureUnder = (String, PackPicture, Rect, Backdrop, double);

typedef MeasureText = Size Function(
  String text, {
  required String family,
  required double size,
  required int weight,
  required bool tabular,
  double spacing,
  double? height,
});

/// One line of [text] as the bundled face draws it.
Size painterMeasure(
  String text, {
  required String family,
  required double size,
  required int weight,
  required bool tabular,
  double spacing = 0,
  double? height,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: family,
        fontSize: size,
        fontWeight: FontWeight.values[(weight ~/ 100 - 1).clamp(0, 8)],
        fontVariations: [FontVariation('wght', weight.toDouble())],
        fontFeatures: [if (tabular) const FontFeature.tabularFigures()],
        letterSpacing: spacing,
        height: height,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: text.contains('\n') ? null : 1,
  )..layout();
  final s = painter.size;
  painter.dispose();
  return s;
}

final _digit = RegExp('[0-9]');

/// [text] with every digit the widest the face has: the room core keeps for
/// a figure, so a reading is one width for each count of digits and what
/// stands round it does not move as the digits change (owner, 2026-12-22).
/// `PackFace` draws a figure in it, and the check fits it to its rect.
String widestDigits(
  String text,
  MeasureText measure, {
  required String family,
  required double size,
  required int weight,
  required bool tabular,
  double spacing = 0,
}) {
  if (!text.contains(_digit)) return text;
  var widest = '0';
  var most = 0.0;
  for (var d = 0; d < 10; d++) {
    final w = measure(
      '$d',
      family: family,
      size: size,
      weight: weight,
      tabular: tabular,
      spacing: spacing,
    ).width;
    if (w > most) {
      most = w;
      widest = '$d';
    }
  }
  return text.replaceAll(_digit, widest);
}

/// Empty when the pack may be ridden with. Pure: no I/O, no provider.
/// [pictures] are the pack's assets as OpenDash decoded them.
List<PackRefusal> checkPack(
  Pack pack, {
  Map<String, PackPicture> pictures = const {},
  MeasureText measure = painterMeasure,
}) => checkPackFully(pack, pictures: pictures, measure: measure).refusals;

/// [checkPack], and the scrim each element needs over a picture.
({List<PackRefusal> refusals, Map<String, double> scrims}) checkPackFully(
  Pack pack, {
  Map<String, PackPicture> pictures = const {},
  MeasureText measure = painterMeasure,
}) {
  final c = _Check(pack, measure, pictures);
  try {
    c.run();
  } finally {
    forgetScrimSamples();
  }
  return (refusals: c.result(), scrims: c.scrims);
}

/// An element where it lands on its face, with what holds it.
class _Placed {
  _Placed(this.e, this.rect, this.whens, this.container, {required this.page});
  final PackElement e;
  final Rect rect;
  final List<PackWhen> whens;

  /// Elements are held apart only from others in the same container.
  final String container;

  /// The page it is on, of a set of pages: two pages never show at once.
  final String? page;
  bool get inPages => page != null;

  /// Read or touched: what nothing may be drawn over.
  bool get read =>
      e is PackReadout ||
      e is PackLabel ||
      e is PackGauge ||
      e is PackControl ||
      e is PackPages ||
      e is PackGlyph ||
      e is PackBlock;

  bool get solid => read;

  /// Core's mode picker: shown only while the rider has opened it from the
  /// badge, over whatever lies there, as it opens on every theme.
  bool get opened =>
      e is PackControl && (e as PackControl).name == 'modePicker';

  /// What core's layers may not lie over; a control answers for what it holds.
  bool get coreCovers =>
      !container.contains('(control ') &&
      (e is PackReadout ||
          e is PackLabel ||
          e is PackGauge ||
          e is PackControl ||
          e is PackGlyph ||
          e is PackBlock);

  /// Never on screen with [o]: each waits for a different one of a set of
  /// conditions of which one holds at a time.
  bool apartFrom(_Placed o) =>
      whens.any((a) => o.whens.any((b) => PackWhen.apart(a, b)));
  bool shows(PackScene s) => whens.every(s.shows);
}

class _Check {
  _Check(this.pack, this.measure, this.pictures);
  final Pack pack;
  final MeasureText measure;
  final Map<String, PackPicture> pictures;
  final scrims = <String, double>{};
  final _pictureChecked = <String, bool>{};
  final out = <PackRefusal>[];
  final placedByFace = <PackFace, List<_Placed>>{};
  final slotPlaced = <_Placed>[];

  /// Check against the same core-owned action placement the runtime uses.
  PackHost get host => pack.effectiveHost;

  /// Whether this reserved gallery theme is let off [w], by its id.
  bool waived(PackWaiver w) =>
      pack.galleryCopy && waiversOf(pack.id).contains(w);

  Rect get _lockFace =>
      PackCore.lockFaceFor(host.lockLayout, faceLeft: host.lockLook.faceLeft);

  void refuse(
    PackRule rule,
    String where,
    String message, {
    PackScene? scene,
    String? palette,
  }) => out.add(
    PackRefusal(rule, where, message, scene: scene, palette: palette),
  );

  /// One refusal per mistake, in the first scene it shows.
  List<PackRefusal> result() {
    final seen = <String>{};
    return capRefusals([
      for (final r in out)
        if (seen.add('${r.rule.name}|${r.where}|${r.message}|${r.palette}')) r,
    ]);
  }

  void run() {
    if (pack.systemClassic) _systemClassic();
    for (final problem in host.validate()) {
      refuse(PackRule.badValue, 'host', 'Core cannot draw this: $problem.');
    }
    if (pack.dash case PackElements(:final elements)) {
      _face(elements, PackFace.dash, PackCore.canvas, 'dash');
    }
    if (pack.charging case final charging?) {
      _face(
        charging,
        PackFace.charging,
        PackCore.chargingCanvas.size,
        'charging',
      );
    }
    if (pack.lock case final lock?) {
      _face(lock.elements, PackFace.lock, _lockFace.size, 'lock');
    }
    _lockPictures();
    if (host.stripClear && host.statusStrip == 'bottom') _underClearStrip();
    if (host.stripOnCharging && pack.charging == null) {
      refuse(
        PackRule.badValue,
        'host.strip.onCharging',
        'The strip stays along the bottom only on the pack\'s own charging face, and it has none.',
      );
    }
    _slots();
    for (final palette in pack.palettes) {
      _palette(palette);
      for (final MapEntry(key: face, value: placed) in placedByFace.entries) {
        _colours(face, placed, palette);
      }
      _colours(PackFace.dash, slotPlaced, palette, band: !host.stripClear);
      _clearStrip(palette);
      _hostTrunk(palette);
      if (pack.dash case PackBase(id: 'classic')) _classic(palette);
    }
  }

  /// A layout that omits Trunk receives core's fixed frosted key. Check its
  /// label over every dashboard wallpaper the pack supplies before accepting
  /// the pack.
  void _hostTrunk(PackPalette palette) {
    if (pack.hasDashboardTrunk || pack.dash is! PackElements) return;
    for (final (what, picture, room, _, _) in _picturesUnder(
      PackFace.dash,
      palette,
    )) {
      final strength = scrimFor(
        picture,
        PackCore.trunkKeyRect,
        room: room,
        ink: palette.colors.ink,
        foreground: palette.colors.bone,
        floor: PackCore.textContrast,
      );
      if (strength == null || strength > PackCore.trunkKeyGlassStrength) {
        refuse(
          PackRule.picture,
          'host.trunkKey',
          'Core\'s fixed Trunk key cannot stay readable over $what with a translucent glass surface. Choose a calmer crop or a layout with more room.',
          palette: palette.id,
        );
      }
    }
  }

  /// What a pack puts in the strip's slots, each in its slot: checked as a
  /// face's elements are, on every dash scene and, with the strip on the
  /// charging face, there too. Core's lamps and keys make room for them.
  void _slots() {
    final h = host;
    final scenes = [
      for (final s in PackScene.values)
        if (s.face == PackFace.dash ||
            (s.face == PackFace.charging && h.stripOnCharging))
          s,
    ];
    for (final MapEntry(key: name, value: list) in h.slots.entries) {
      final room = PackCore.stripSlots[name]!;
      final placed = _place(
        list,
        room.topLeft,
        const [],
        'host.strip.slots.$name',
        room,
      );
      slotPlaced.addAll(placed);
      for (final p in placed) {
        _text(p);
        _touch(p, slot: true);
      }
      for (final scene in scenes) {
        final shown = [
          for (final p in placed)
            if (p.shows(scene)) p,
        ];
        _overlaps(shown, scene);
        _numeralsClear(shown, scene);
        for (final p in shown) {
          if (_drawnSize(p.e) case final size? when size >= PackCore.textFloor) {
            _movingFloor(p, scene);
          }
        }
      }
    }
  }

  /// Under a clear strip only the ground lies: what core's icons are held
  /// to. A shape, a picture or art there would change it unmeasured.
  void _underClearStrip() {
    final faces = {
      'dash': pack.dash is PackElements
          ? (pack.dash as PackElements).elements
          : const <PackElement>[],
      if (host.stripOnCharging)
        'charging': pack.charging ?? const <PackElement>[],
    };
    for (final list in faces.values) {
      for (final e in list) {
        if (e is PackArt) {
          refuse(
            PackRule.underCore,
            e.path,
            'Art moves under core\'s clear strip: a clear strip needs a still ground.',
          );
        } else if ((e is PackShape || e is PackImageElement) &&
            e.rect.deflate(0.5).overlaps(PackCore.stripBand)) {
          refuse(
            PackRule.underCore,
            e.path,
            'Lies under core\'s clear strip (${PackCore.stripBand}), whose icons are held to the ground alone.',
          );
        }
      }
    }
  }

  /// Core's strip with no band of its own: its icons, words and clock are
  /// held to the grounds under it as a pack's text is.
  void _clearStrip(PackPalette p) {
    if (!host.stripClear) return;
    const at = 'host.strip.clear';
    final inks = [
      for (final MapEntry(:key, :value) in PackCore.stripInks.entries)
        ('core\'s $key', _role(p, key), value),
    ];
    for (final (name, ink, need) in inks) {
      for (final (what, ground) in _groundUnder(
        PackFace.dash,
        PackCore.stripBand,
        p,
      )) {
        final got = contrast(ink, ground);
        if (got + 1e-9 < need) {
          refuse(
            PackRule.contrast,
            at,
            '$name in the strip on $what: ${got.toStringAsFixed(2)}:1, needs ${need.toStringAsFixed(1)}:1.',
            palette: p.id,
          );
        }
      }
    }
    _overPictures(
      at,
      PackCore.stripBand,
      inks,
      _picturesUnder(PackFace.dash, p),
      p,
      parked: true,
      riding: true,
    );
  }

  List<_Placed> _place(
    List<PackElement> list,
    Offset at,
    List<PackWhen> whens,
    String container,
    Rect room, {
    String? page,
  }) {
    final placed = <_Placed>[];
    for (final e in list) {
      final rect = e.rect.shift(at);
      if (!room.inflate(0.5).contains(rect.topLeft) ||
          !room.inflate(0.5).contains(rect.bottomRight)) {
        refuse(
          PackRule.offCanvas,
          e.path,
          'Reaches past ${container.isEmpty ? 'the face' : 'what holds it'}: $rect is not inside $room.',
        );
      }
      final w = [...whens, ...e.whens];
      placed.add(_Placed(e, rect, w, container, page: page));
      switch (e) {
        case PackControl():
          for (final (key, inner) in [
            ('child', e.child),
            ('childOpen', e.childOpen),
            ('figure', e.figure),
            ('reset', e.reset),
          ]) {
            placed.addAll(
              _place(
                inner,
                rect.topLeft,
                w,
                '${e.path}.$key',
                rect,
                page: page,
              ),
            );
          }
        case PackGroup():
          // Held apart from everything else on the face, as if each stood there itself.
          placed.addAll(
            _place(e.children, rect.topLeft, w, container, rect, page: page),
          );
        case PackPages():
          // Core draws the dots in a row of touch cells at the foot.
          final pageRoom = Rect.fromLTRB(
            rect.left,
            rect.top,
            rect.right,
            rect.bottom - PackCore.touchMin,
          );
          for (final (i, page) in e.pages.indexed) {
            placed.addAll(
              _place(
                page,
                rect.topLeft,
                w,
                '${e.path}[$i]',
                pageRoom,
                page: '${e.path}[$i]',
              ),
            );
          }
        default:
      }
    }
    return placed;
  }

  void _face(
    List<PackElement> elements,
    PackFace face,
    Size room,
    String name,
  ) {
    final placed = _place(
      elements,
      Offset.zero,
      const [],
      '',
      Offset.zero & room,
    );
    placedByFace[face] = placed;
    final arts = [
      for (final (i, e) in elements.indexed)
        if (e is PackArt) (i, e),
    ];
    for (final (_, extra) in arts.skip(1)) {
      refuse(PackRule.cap, extra.path, 'At most one art on a face.');
    }
    for (final (i, art) in arts.take(1)) {
      if (i != 0) {
        refuse(
          PackRule.cap,
          art.path,
          'Art lies under everything: it is the first element of its face.',
        );
      }
      if ((art.rect.left).abs() > 0.5 ||
          (art.rect.top).abs() > 0.5 ||
          (art.rect.width - room.width).abs() > 0.5 ||
          (art.rect.height - room.height).abs() > 0.5) {
        refuse(PackRule.cap, art.path, 'Art fills its whole face.');
      }
    }
    for (final p in placed) {
      _text(p);
      _touch(p);
      if (p.e case final PackBlock b) {
        final floor = PackBlock.floors[b.name]!;
        if (p.rect.width + 0.5 < floor.width ||
            p.rect.height + 0.5 < floor.height) {
          refuse(
            PackRule.textFit,
            b.path,
            'Core draws ${b.name} in at least ${floor.width.toInt()}x${floor.height.toInt()}; the rect is ${p.rect.width.floor()}x${p.rect.height.floor()}.',
          );
        }
      }
    }
    if (face == PackFace.dash) _aside(placed);
    final scenes = _scenes(face);
    _drawnOver(placed, scenes);
    for (final scene in scenes) {
      final present = [
        for (final p in placed)
          if (p.shows(scene)) p,
      ];
      final shown = [
        for (final p in present)
          if (!_faded(p, scene)) p,
      ];
      _underCore(shown, scene);
      _overlaps(shown, scene);
      _numeralsClear(shown, scene);
      for (final p in shown) {
        if (_drawnSize(p.e) case final size? when size >= PackCore.textFloor) {
          _movingFloor(p, scene);
        }
      }
      if (face == PackFace.dash && !pack.systemClassic) {
        _mustHaves(present, scene, name);
      }
    }
    if (face == PackFace.dash) {
      final reach = PackCore.alertReach(
        stripAtBottom: host.statusStrip == 'bottom',
      );
      for (final p in placed) {
        if (!waived(PackWaiver.mustHaveInBannerReach) &&
            _isMustHave(p) &&
            p.rect.deflate(0.5).overlaps(reach)) {
          refuse(
            PackRule.mustHave,
            p.e.path,
            'Lies where core\'s banner and call bar reach ($reach), which fades it: a must-have stays in view.',
          );
        }
      }
    }
  }

  void _systemClassic() {
    if (pack.id != 'classic' || pack.name != 'Classic') {
      refuse(PackRule.badValue, 'pack', 'The system theme is named Classic.');
    }
    if (pack.dash is! PackElements) {
      refuse(
        PackRule.badValue,
        'dash',
        'Classic draws its own bundled layout.',
      );
      return;
    }
    final elements = (pack.dash as PackElements).elements;
    final parts = elements.whereType<PackClassic>().toList();
    final names = parts.map((e) => e.name).toSet();
    if (elements.length != PackClassic.names.length ||
        parts.length != PackClassic.names.length ||
        names.length != PackClassic.names.length ||
        !names.containsAll(PackClassic.names)) {
      refuse(
        PackRule.mustHave,
        'dash.elements',
        'Classic needs one of each core part: ${PackClassic.names.join(', ')}.',
      );
    }
    if (pack.assets.isNotEmpty || !pack.ownPicture) {
      refuse(
        PackRule.badValue,
        'pack',
        'Classic has no pack artwork and keeps its rider picture option.',
      );
    }
  }

  static List<PackScene> _scenes(PackFace face) => [
    for (final s in PackScene.values)
      if (s.face == face) s,
  ];

  /// Whether the two are ever on screen at once.
  static bool _together(_Placed a, _Placed b, List<PackScene> scenes) =>
      !(a.page != null && b.page != null && a.page != b.page) &&
      !_otherModes(a, b) &&
      !a.apartFrom(b) &&
      scenes.any((s) => a.shows(s) && b.shows(s));

  /// The page of a pack's pages named `battery`, as `<pages path>[i]`.
  String? _batteryPage(List<_Placed> placed) {
    for (final p in placed) {
      if (p.e case final PackPages pages) {
        final i = pages.names.indexOf('battery');
        if (i >= 0) return '${pages.path}[$i]';
      }
    }
    return null;
  }

  static bool _battery(_Placed p) =>
      p.e is PackReadout &&
      const {
        'battery.soc',
        'battery.value',
      }.contains((p.e as PackReadout).bind);

  /// The battery aside stands in for a page named `battery` that shows the
  /// battery: without one it would never show, or never go.
  void _aside(List<_Placed> placed) {
    final page = _batteryPage(placed);
    final onPage =
        page != null && placed.any((p) => p.page == page && _battery(p));
    for (final p in placed) {
      if (p.e.whens.any(
            (w) => w.kind == 'batteryAside' || w.kind == 'batteryAsideOff',
          ) &&
          !onPage) {
        refuse(
          PackRule.badValue,
          p.e.path,
          'The battery aside shows while the pages are off the one named "battery": the pack needs pages with that page, and the battery on it.',
        );
      }
    }
  }

  /// Elements are drawn in the order given, so a shape or a picture listed
  /// after a readout, a gauge or a control it reaches would lie over it.
  void _drawnOver(List<_Placed> placed, List<PackScene> scenes) {
    for (final (j, d) in placed.indexed) {
      if (d.e is! PackShape && d.e is! PackImageElement) continue;
      for (final s in placed.take(j)) {
        // The open mode picker lies over what is listed before it, never under what comes after.
        if (!s.read || d.container.startsWith(s.e.path)) continue;
        if (!d.rect.deflate(0.5).overlaps(s.rect.deflate(0.5)) ||
            !_together(s, d, scenes)) {
          continue;
        }
        if (_inHole(s, d) || _frames(d, s.rect)) continue;
        refuse(
          PackRule.overlap,
          d.e.path,
          'Is drawn over ${s.e.path}: list what decorates before what it lies under.',
        );
      }
    }
  }

  /// An outline with [r] wholly inside it.
  static bool _frames(_Placed d, Rect r) {
    final e = d.e;
    if (e is! PackShape ||
        e.fill != null ||
        !const {'rect', 'rrect', 'circle'}.contains(e.shape)) {
      return false;
    }
    final inside = d.rect.deflate(e.strokeWidth);
    return e.shape == 'circle'
        ? _inEllipse(inside, r)
        : inside.contains(r.topLeft) && inside.contains(r.bottomRight);
  }

  static bool _inEllipse(Rect ellipse, Rect r) {
    if (ellipse.width <= 0 || ellipse.height <= 0) return false;
    bool inside(Offset o) {
      final x = (o.dx - ellipse.center.dx) / (ellipse.width / 2),
          y = (o.dy - ellipse.center.dy) / (ellipse.height / 2);
      return x * x + y * y <= 1;
    }

    return inside(r.topLeft) &&
        inside(r.topRight) &&
        inside(r.bottomLeft) &&
        inside(r.bottomRight);
  }

  /// Whether [below]'s fill is all that shows under [r]: a shape covers
  /// what it fills, not its rect.
  static bool _fills(_Placed below, Rect r) {
    final e = below.e;
    final overlap = below.rect.intersect(r);
    final most =
        overlap.width > 0 &&
        overlap.height > 0 &&
        overlap.width * overlap.height >= 0.95 * r.width * r.height &&
        below.rect.contains(r.center);
    return switch (e) {
      PackControl() => most,
      PackShape(solid: false) => false,
      PackShape(shape: 'rect') => most,
      // A corner's arc cuts in about three tenths of its radius.
      PackShape(shape: 'rrect', :final radius) =>
        most &&
            below.rect.deflate(radius * 0.3).inflate(0.5).contains(r.topLeft) &&
            below.rect
                .deflate(radius * 0.3)
                .inflate(0.5)
                .contains(r.bottomRight),
      PackShape(shape: 'circle') => _inEllipse(below.rect, r),
      PackShape(shape: 'poly', :final points, :final radius) => _inPoly([
        for (final o in points) o + below.rect.topLeft,
      ], r.inflate(radius * 0.3)),
      _ => false,
    };
  }

  /// Whether [r] lies wholly inside the polygon: its corners do, and no
  /// edge of the polygon crosses it (so no notch reaches in).
  static bool _inPoly(List<Offset> poly, Rect r) {
    if (poly.length < 3) return false;
    bool inside(Offset o) {
      var odd = false;
      for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
        final a = poly[i], b = poly[j];
        if ((a.dy > o.dy) != (b.dy > o.dy) &&
            o.dx < (b.dx - a.dx) * (o.dy - a.dy) / (b.dy - a.dy) + a.dx) {
          odd = !odd;
        }
      }
      return odd;
    }

    if (![r.topLeft, r.topRight, r.bottomLeft, r.bottomRight].every(inside)) {
      return false;
    }
    bool crosses(Offset a, Offset b, Offset c, Offset d) {
      double side(Offset p, Offset q, Offset x) =>
          (q.dx - p.dx) * (x.dy - p.dy) - (q.dy - p.dy) * (x.dx - p.dx);
      return side(a, b, c) * side(a, b, d) < 0 &&
          side(c, d, a) * side(c, d, b) < 0;
    }

    final edges = [
      (r.topLeft, r.topRight),
      (r.topRight, r.bottomRight),
      (r.bottomRight, r.bottomLeft),
      (r.bottomLeft, r.topLeft),
    ];
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      if (r.deflate(0.01).contains(a)) return false;
      for (final (c, d) in edges) {
        if (crosses(a, b, c, d)) return false;
      }
    }
    return true;
  }

  /// Whether [r] reaches the band a path gauge's line is drawn in: within
  /// half its thickness (and its round caps) of a segment.
  static bool _onPath(PackGauge g, Offset at, Rect r) {
    final pts = [for (final p in g.points) p + at];
    final reach = r.inflate(g.thickness / 2);
    for (var i = 0; i + 1 < pts.length; i++) {
      final a = pts[i], b = pts[i + 1];
      // Walk the segment finely: its stroke is in reach wherever a point is.
      final steps = ((b - a).distance / 2).ceil().clamp(1, 4000);
      for (var k = 0; k <= steps; k++) {
        if (reach.contains(Offset.lerp(a, b, k / steps)!)) return true;
      }
    }
    return false;
  }

  /// Whether two polygons share any area: a corner of one inside the
  /// other, or edges that cross.
  static bool _polysMeet(List<Offset> a, List<Offset> b) {
    bool inside(List<Offset> poly, Offset o) {
      var odd = false;
      for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
        final p = poly[i], q = poly[j];
        if ((p.dy > o.dy) != (q.dy > o.dy) &&
            o.dx < (q.dx - p.dx) * (o.dy - p.dy) / (q.dy - p.dy) + p.dx) {
          odd = !odd;
        }
      }
      return odd;
    }

    if (a.length < 3 || b.length < 3) return false;
    if (a.any((o) => inside(b, o)) || b.any((o) => inside(a, o))) return true;
    double side(Offset p, Offset q, Offset x) =>
        (q.dx - p.dx) * (x.dy - p.dy) - (q.dy - p.dy) * (x.dx - p.dx);
    for (var i = 0; i < a.length; i++) {
      final p = a[i], q = a[(i + 1) % a.length];
      for (var j = 0; j < b.length; j++) {
        final c = b[j], d = b[(j + 1) % b.length];
        if (side(p, q, c) * side(p, q, d) < 0 &&
            side(c, d, p) * side(c, d, q) < 0) {
          return true;
        }
      }
    }
    return false;
  }

  /// Whether [r] reaches a band: the shape between its two edges.
  static bool _onBand(PackGauge g, Offset at, Rect r) {
    final poly = [
      for (final p in [...g.points, ...g.inner.reversed]) p + at,
    ];
    if (poly.length < 3) return false;
    bool inside(Offset o) {
      var odd = false;
      for (var i = 0, j = poly.length - 1; i < poly.length; j = i++) {
        final a = poly[i], b = poly[j];
        if ((a.dy > o.dy) != (b.dy > o.dy) &&
            o.dx < (b.dx - a.dx) * (o.dy - a.dy) / (b.dy - a.dy) + a.dx) {
          odd = !odd;
        }
      }
      return odd;
    }

    if ([
      r.topLeft,
      r.topRight,
      r.bottomLeft,
      r.bottomRight,
      r.center,
    ].any(inside)) {
      return true;
    }
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i], b = poly[(i + 1) % poly.length];
      final steps = ((b - a).distance / 2).ceil().clamp(1, 4000);
      for (var k = 0; k <= steps; k++) {
        if (r.contains(Offset.lerp(a, b, k / steps)!)) return true;
      }
    }
    return false;
  }

  /// While a banner or the call bar is up, what lies in its reach is faded out.
  bool _faded(_Placed p, PackScene s) =>
      (s.alert || s.call) &&
      p.rect
          .deflate(0.5)
          .overlaps(
            PackCore.alertReach(stripAtBottom: host.statusStrip == 'bottom'),
          );

  void _underCore(List<_Placed> shown, PackScene scene) {
    final layers = scene.face == PackFace.lock
        ? const <CoreLayer>[]
        : PackCore.standing(
            stripAtBottom: host.statusStrip == 'bottom',
            telltales: host.telltales,
            quickControls: host.quickControls,
            nav: host.nav,
            appsEntry: host.appsEntry,
            scene: scene,
            stripOnCharging: host.stripOnCharging,
            reserveTrunkKey:
                !pack.hasDashboardTrunk &&
                (!pack.hasNavIdleDashboardTrunk || scene.nav),
          );
    for (final p in shown) {
      if (!p.coreCovers) continue;
      for (final l in layers) {
        if (l.name == 'apps handle' && waived(PackWaiver.keysToTheAppsHandle)) {
          continue;
        }
        if (p.rect.deflate(1.5).overlaps(l.rect)) {
          refuse(
            PackRule.underCore,
            p.e.path,
            'Lies under core\'s ${l.name} (${l.rect}).',
            scene: scene,
          );
        }
        if (_numeralBoxes(p).any((b) => b.overlaps(l.rect))) {
          refuse(
            PackRule.underCore,
            p.e.path,
            'Its numerals lie under core\'s ${l.name} (${l.rect}).',
            scene: scene,
          );
        }
      }
    }
  }

  /// The full scales core may give a band's binding: a speed dial runs to
  /// the scooter's top speed rounded up to 20, at least 80 km/h, in the
  /// rider's unit (`speedDialMax`); the levels to 100.
  static const _dialScales = [60, 80, 100, 120, 140];

  /// Where a band's numerals are drawn: core sets them outside its outer
  /// edge, beyond its rect (Cockpit 4's 40 lay under its Apps key,
  /// 2026-12-13), at each scale the scooter may give it.
  List<Rect> _numeralBoxes(_Placed p) {
    final g = p.e;
    if (g is! PackGauge || g.kind != 'band' || g.points.length < 2 || g.inner.length != g.points.length) return const [];
    final t = g.ticks;
    if (t == null || !t.numerals) return const [];
    final at = p.rect.topLeft;
    final out = [for (final o in g.points) o + at], inner = [for (final i in g.inner) i + at];
    Offset along(List<Offset> line, double f) {
      final lengths = [for (var i = 0; i + 1 < line.length; i++) (line[i + 1] - line[i]).distance];
      var left = f.clamp(0.0, 1.0) * lengths.fold(0.0, (a, b) => a + b);
      for (var i = 0; i < lengths.length; i++) {
        if (left <= lengths[i] || i == lengths.length - 1) {
          return Offset.lerp(line[i], line[i + 1], lengths[i] == 0 ? 0 : (left / lengths[i]).clamp(0.0, 1.0))!;
        }
        left -= lengths[i];
      }
      return line.last;
    }

    final boxes = <Rect>[];
    for (final max in g.bind == 'hero.dial' ? _dialScales : const [100]) {
      final marks = <(double, int)>[];
      if (t.step case final step?) {
        for (var n = 0, i = 0; n <= max; n += step, i++) {
          if (i % t.every == 0) marks.add((n / max, n));
        }
      } else {
        final steps = t.count * (t.minor + 1);
        for (var i = 0; i <= steps; i += t.minor + 1) {
          marks.add((i / steps, (max * i / steps).round()));
        }
      }
      for (final (f, n) in marks) {
        final o = along(out, f), i = along(inner, f);
        final s = measure('$n', family: t.family, size: t.size, weight: t.weight, tabular: false);
        final x = i.dx > o.dx ? o.dx - t.inset - s.width : o.dx + t.inset;
        boxes.add(Rect.fromLTWH(x, o.dy - s.height / 2, s.width, s.height).deflate(0.5));
      }
    }
    return boxes;
  }

  void _numeralsClear(List<_Placed> shown, PackScene scene) {
    for (final g in shown) {
      final boxes = _numeralBoxes(g);
      if (boxes.isEmpty) continue;
      for (final o in shown) {
        if (identical(o, g) || !o.solid || o.container != g.container || o.opened) continue;
        if (_otherModes(g, o) || g.apartFrom(o)) continue;
        if (boxes.any((b) => b.overlaps(o.rect.deflate(0.5)))) {
          refuse(
            PackRule.overlap,
            g.e.path,
            'Its numerals lie under ${o.e.path}.',
            scene: scene,
          );
        }
      }
    }
  }

  void _overlaps(List<_Placed> shown, PackScene scene) {
    final solid = [
      for (final p in shown)
        if (p.solid) p,
    ];
    for (var i = 0; i < solid.length; i++) {
      for (var j = i + 1; j < solid.length; j++) {
        final a = solid[i], b = solid[j];
        if (a.container != b.container || a.opened || b.opened) continue;
        if (_otherModes(a, b) || a.apartFrom(b)) continue;
        if (_inHole(a, b) || _inHole(b, a)) continue;
        if (a.rect.deflate(0.5).overlaps(b.rect.deflate(0.5))) {
          refuse(
            PackRule.overlap,
            b.e.path,
            'Lies over ${a.e.path}.',
            scene: scene,
          );
        }
      }
    }
  }

  static bool _otherModes(_Placed a, _Placed b) {
    final ma = {
          for (final w in a.whens)
            if (w.mode != null) w.mode,
        },
        mb = {
          for (final w in b.whens)
            if (w.mode != null) w.mode,
        };
    return ma.isNotEmpty && mb.isNotEmpty && ma.intersection(mb).isEmpty;
  }

  /// A readout inside a dial's opening is not on its ring; one beside a
  /// path gauge's line is not on the line.
  static bool _inHole(_Placed ring, _Placed other) {
    final g = ring.e;
    if (g is PackGauge && g.kind == 'path') {
      return !_onPath(g, ring.rect.topLeft, other.rect);
    }
    if (g is PackGauge && g.kind == 'band') {
      return !_onBand(g, ring.rect.topLeft, other.rect);
    }
    if (g is! PackGauge || g.kind != 'arc') return false;
    final hole = ring.rect.deflate(g.thickness);
    return hole.contains(other.rect.topLeft) &&
        hole.contains(other.rect.bottomRight);
  }

  void _text(_Placed p) {
    final e = p.e;
    if (e is PackControl &&
        (e.style['labelSize'] as double? ?? PackCore.textFloor) <
            PackCore.textFloor) {
      final s = e.style['labelSize']! as double;
      refuse(
        PackRule.textFloor,
        e.path,
        'A label of ${s.toStringAsFixed(0)} px; text is at least ${PackCore.textFloor.toStringAsFixed(0)}.',
      );
    }
    if (e case PackGauge(:final ticks?)
        when ticks.numerals && ticks.size < PackCore.textFloor) {
      refuse(
        PackRule.textFloor,
        e.path,
        'Numerals of ${ticks.size.toStringAsFixed(0)} px; text is at least ${PackCore.textFloor.toStringAsFixed(0)} anywhere.',
      );
    }
    final (
      String text,
      String family,
      double size,
      int weight,
      bool tabular,
      bool free,
      double spacing,
      double? height,
      List<PackSuffix> suffix,
      int lines,
    )?
    d = switch (e) {
      PackReadout(
        :final bind,
        :final family,
        :final size,
        :final weight,
        :final tabular,
        :final spacing,
        :final lineHeight,
        :final suffix,
        :final lines,
      ) =>
        (
          (packBindings[bind]!.widest ?? 'Ag').toUpperCase(),
          family,
          size,
          weight,
          tabular,
          packBindings[bind]!.widest == null,
          spacing,
          lineHeight,
          suffix,
          lines,
        ),
      PackLabel(
        :final text,
        :final family,
        :final size,
        :final weight,
        :final spacing,
        :final lineHeight,
        :final suffix,
      ) =>
        (
          text,
          family,
          size,
          weight,
          false,
          false,
          spacing,
          lineHeight,
          suffix,
          1,
        ),
      _ => null,
    };
    if (d == null) return;
    final (
      text,
      family,
      size,
      weight,
      tabular,
      free,
      spacing,
      height,
      suffix,
      lines,
    ) = d;
    if (size < PackCore.textFloor ||
        suffix.any((x) => x.size < PackCore.textFloor)) {
      final least = [size, for (final x in suffix) x.size].reduce(math.min);
      refuse(
        PackRule.textFloor,
        e.path,
        'Text of ${least.toStringAsFixed(0)} px; text is at least ${PackCore.textFloor.toStringAsFixed(0)} anywhere.',
      );
      return;
    }
    // A figure keeps the room of its widest digits, whatever it reads.
    String room(String text, double size, int weight, double spacing) =>
        widestDigits(
          text,
          measure,
          family: family,
          size: size,
          weight: weight,
          tabular: tabular,
          spacing: spacing,
        );
    final bound = e is PackReadout && !free;
    var s = measure(
      bound ? room(text, size, weight, spacing) : text,
      family: family,
      size: size,
      weight: weight,
      tabular: tabular,
      spacing: spacing,
      height: height,
    );
    if (lines > 1) s = Size(s.width, s.height * lines);
    for (final suffix in suffix) {
      final u = measure(
        suffix.bind != null && packBindings[suffix.bind]!.widest != null
            ? room(suffix.widest, suffix.size, suffix.weight, suffix.spacing)
            : suffix.widest,
        family: family,
        size: suffix.size,
        weight: suffix.weight,
        tabular: tabular,
        spacing: suffix.spacing,
        height: height,
      );
      s = Size(s.width + suffix.gap + u.width, math.max(s.height, u.height));
    }
    final shrinks = waived(PackWaiver.shrinksToFit);
    final fits = e is PackReadout && packBindings[e.bind]!.shrinks;
    if (fits && !free && !shrinks && s.width > p.rect.width + 0.5 && s.height <= p.rect.height + 0.5) {
      final drawn = size * p.rect.width / s.width;
      if (drawn < PackCore.textFloor) {
        refuse(
          PackRule.textFit,
          e.path,
          '"${text.replaceAll('\n', ' / ')}" fits the ${p.rect.width.floor()} px rect only at ${drawn.toStringAsFixed(1)} px; text is at least ${PackCore.textFloor.toStringAsFixed(0)} anywhere.',
        );
      }
      return;
    }
    if (s.height > p.rect.height + 0.5 ||
        (!free && !shrinks && s.width > p.rect.width + 0.5)) {
      refuse(
        PackRule.textFit,
        e.path,
        '"${text.replaceAll('\n', ' / ')}${[for (final x in suffix) ' ${x.widest}'].join()}" at ${size.toStringAsFixed(0)} px takes ${s.width.ceil()}x${s.height.ceil()}; the rect is ${p.rect.width.floor()}x${p.rect.height.floor()}.',
      );
    }
  }

  static double? _drawnSize(PackElement e) => switch (e) {
    PackReadout(:final size) || PackLabel(:final size) => size,
    _ => null,
  };

  void _movingFloor(_Placed p, PackScene scene) {
    if (!scene.moving) return;
    final e = p.e;
    final (double size, bool figure)? d = switch (e) {
      PackReadout(:final bind, :final size) => (
        size,
        packBindings[bind]!.figure,
      ),
      PackLabel(:final size) => (size, false),
      _ => null,
    };
    if (d == null) return;
    final floor = d.$2 ? PackCore.ridingValue : PackCore.ridingLabel;
    if (d.$1 < floor) {
      refuse(
        PackRule.textFloor,
        e.path,
        'Shown on the move at ${d.$1.toStringAsFixed(0)} px; a ${d.$2 ? 'figure' : 'word'} there is at least ${floor.toStringAsFixed(0)}.',
        scene: scene,
      );
    }
  }

  void _touch(_Placed p, {bool slot = false}) {
    final e = p.e;
    if (e is! PackControl) return;
    final floor = slot ? PackCore.slotTouch : PackCore.controlFloors[e.name]!;
    void hold(Rect r, String what) {
      if (r.width + 0.5 < floor.width || r.height + 0.5 < floor.height) {
        refuse(
          PackRule.touchFloor,
          e.path,
          '$what is ${r.width.floor()}x${r.height.floor()}; a ${e.name} takes a touch in at least ${floor.width.toStringAsFixed(0)}x${floor.height.toStringAsFixed(0)}.',
        );
      }
    }

    if (e.name == 'modePicker' && waived(PackWaiver.pickerRoom)) return;
    hold(p.rect, 'The control');
    if (e.name == 'trip' && e.style['flow'] != null) {
      // Core lays the figure and the mark in a row, each in its own floor.
      if (p.rect.width + 0.5 < 2 * floor.width) {
        refuse(
          PackRule.touchFloor,
          e.path,
          'A trip in a row needs ${(2 * floor.width).toStringAsFixed(0)} px for its figure and its reset mark; it has ${p.rect.width.floor()}.',
        );
      }
    } else if (e.name == 'trip') {
      for (final (part, list) in [
        ('The figure', e.figure),
        ('The reset', e.reset),
      ]) {
        if (list.isEmpty) continue;
        hold(
          list.map((x) => x.rect).reduce((a, b) => a.expandToInclude(b)),
          part,
        );
      }
    }
  }

  static bool _isMustHave(_Placed p) => switch (p.e) {
    PackReadout(:final bind) =>
      const {
            'hero.text',
            'hero.unit',
            'hero.caption',
            'mode.label',
            'battery.soc',
            'battery.value',
          }.contains(bind) &&
          !p.inPages,
    PackControl(:final name) => name == 'modeBadge',
    _ => false,
  };

  void _mustHaves(List<_Placed> shown, PackScene scene, String face) {
    // One shown in a single mode is missing in the others.
    final top = [
      for (final p in shown)
        if (!p.inPages && p.whens.every((w) => w.mode == null)) p,
    ];
    bool has(String bind, {double min = 0}) => top.any(
      (p) =>
          p.e is PackReadout &&
          (p.e as PackReadout).bind == bind &&
          (p.e as PackReadout).size >= min,
    );
    // The battery aside is there whenever the page named `battery` is not.
    final always = [
      for (final p in top)
        if (!p.whens.any((w) => w.kind == 'batteryAside')) p,
    ];
    final page = _batteryPage(shown);
    final onPage =
        page != null && shown.any((p) => p.page == page && _battery(p));
    final battery =
        always.any(_battery) ||
        (onPage && (top.any(_battery) || waived(PackWaiver.batteryOnItsPage)));
    final missing = [
      if (!has('hero.text', min: PackCore.ridingValue))
        'the speed (hero.text, at ${PackCore.ridingValue.toStringAsFixed(0)} px or more)',
      if (!has('hero.unit') &&
          !(waived(PackWaiver.stateWordForUnit) && has('hero.caption')))
        'its unit (hero.unit)',
      if (!has('mode.label') &&
          !top.any(
            (p) =>
                p.e is PackControl && (p.e as PackControl).name == 'modeBadge',
          ))
        'the mode (mode.label or a modeBadge)',
      if (!battery) 'the battery (battery.soc)',
    ];
    if (missing.isNotEmpty) {
      refuse(
        PackRule.mustHave,
        face,
        'Not shown here in every mode, outside pages: ${missing.join(', ')}.',
        scene: scene,
      );
    }
  }

  void _palette(PackPalette p) {
    final at = 'palettes[${p.id}]';
    for (final g in modeGaps(p.colors)) {
      refuse(
        PackRule.palette,
        at,
        'Two colours a rider could take for each other (${g.replaceAll('~', ' and ')}): $g.',
        palette: p.id,
      );
    }
    for (final g in [
      ...readabilityGaps(p.colors),
      ...hueGaps(p.colors),
      ...extrasGaps(p.colors),
    ]) {
      refuse(PackRule.palette, at, g, palette: p.id);
    }
  }

  Color _role(PackPalette p, String name) =>
      p.colors.role(name) ?? p.colors.bone;

  /// Drawn in the accent the dash wears now. `brand` in a palette without
  /// one is that too, as `PaletteRole.brand` falls back.
  static bool _live(String c, PackPalette p) =>
      c == 'accent' || c == 'mode' || (c == 'brand' && p.colors.brand == null);

  /// A fill as the grounds it can be: one colour, or each accent by name.
  List<(String, Color, String?)> _fillGrounds(
    String what,
    String fill,
    PackPalette p,
  ) => _live(fill, p)
      ? [
          for (final a in p.colors.accents.entries)
            ('$what in ${a.key}', a.value, a.key),
        ]
      : fill == 'charge'
      ? [
          ('$what while charging', p.colors.charging, null),
          ('$what when full', p.colors.eco, null),
        ]
      : [(what, _role(p, fill), null)];

  /// Where the face's ground lies, in the face's own coordinates: a lock
  /// face is a part of the screen its background fills.
  Rect _room(PackFace face) {
    final lock = _lockFace;
    return face == PackFace.lock
        ? Rect.fromLTWH(
            -lock.left,
            -lock.top,
            PackCore.canvas.width,
            PackCore.canvas.height,
          )
        : Offset.zero & PackCore.canvas;
  }

  static const _accentRoles = {
    'eco',
    'normal',
    'sport',
    'hyper',
    'diy',
    'charging',
    'parked',
  };

  /// Every colour [e] can be drawn in, and the contrast each needs.
  List<(String, Color, double)> _inks(PackElement e, PackPalette p) {
    List<(String, Color)> named(String c) => _live(c, p) || c == 'accent'
        ? [for (final a in p.colors.accents.entries) (a.key, a.value)]
        : c == 'charge'
        ? [('charging', p.colors.charging), ('eco', p.colors.eco)]
        : c == packRedline
        ? [('critical', p.colors.critical)]
        : [(c, _role(p, c))];
    double floor(String c, double size) =>
        (_live(c, p) ||
                c == 'accent' ||
                c == 'charge' ||
                _accentRoles.contains(c)) &&
            size >= 24
        ? PackCore.gaugeContrast
        : PackCore.textContrast;
    const states = ['ash', 'warning', 'critical'];
    List<(String, Color, double)> text(
      String color,
      double size,
      String? bind,
    ) => [
      for (final (n, c) in named(color)) (n, c, floor(color, size)),
      if (bind != null && packBindings[bind]!.stateColoured)
        for (final s in states) (s, _role(p, s), PackCore.textContrast),
      if (bind != null)
        for (final r in packBindings[bind]!.roles)
          for (final (n, c) in named(r)) (n, c, floor(r, size)),
    ];
    List<(String, Color, double)> suffix(List<PackSuffix> all) => [
      for (final s in all) ...text(s.color, s.size, s.bind),
    ];
    return switch (e) {
      PackReadout(
        :final color,
        :final size,
        :final bind,
        suffix: final sfx,
        :final colorParked,
      ) =>
        [
          ...text(color, size, bind),
          if (colorParked != null) ...text(colorParked, size, null),
          ...suffix(sfx),
        ],
      PackLabel(:final color, :final size, suffix: final sfx) => [
        ...text(color, size, null),
        ...suffix(sfx),
      ],
      // A band with a bar across at its value is read by that bar: its fill
      // may fade into a glow of its own colour.
      PackGauge(
        kind: 'band',
        head: final String head,
        :final rail,
        :final ticks,
      ) =>
        [
          for (final f in {head, ?rail})
            for (final (n, c) in named(f)) (n, c, PackCore.gaugeContrast),
          if (ticks != null) ...[
            for (final (n, c) in named(ticks.color))
              (n, c, PackCore.gaugeContrast),
            if (ticks.numerals) ...text(ticks.numeralColor, ticks.size, null),
          ],
        ],
      PackGauge(
        :final fill,
        :final fillByLevel,
        :final zones,
        :final regenFill,
        :final ticks,
        :final rail,
      ) =>
        [
          for (final f in {
            fill,
            for (final z in zones) z.fill,
            ?regenFill,
            ?rail,
          })
            for (final (n, c) in named(f)) (n, c, PackCore.gaugeContrast),
          if (fillByLevel)
            for (final s in const ['warning', 'critical', 'ash', 'charging'])
              (s, _role(p, s), PackCore.gaugeContrast),
          if (ticks != null) ...[
            for (final (n, c) in named(ticks.color))
              (n, c, PackCore.gaugeContrast),
            if (ticks.numerals) ...text(ticks.numeralColor, ticks.size, null),
          ],
        ],
      PackGlyph(:final color, :final follows) => [
        for (final (n, c) in named(color)) (n, c, PackCore.gaugeContrast),
        if (follows != null && packBindings[follows]!.stateColoured)
          for (final s in states) (s, _role(p, s), PackCore.gaugeContrast),
      ],
      // Core draws a list in bone, ash and the charging colour, its marks in
      // the pack's accent and each mode's own.
      PackBlock(:final accent) => [
        for (final s in const ['bone', 'ash'])
          (s, _role(p, s), PackCore.textContrast),
        ('charging', p.colors.charging, PackCore.gaugeContrast),
        for (final (n, c) in named(accent)) (n, c, PackCore.gaugeContrast),
        for (final a in p.colors.accents.entries)
          (a.key, a.value, PackCore.gaugeContrast),
      ],
      PackControl(:final style) when style['foreground'] is String => [
        for (final (n, c) in named(style['foreground']! as String))
          (n, c, PackCore.textContrast),
      ],
      _ => const [],
    };
  }

  /// The colours of the face's ground under [r], by what laid them.
  List<(String, Color)> _groundUnder(PackFace face, Rect r, PackPalette p) {
    final room = _room(face);
    final grounds = _groundsOf(face, p);
    if (grounds.isEmpty) return [('the ground (ink)', p.colors.ink)];
    return [
      for (final bg in grounds)
        ...switch (p.light ? bg.light : bg.dark) {
          PackSolid(:final color) => [('the ground ($color)', _role(p, color))],
          PackGradient g => [
            for (final c in _gradientUnder(g, r, room, p)) ('the gradient', c),
          ],
          // Pictures are measured by the picture check.
          PackImage() => const <(String, Color)>[],
        },
    ];
  }

  List<Color> _gradientUnder(PackGradient g, Rect r, Rect room, PackPalette p) {
    Offset at(String name) {
      final (x, y) = switch (name) {
        'topLeft' => (-1.0, -1.0),
        'topCenter' => (0.0, -1.0),
        'topRight' => (1.0, -1.0),
        'centerLeft' => (-1.0, 0.0),
        'center' => (0.0, 0.0),
        'centerRight' => (1.0, 0.0),
        'bottomLeft' => (-1.0, 1.0),
        'bottomCenter' => (0.0, 1.0),
        _ => (1.0, 1.0),
      };
      return room.center + Offset(x * room.width / 2, y * room.height / 2);
    }

    final b = at(g.begin), e = at(g.end);
    final axis = e - b;
    final len2 = axis.dx * axis.dx + axis.dy * axis.dy;
    double t(Offset o) => len2 == 0
        ? 0
        : (((o - b).dx * axis.dx + (o - b).dy * axis.dy) / len2).clamp(
            0.0,
            1.0,
          );
    final ts = [t(r.topLeft), t(r.topRight), t(r.bottomLeft), t(r.bottomRight)];
    final lo = ts.reduce((a, b) => a < b ? a : b),
        hi = ts.reduce((a, b) => a > b ? a : b);
    final colors = [for (final c in g.colors) _role(p, c)];
    final stops =
        g.stops ??
        [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)];
    Color colourAt(double x) {
      if (x <= stops.first) return colors.first;
      for (var i = 1; i < stops.length; i++) {
        if (x <= stops[i]) {
          final span = stops[i] - stops[i - 1];
          return Color.lerp(
            colors[i - 1],
            colors[i],
            span == 0 ? 1 : (x - stops[i - 1]) / span,
          )!;
        }
      }
      return colors.last;
    }

    return [
      colourAt(lo),
      colourAt(hi),
      for (var i = 0; i < stops.length; i++)
        if (stops[i] > lo && stops[i] < hi) colors[i],
    ];
  }

  /// [band]: the elements lie on core's strip, the palette's ink.
  void _colours(
    PackFace face,
    List<_Placed> placed,
    PackPalette p, {
    bool band = false,
  }) {
    final scenes = _scenes(face);
    for (final (i, el) in placed.indexed) {
      final inks = _inks(el.e, p);
      if (inks.isEmpty) continue;
      var grounds = band
          ? [('the strip (ink)', p.colors.ink, null as String?)]
          : [
              for (final (what, c) in _groundUnder(face, el.rect, p))
                (what, c, null as String?),
            ];
      var pics = band ? const <_PictureUnder>[] : _picturesUnder(face, p);
      final base = grounds;
      final ribbon = switch (el.e) {
        PackGauge(kind: 'band') && final PackGauge g => g,
        _ => null,
      };
      // A control on its own fill (a key, the open picker) draws its words on that.
      final ownFill = switch (el.e) {
        PackControl(:final style) when style['fill'] is String =>
          style['fill']! as String,
        _ => null,
      };
      if (ownFill != null) {
        grounds = _fillGrounds(el.e.path, ownFill, p);
        pics = const [];
      }
      for (final below
          in ownFill != null ? const <_Placed>[] : placed.take(i)) {
        if (!below.rect.overlaps(el.rect) || !_together(below, el, scenes)) {
          continue;
        }
        // A band lies on what reaches the shape between its edges, not its rect.
        final mine = ribbon != null
            ? [
                for (final o in [...ribbon.points, ...ribbon.inner.reversed])
                  o + el.rect.topLeft,
              ]
            : [
                el.rect.topLeft,
                el.rect.topRight,
                el.rect.bottomRight,
                el.rect.bottomLeft,
              ];
        // A poly is under what meets its own shape, not its rect; a thin
        // mark along a band's edge is not under the band.
        if (below.e case PackShape(shape: 'poly', :final points)
            when !_polysMeet(mine, [
              for (final o in points) o + below.rect.topLeft,
            ])) {
          continue;
        }
        if (ribbon != null &&
            (below.rect.shortestSide <= 4 ||
                !_polysMeet(mine, [
                  below.rect.topLeft,
                  below.rect.topRight,
                  below.rect.bottomRight,
                  below.rect.bottomLeft,
                ]))) {
          continue;
        }
        if (below.e case final PackImageElement image) {
          if (_picture(image.asset) case final pic?) {
            final at = pictureRect(image, below.rect, pic);
            // Its transparent pixels show what lies under it, each in turn.
            final unders = <(String, Backdrop)>[
              for (final (what, c, _) in grounds) (what, (_) => c),
              for (final (what, under, room, back, opacity) in pics)
                (what, pictureOver(under, room, back, opacity: opacity)),
              if (grounds.isEmpty && pics.isEmpty)
                ('the ground (ink)', (_) => p.colors.ink),
            ];
            pics = [
              ...pics,
              for (final (what, back) in unders)
                (
                  'the picture "${image.asset}" over $what',
                  pic,
                  at,
                  back,
                  image.opacity,
                ),
            ];
          }
          continue;
        }
        final fill = switch (below.e) {
          PackShape(:final fill?) => fill,
          PackControl(:final style) when style['fill'] is String =>
            style['fill']! as String,
          _ => null,
        };
        if (fill == null) continue;
        var laid = _fillGrounds(below.e.path, fill, p);
        if (below.e case final PackShape sh when !sh.solid) {
          // A mark that lets the ground through: what shows is a mix, at its strongest.
          final most = sh.opacity * (sh.fade?.opacity.reduce(math.max) ?? 1);
          // Mixed over the ground beneath everything, so marks over marks never multiply.
          final seen = {for (final (_, c, _) in grounds) c.toARGB32()};
          for (final (what, c, a) in laid) {
            for (final (_, g, _) in base) {
              final mix = Color.lerp(g, c, most)!;
              if (seen.add(mix.toARGB32())) {
                grounds = [...grounds, ('$what over the ground', mix, a)];
              }
            }
          }
          continue;
        }
        // One that is not always there with the element is one more ground, never the only one.
        final always = below.whens.every(
          (w) => el.whens.any((x) => '$x' == '$w'),
        );
        if (always && _fills(below, el.rect)) {
          grounds = laid;
          pics = const [];
        } else {
          grounds = [...grounds, ...laid];
        }
      }
      final dash = face == PackFace.dash;
      _overPictures(
        el.e.path,
        el.rect,
        inks,
        pics,
        p,
        parked: !dash || scenes.any((s) => !s.moving && el.shows(s)),
        riding: dash && scenes.any((s) => s.moving && el.shows(s)),
      );
      final accents = p.colors.accents;
      for (final (name, ink, need) in inks) {
        for (final (what, ground, accent) in grounds) {
          // A band's numerals stand outside it, on the ground itself.
          if (ribbon != null &&
              need > PackCore.gaugeContrast &&
              !base.any((b) => b.$2 == ground)) {
            continue;
          }
          // An accent is only ever seen on the same accent.
          if (accent != null && accents.containsKey(name) && accent != name) {
            continue;
          }
          final got = contrast(ink, ground);
          if (got + 1e-9 < need) {
            refuse(
              PackRule.contrast,
              el.e.path,
              '$name on $what: ${got.toStringAsFixed(2)}:1, needs ${need.toStringAsFixed(1)}:1.',
              palette: p.id,
            );
          }
        }
      }
    }
  }

  /// A usable picture, or null with the reason given once.
  PackPicture? _picture(String asset) {
    final p = pictures[asset];
    final ok = _pictureChecked.putIfAbsent(asset, () {
      final at = 'assets.$asset';
      if (p == null) {
        refuse(
          PackRule.picture,
          at,
          'The picture was not decoded, so nothing under it can be measured.',
        );
        return false;
      }
      if (p.width < 1 ||
          p.height < 1 ||
          p.width > PackCore.canvas.width ||
          p.height > PackCore.canvas.height) {
        refuse(
          PackRule.picture,
          at,
          'A picture is at most 1280x768; this is ${p.width}x${p.height}.',
        );
        return false;
      }
      if (p.rgba.length != p.width * p.height * 4) {
        refuse(
          PackRule.picture,
          at,
          'The picture\'s pixels do not match its size.',
        );
        return false;
      }
      return true;
    });
    return ok ? p : null;
  }

  /// The face's grounds [p] is ever drawn over. In a picture set, only the
  /// backgrounds paired with [p]: core draws no other under it, and none
  /// (its ink) where none is. A lock that follows the picture shows those
  /// it can be drawn under [p] there.
  List<PackBackground> _groundsOf(PackFace face, PackPalette p) =>
      face != PackFace.lock
      ? [
          for (final b in pack.backgrounds)
            if (b.wornWith(p)) b,
        ]
      : pack.lockFollowsPicture
      ? [
          for (final (b, l) in pack.lockPictures)
            if (l.id == p.id) b,
        ]
      : [?pack.lock?.background];

  /// Core's lock screen over each picture it can show, under each palette
  /// it is drawn in there: a lock that follows the picture, or the pack's
  /// own `lock.background`.
  void _lockPictures() {
    final regions = PackCore.lockRegionsFor(
      host.lockLayout,
      faceLeft: host.lockLook.faceLeft,
    );
    final byId = {for (final p in pack.palettes) p.id: p};
    final lockBg = pack.lock?.background;
    final pairs = lockBg == null
        ? pack.lockPictures
        : [
            for (final id in {
              for (final p in pack.palettes) pack.lockPaletteWith(p),
            })
              if (byId[id] case final l?)
                if ((l.light ? lockBg.light : lockBg.dark) is PackImage)
                  (lockBg, l),
          ];
    for (final (b, l) in pairs) {
      final asset = ((l.light ? b.light : b.dark) as PackImage).asset;
      final picture = _picture(asset);
      if (picture == null) continue;
      final r = checkGroundUnder(regions, [l], picture, where: 'lock');
      for (final x in r.refusals) {
        refuse(
          x.rule,
          x.where,
          'On the lock screen over ${b.name.isEmpty ? 'its picture' : '"${b.name}"'}: ${x.message}',
          palette: l.id,
        );
      }
      for (final MapEntry(:key, :value) in r.scrims.entries) {
        scrims['lock.$key'] = math.max(scrims['lock.$key'] ?? 0, value);
        final own = scrimKey('lock.$key', groundKey(b.id, l.id));
        scrims[own] = math.max(scrims[own] ?? 0, value);
      }
    }
  }

  /// The pictures of the face's grounds, as (name, picture, the room it
  /// fills); with [only], that ground's alone.
  List<_PictureUnder> _picturesUnder(
    PackFace face,
    PackPalette p, {
    PackBackground? only,
  }) {
    final room = _room(face);
    final grounds = only == null ? _groundsOf(face, p) : [only];
    return [
      for (final bg in grounds)
        if ((p.light ? bg.light : bg.dark) case PackImage(:final asset))
          if (_picture(asset) case final pic?)
            ('the picture "$asset"', pic, room, (_) => p.colors.ink, 1.0),
    ];
  }

  /// [inks] over [pics]: the least frosted-glass strength each needs, or a
  /// refusal when a readable translucent surface cannot be found. Dashboard
  /// wallpaper remains visible while riding, so every ground is checked in
  /// both parked and moving scenes.
  void _overPictures(
    String path,
    Rect rect,
    List<(String, Color, double)> inks,
    List<_PictureUnder> pics,
    PackPalette p, {
    required bool parked,
    required bool riding,
    bool Function(Offset at)? within,
    String? ground,
  }) {
    for (final (what, pic, room, under, opacity) in pics) {
      if (!rect.overlaps(room)) continue;
      if (!parked && !riding) continue;
      for (final (name, ink, need) in inks) {
        final worst = scrimFor(
          pic,
          rect,
          room: room,
          ink: p.colors.ink,
          foreground: ink,
          floor: need,
          under: under,
          opacity: opacity,
          within: within,
        );
        if (worst == null) {
          refuse(
            PackRule.picture,
            path,
            '$name over $what does not reach ${need.toStringAsFixed(1)}:1 even over the theme surface.',
            palette: p.id,
          );
        } else {
          scrims[path] = math.max(scrims[path] ?? 0, worst);
          if (ground != null) {
            final key = scrimKey(path, ground);
            scrims[key] = math.max(scrims[key] ?? 0, worst);
            if (worst > 0 &&
                (!PackCore.haloed(path) ||
                    scrimFor(
                          pic,
                          rect,
                          room: room,
                          ink: p.colors.ink,
                          foreground: ink,
                          floor: need,
                          under: under,
                          opacity: opacity,
                          within: within,
                          halo: true,
                        ) ==
                        null)) {
              scrims[scrimKey(PackCore.pill(path), ground)] = 1;
              scrims[PackCore.pill(path)] = 1;
            }
          }
        }
      }
    }
  }

  /// A recolour over Classic: each of Classic's regions stands in for an element.
  void _classic(PackPalette p) {
    for (final region in PackCore.classicProtected) {
      final path = 'classic.${region.id}';
      final inks = regionInks(region, p.colors);
      for (final (name, ink, need) in inks) {
        for (final (what, ground) in _groundUnder(
          PackFace.dash,
          region.rect,
          p,
        )) {
          final got = contrast(ink, ground);
          if (got + 1e-9 < need) {
            refuse(
              PackRule.contrast,
              path,
              '$name on $what: ${got.toStringAsFixed(2)}:1, needs ${need.toStringAsFixed(1)}:1.',
              palette: p.id,
            );
          }
        }
      }
      // Each ground on its own: core draws its glass at what that ground,
      // in this palette, needs.
      for (final bg in _groundsOf(PackFace.dash, p)) {
        _overPictures(
          path,
          region.rect,
          inks,
          _picturesUnder(PackFace.dash, p, only: bg),
          p,
          parked: true,
          riding: true,
          within: region.ring?.contains,
          ground: groundKey(bg.id, p.id),
        );
      }
    }
  }
}
