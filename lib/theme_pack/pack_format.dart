// Copied from OpenDash's lib/theme_pack/pack_format.dart by tool/theme_pack_sync.dart. Do not edit.
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/painting.dart';

import 'core_data.dart';
import 'pack_bindings.dart';
import 'pack_scenes.dart';
import 'palette_check.dart';
import 'waivers.dart';

export 'core_data.dart' show PackCore;
export 'waivers.dart';
export 'pack_bindings.dart' show packBindings;
export 'pack_scenes.dart' show PackFace;

enum PackRule {
  tooBig,
  unreadable,
  format,
  unknownKey,
  unknownKind,
  unknownBinding,
  licensed,
  badValue,
  cap,
  offCanvas,
  underCore,
  overlap,
  textFit,
  textFloor,
  touchFloor,
  palette,
  contrast,
  mustHave,
  label,
  appearance,
  picture,
}

/// Why a pack cannot be ridden with, in words its author can act on.
class PackRefusal {
  const PackRefusal(
    this.rule,
    this.where,
    this.message, {
    this.scene,
    this.palette,
  });
  final PackRule rule;

  /// A path the author can find: `dash.elements[3] (readout hero.text)`.
  final String where;
  final String message;
  final PackScene? scene;
  final String? palette;

  @override
  String toString() =>
      '${rule.name} at $where${scene == null ? '' : ' (${scene!.name})'}${palette == null ? '' : ' [$palette]'}: $message';
}

/// A picture as OpenDash re-encoded it: straight RGBA, scaled to the room it fills.
class PackPicture {
  const PackPicture(this.width, this.height, this.rgba);
  final int width, height;
  final Uint8List rgba;
}

class PackCredits {
  const PackCredits(this.author, this.license, this.note, this.thirdParty);
  final String author, license, note;
  final List<PackThirdParty> thirdParty;
}

class PackThirdParty {
  const PackThirdParty(this.what, this.author, this.license, this.url);
  final String what, author, license, url;
}

class PackPalette {
  const PackPalette(this.id, this.colors, {String? name}) : name = name ?? id;
  final String id;

  /// As the rider reads it ("Apex Light"); the id where the pack gives none.
  final String name;
  final PackColors colors;
  bool get light => colors.light;
}

class PackAsset {
  const PackAsset(this.type, this.data);
  final String type;
  final Uint8List data;
}

sealed class PackGround {
  const PackGround();
}

class PackSolid extends PackGround {
  const PackSolid(this.color);
  final String color;
}

class PackGradient extends PackGround {
  const PackGradient(this.colors, this.stops, this.begin, this.end);
  final List<String> colors;
  final List<double>? stops;
  final String begin, end;
}

class PackImage extends PackGround {
  const PackImage(this.asset);
  final String asset;
}

/// A ground per side; one given is both.
///
/// [darkPalette] / [lightPalette]: a picture set's palette for each side,
/// put on with the background. A pack names them on every background or on
/// none; with them, the background is drawn and judged only with its own.
class PackBackground {
  const PackBackground(
    this.id,
    this.name,
    this.dark,
    this.light, {
    this.darkPalette,
    this.lightPalette,
  });
  final String id, name;
  final PackGround dark, light;
  final String? darkPalette, lightPalette;

  bool get paired => darkPalette != null || lightPalette != null;

  /// Whether [p] is ever drawn over this background.
  bool wornWith(PackPalette p) =>
      !paired || (p.light ? lightPalette : darkPalette) == p.id;

  PackBackground withPalettes(String? dark, String? light) => PackBackground(
    id,
    name,
    this.dark,
    this.light,
    darkPalette: dark,
    lightPalette: light,
  );
}

/// Themes that share one layout, shown together in the picker (`ThemeFamily`).
class PackFamily {
  const PackFamily(this.id, this.name, this.blurb);
  final String id, name, blurb;
}

/// `LockStyle`'s look, as names: the keys, the slots, the type, Emergency
/// and the way out. Where the keys stand stays core's.
class PackLockLook {
  const PackLockLook({
    this.keyShape = 'round',
    this.slantedSlots = false,
    this.fontFamily,
    this.accent,
    this.buttonRadius,
    this.filledButtons = false,
    this.upperCase = false,
    this.emergencyHeight = 56,
    this.faceLeft = 96,
  });

  /// `LockStyle.faceLeft`: the face's left edge, and Emergency's, in the
  /// side layout. The keys stay where core puts them.
  final double faceLeft;
  final String keyShape;
  final bool slantedSlots, filledButtons, upperCase;
  final String? fontFamily, accent;
  final double? buttonRadius;
  final double emergencyHeight;
}

/// `SettingsStyle`, as names.
class PackSettingsLook {
  const PackSettingsLook({
    this.fontFamily,
    this.upperCase = false,
    this.accent = 'bone',
    this.header = 'ash',
    this.radius,
    this.slanted = false,
    this.filled = false,
  });
  final String? fontFamily;
  final bool upperCase, slanted, filled;
  final String accent, header;
  final double? radius;
}

/// `VolumeLook`'s meter, as names: where it stands on the dash.
class PackVolumeLook {
  const PackVolumeLook(
    this.at, {
    this.fontFamily,
    this.accent,
    this.onCharging = false,
  });
  final Offset at;
  final String? fontFamily, accent;
  final bool onCharging;
}

/// `HostChoices`, as names.
class PackHost {
  const PackHost({
    this.statusStrip = 'top',
    this.quickControls = 'topPull',
    this.appsEntry = const {'swipeUp'},
    this.telltales = 'belowStatus',
    this.nav = 'bar',
    this.shade = false,
    this.shadeRadius = 16,
    this.shadeFamily,
    this.shadeAccent,
    this.settingsKey = false,
    this.slots = const {},
    this.stripClear = false,
    this.stripOnCharging = false,
    this.lockLayout = 'side',
    this.lockPalette,
    this.lockPaletteLight,
    this.lockLook = const PackLockLook(),
    this.settings = const PackSettingsLook(),
    this.chromeFamily,
    this.chromeUpperCase = false,
    this.volume,
    this.badgeTop,
    this.badgeOnCharging = false,
    this.noticeAt,
    this.tourMode,
  });

  /// Where the mode is shown, as the guide says it ("the badge over the
  /// speed"); null: "the badge".
  final String? tourMode;
  final String statusStrip, quickControls, telltales, nav;
  final Set<String> appsEntry;
  final bool shade, settingsKey;
  final double shadeRadius;
  final String? shadeFamily, shadeAccent;

  /// `strip.slots`: slot name (`leading`, `centre`) to what is drawn there,
  /// rects relative to the slot (`PackCore.stripSlots`).
  final Map<String, List<PackElement>> slots;
  final bool stripClear, stripOnCharging;

  /// `lock.layout`, and `lock.palette`: one of the pack's palettes by id,
  /// or `{dark, light}`, one for each appearance of the dash.
  final String lockLayout;
  final String? lockPalette;

  /// `lock.palette.light`: the lock's palette while the dash is light;
  /// null: [lockPalette] whatever the appearance.
  final String? lockPaletteLight;

  String? lockPaletteFor({required bool light}) =>
      light ? lockPaletteLight ?? lockPalette : lockPalette;

  /// The rest of `host.lock`, and `host.settings`, `host.chrome`,
  /// `host.volume`, `host.badge`, `host.noticeAt`: core's own choices,
  /// each read in a range `HostChoices.validate()` already allows.
  final PackLockLook lockLook;
  final PackSettingsLook settings;
  final String? chromeFamily;
  final bool chromeUpperCase;
  final PackVolumeLook? volume;
  final double? badgeTop;
  final bool badgeOnCharging;
  final Offset? noticeAt;

  static const strips = {'top', 'bottom'};
  static const pulls = {'rightEdge', 'topPull', 'topRightPull'};
  static const entries = {'swipeUp', 'clusterKey'};
  static const anchors = {'belowStatus', 'inStatus', 'statusLeft'};
  static const navs = {'bar', 'cluster'};
  static const lockLayouts = {'side', 'centre'};

  /// One way to reach the quick controls and Apps on every theme, the
  /// pull-down shade and the swipe up, as on Classic (owner, 2026-12-12):
  /// a pack cannot move them. A strip along the bottom leaves no top edge
  /// to pull from, so there the shade comes in from the right edge. Where
  /// a pack shows tell-tales stays its own, and navigation in its cluster
  /// only when the cluster draws it ([drawsNav]); else core's nav bar.
  static String pullFor(String strip) =>
      strip == 'bottom' ? 'rightEdge' : 'topPull';

  PackHost withCoreAffordances({required bool drawsNav}) => PackHost(
    statusStrip: statusStrip,
    quickControls: pullFor(statusStrip),
    appsEntry: {...appsEntry, 'swipeUp'},
    telltales: telltales,
    nav: nav == 'cluster' && drawsNav ? 'cluster' : 'bar',
    shade: shade,
    shadeRadius: shadeRadius,
    shadeFamily: shadeFamily,
    shadeAccent: shadeAccent,
    settingsKey: settingsKey,
    slots: slots,
    stripClear: stripClear,
    stripOnCharging: stripOnCharging,
    lockLayout: lockLayout,
    lockPalette: lockPalette,
    lockPaletteLight: lockPaletteLight,
    lockLook: lockLook,
    settings: settings,
    chromeFamily: chromeFamily,
    chromeUpperCase: chromeUpperCase,
    volume: volume,
    badgeTop: badgeTop,
    badgeOnCharging: badgeOnCharging,
    noticeAt: noticeAt,
    tourMode: tourMode,
  );

  /// `PaletteRole` by name: what a host choice may colour with. Never the
  /// warning or fault colour, which are core's.
  static const roles = {
    'ink',
    'inkLift',
    'bone',
    'ash',
    'slate',
    'eco',
    'normal',
    'sport',
    'hyper',
    'charging',
    'parked',
    'brand',
  };

  /// The rules of `HostChoices.validate()` this subset can break, held equal by a test.
  List<String> validate() => [
    if (appsEntry.isEmpty) 'no way into Apps',
    if (statusStrip != 'bottom' &&
        (slots.isNotEmpty || stripClear || stripOnCharging))
      'the strip\'s slots, a clear strip and the strip on the charging face need the status strip at the bottom',
    if (statusStrip == 'bottom' && quickControls != 'rightEdge')
      'quick controls pulled from the top need the status strip at the top',
    if (statusStrip == 'bottom' && telltales != 'belowStatus') 'tell-tales in a bottom strip would sit at the edge furthest from the road',
  ];
}

sealed class PackDash {
  const PackDash();
}

class PackBase extends PackDash {
  const PackBase(this.id);
  final String id;
}

class PackElements extends PackDash {
  const PackElements(this.elements);
  final List<PackElement> elements;
}

class PackLock {
  const PackLock(this.background, this.elements);
  final PackBackground? background;
  final List<PackElement> elements;
}

sealed class PackElement {
  const PackElement(
    this.path,
    this.rect,
    this.whens,
    this.entrance, {
    this.tag,
  });
  final String path;

  /// The element's own name (`"id"`), unique in the pack: what an author or
  /// a test calls it by, whatever its place in the list.
  final String? tag;
  final Rect rect;

  /// Every one must hold: `"when"` is one condition, or a list of up to three.
  final List<PackWhen> whens;
  PackWhen? get when => whens.firstOrNull;
  final String entrance;
}

/// What flows after a readout's value or a label's word on its baseline: a
/// unit binding or a short fixed text, at its own size and colour. It is
/// not drawn while the value is unknown (a dash).
class PackSuffix {
  const PackSuffix({
    this.bind,
    this.text,
    required this.size,
    required this.color,
    required this.weight,
    this.spacing = 0,
    this.gap = 0,
    this.keep = false,
    this.space = false,
    this.tag,
  });

  /// A space, in the suffix's own type, stands before it ("60 °C").
  final bool space;

  /// Its own name (`"id"`), as an element's.
  final String? tag;

  /// Drawn after an unknown value too ("— %").
  final bool keep;
  final String? bind, text;
  final String color;
  final double size, spacing, gap;
  final int weight;

  /// The widest it reads, in capitals.
  String get widest =>
      '${space ? ' ' : ''}${(text ?? packBindings[bind]!.widest ?? '').toUpperCase()}';
}

class PackReadout extends PackElement {
  const PackReadout(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.bind,
    required this.size,
    required this.family,
    required this.weight,
    required this.color,
    required this.align,
    required this.tabular,
    this.spacing = 0,
    this.lineHeight,
    this.upperCase = false,
    this.suffix = const [],
    this.lines = 1,
    this.colorParked,
    this.valign = 'center',
    this.shrink = false,
    this.glow = 0,
  });
  final String bind, family, color, align;

  /// A soft glow in the text's own colour, this many pixels wide: drawn on
  /// a dark palette only, where it reads as light.
  final double glow;

  /// Where the text stands in its rect's height: top, center or bottom.
  final String valign;

  /// What flows after the value on its baseline, in order: up to three.
  final List<PackSuffix> suffix;

  /// Free text (an instruction, a title) on up to this many lines: 1 or 2.
  final int lines;

  /// Free text that shrinks to fit its rect rather than end in an ellipsis.
  final bool shrink;

  /// `hero.text` only: the colour of the P while parked.
  final String? colorParked;
  final double size;
  final int weight;
  final bool tabular;

  /// The reading in capitals (`km/h` as `KM/H`); the widest is measured so.
  final bool upperCase;

  /// Letter spacing in design pixels, and the line's height as a multiple
  /// of the size (null: the face's own), as the check measures them.
  final double spacing;
  final double? lineHeight;
}

class PackLabel extends PackElement {
  const PackLabel(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.text,
    required this.size,
    required this.family,
    required this.weight,
    required this.color,
    required this.align,
    this.spacing = 0,
    this.lineHeight,
    this.suffix = const [],
    this.valign = 'center',
  });
  final String text, family, color, align, valign;
  final List<PackSuffix> suffix;
  final double size;
  final int weight;
  final double spacing;
  final double? lineHeight;
}

class PackGauge extends PackElement {
  const PackGauge(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.kind,
    required this.bind,
    required this.track,
    required this.fill,
    required this.fillByLevel,
    required this.thickness,
    required this.start,
    required this.sweep,
    required this.axis,
    required this.count,
    this.zones = const [],
    this.gap = 4,
    this.lean = 0,
    this.points = const [],
    this.roundUp = false,
    this.radius = 0,
    this.regenFill,
    this.ticks,
    this.inner = const [],
    this.fade = const [1, 1],
    this.head,
    this.glow = 0,
    this.rail,
    this.flow = false,
  });

  /// A band of the charge, on the charging face: a light runs up its fill
  /// while the charge goes in, core's motion, never the pack's.
  final bool flow;

  /// A band: its inner edge, as many points as [points] (the outer edge).
  /// The fill runs between the two from the first points to the value.
  final List<Offset> inner;

  /// A band: the fill's opacity at its foot and at the value.
  final List<double> fade;

  /// A band: the bar across it at the value, and its soft glow under that
  /// (on a dark palette only), this many pixels wide.
  final String? head;
  final double glow;

  /// A band: the colour of its edges, the outer whole, the inner faint.
  final String? rail;

  /// Segments: a started segment is lit (82 % lights nine of ten), rather
  /// than the nearest count.
  final bool roundUp;

  /// Segments: how round each one's corners are.
  final double radius;

  /// `power.fraction` only: the fill while power goes back in.
  final String? regenFill;

  /// An arc's scale, drawn by core from the binding's own full scale.
  final PackTicks? ticks;

  /// arc, bar, segments, path or band.
  final String kind, bind, fill, axis;
  final String? track;
  final bool fillByLevel;
  final double thickness, start, sweep;
  final int count;

  /// From where along the gauge (0 to 1) the fill takes another colour:
  /// the colour of the gauge's place, never of its value.
  final List<PackZone> zones;

  /// Segments: the room between two, and how far each leans (a share of its
  /// height, as a slanted cut).
  final double gap, lean;

  /// A path gauge: the line it fills along, in its rect.
  final List<Offset> points;

  /// The fill at [at] along the gauge: the last zone it has reached.
  String fillAt(double at) {
    var f = fill;
    for (final z in zones) {
      if (at + 1e-9 >= z.from) f = z.fill;
    }
    return f;
  }
}

/// The fill of a `power.fraction` gauge's last stretch, near the most this
/// scooter has reported: core's fault red, which no pack may name.
const packRedline = 'redline';

/// Ticks and numerals along an arc or a band, drawn by core from the
/// binding's scale (`hero.dial`: 0 to the dial's full scale in the rider's
/// unit; `charging.level`, `battery.level`, `lock.level`: 0 to 100): a pack
/// never writes a figure. A gauge with no scale has ticks and no numerals.
class PackTicks {
  const PackTicks({
    required this.count,
    required this.color,
    required this.length,
    required this.numerals,
    required this.size,
    required this.family,
    required this.numeralColor,
    required this.inset,
    required this.minor,
    this.step,
    this.every = 2,
    this.width = 3,
    this.weight = 500,
  });
  final int count, minor;

  /// A tick every [step] of the binding's scale (10 km/h, 10 %), every
  /// [every]th one long and numbered, rather than [count] even ones.
  final int? step;
  final int every;

  /// The bindings core knows the full scale of.
  static const scaled = {
    'hero.dial',
    'charging.level',
    'battery.level',
    'lock.level',
  };

  /// A long tick's stroke (a short one's is half), and the numerals' weight.
  final double width;
  final int weight;
  final String color, numeralColor, family;
  final double length, size, inset;
  final bool numerals;
}

class PackZone {
  const PackZone(this.from, this.fill);
  final double from;
  final String fill;
}

class PackShape extends PackElement {
  const PackShape(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.shape,
    required this.fill,
    required this.stroke,
    required this.strokeWidth,
    required this.radius,
    required this.points,
    this.edge,
    this.opacity = 1,
    this.blur = 0,
    this.fade,
    this.appearance,
  });
  final String shape;

  /// How much of it shows (a mark, a glow), and how soft its edge is.
  final double opacity, blur;

  /// Its opacity along one way across its rect, stop by stop.
  final PackFade? fade;

  /// `dark` or `light`: drawn on palettes of that side only (a glow that
  /// reads as light on a dark ground reads as a smudge on a light one).
  final String? appearance;

  /// Whether it is solid paint, what lies on it standing on its colour.
  bool get solid =>
      opacity >= 1 && blur == 0 && fade == null && appearance == null;

  /// A rect or rrect: its left edge, 4 px, in this colour (a cell's mark).
  final String? edge;
  final String? fill, stroke;
  final double strokeWidth, radius;
  final List<Offset> points;
}

/// A shape's opacity along one way across its rect: towards [to] (top,
/// bottom, left, right), [opacity] at [stops] (evenly spread when none).
class PackFade {
  const PackFade(this.to, this.opacity, this.stops);
  final String to;
  final List<double> opacity, stops;
}

class PackImageElement extends PackElement {
  const PackImageElement(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.asset,
    required this.fit,
    required this.opacity,
  });
  final String asset, fit;
  final double opacity;
}

class PackControl extends PackElement {
  const PackControl(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.name,
    required this.style,
    required this.child,
    required this.childOpen,
    required this.figure,
    required this.reset,
  });
  final String name;
  final Map<String, Object> style;

  /// Rects relative to the control's own.
  final List<PackElement> child, childOpen, figure, reset;

  Iterable<PackElement> get inner => [
    ...child,
    ...childOpen,
    ...figure,
    ...reset,
  ];
}

/// One of core's glyphs by name, in its rect. With [follows], a text
/// binding: drawn only while that reads something, in its state's colour.
class PackGlyph extends PackElement {
  const PackGlyph(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.name,
    required this.color,
    this.follows,
    this.glow = 0,
  });
  final String name, color;

  /// As a readout's.
  final double glow;
  final String? follows;

  static const names = {'lock', 'bolt', 'reset'};
}

/// One of core's lists, drawn by core in the rect from readouts no single
/// binding carries: today's distance by mode, a full battery's range in
/// each mode, the last charging sessions. The pack gives the type's look.
class PackBlock extends PackElement {
  const PackBlock(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.name,
    required this.family,
    required this.slanted,
    required this.accent,
  });
  final String name, family, accent;
  final bool slanted;

  static const names = {'todayModes', 'chargeRanges', 'chargeHistory'};
  static const dashNames = {'todayModes'};

  /// The least room each is drawn in.
  static const floors = {
    'todayModes': Size(240, 64),
    'chargeRanges': Size(320, 200),
    'chargeHistory': Size(376, 200),
  };
}

class PackPages extends PackElement {
  const PackPages(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.id,
    required this.pages,
    required this.dotActive,
    required this.dotIdle,
    this.dotShape = 'dot',
    this.names = const [],
    this.trip,
  });
  final String id, dotActive, dotIdle;

  /// `dot`, or `dash`: a short slanted dash, longer on the page shown.
  final String dotShape;

  /// The pages by name, in order, as the guide reads them; one named
  /// `battery` is the page the battery aside stands in for.
  final List<String> names;

  /// The page with this ride and today's figures.
  final int? trip;

  /// Rects relative to the pages' own.
  final List<List<PackElement>> pages;
}

/// Elements that belong together (a caption over its figure), placed and
/// shown as one: their rects are relative to the group's, its conditions
/// are theirs too. It draws nothing itself.
class PackGroup extends PackElement {
  const PackGroup(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.children,
  });
  final List<PackElement> children;
}

/// One of Classic's core-owned widgets, positioned by the system theme pack.
/// These are accepted only in the bundled `classic` system pack; gallery and
/// rider packs cannot place core's private Classic components.
class PackClassic extends PackElement {
  const PackClassic(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.name,
    this.gap = 12,
  });

  final String name;
  final double gap;

  static const names = {
    'speedDial',
    'powerBar',
    'stateWordmark',
    'modeLadder',
    'leftKeys',
    'resumeProjection',
    'widgetPages',
    'tripStrip',
  };
}

class PackArt extends PackElement {
  const PackArt(
    super.path,
    super.rect,
    super.whens,
    super.entrance, {
    super.tag,
    required this.name,
    required this.colors,
    this.ownFields = false,
  });
  final String name;

  /// The art keeps its own fields clear (the layout it was drawn for) at
  /// its own strength, rather than every readout's rect: a bundled pack's
  /// only, whose frames the conformance tests measure.
  final bool ownFields;
  final List<String> colors;

  static const names = {'pulse', 'ember', 'blades', 'ribbon', 'terrain'};
}

class Pack {
  const Pack({
    required this.format,
    required this.id,
    required this.version,
    required this.name,
    required this.blurb,
    required this.credits,
    required this.minOpenDash,
    required this.appearance,
    required this.family,
    required this.baseable,
    required this.ownPicture,
    required this.palettes,
    required this.assets,
    required this.backgrounds,
    required this.host,
    required this.dash,
    required this.charging,
    required this.lock,
    required this.preview,
    this.galleryCopy = false,
    this.systemClassic = false,
  });

  /// A gallery theme under one of OpenDash's reserved theme ids. It receives
  /// only that theme's named waivers (`waivers.dart`).
  final bool galleryCopy;

  /// The bundled Classic definition, parsed from the themes repository.
  final bool systemClassic;
  final int format, version;
  final String id, name, blurb, appearance;
  final PackCredits credits;
  final int? minOpenDash;
  final PackFamily? family;
  final String? preview;
  final bool baseable, ownPicture;
  final List<PackPalette> palettes;
  final Map<String, PackAsset> assets;
  final List<PackBackground> backgrounds;
  final PackHost host;
  final PackDash dash;
  final List<PackElement>? charging;
  final PackLock? lock;

  /// Whether the lock screen shows the background the rider picked: a
  /// picture set that gives no `lock.background` of its own.
  bool get lockFollowsPicture =>
      lock?.background == null && backgrounds.any((b) => b.paired);

  /// The palette the lock screen is drawn in while [p] is the dash's: a
  /// layout's `lock.palette` for [p]'s side, else [p]. Over Classic, its
  /// lock keeps the dash's.
  String lockPaletteWith(PackPalette p) =>
      (dash is PackElements
          ? effectiveHost.lockPaletteFor(light: p.light)
          : null) ??
      p.id;

  /// With [lockFollowsPicture], each background the lock screen can show
  /// as a picture, with each palette it is drawn under there: the lock's
  /// palette for every palette worn with it. Its picture is the side of
  /// that palette, as a lock background's is.
  List<(PackBackground, PackPalette)> get lockPictures {
    if (!lockFollowsPicture) return const [];
    final byId = {for (final p in palettes) p.id: p};
    return [
      for (final b in backgrounds)
        for (final id in {
          for (final p in palettes)
            if (b.wornWith(p)) lockPaletteWith(p),
        })
          if (byId[id] case final l?)
            if ((l.light ? b.light : b.dark) is PackImage) (b, l),
    ];
  }

  /// Whether this layout has an unconditional dashboard Trunk key. If not,
  /// core draws one in its fixed reserved location.
  bool get hasDashboardTrunk {
    if (systemClassic) return true;
    return switch (dash) {
      PackElements(:final elements) =>
        _hasAlwaysTrunk(elements) || host.slots.values.any(_hasAlwaysTrunk),
      _ => false,
    };
  }

  /// Whether a dashboard Trunk key appears while navigation is idle. Core
  /// supplies its fallback only in the complementary navigation state.
  bool get hasNavIdleDashboardTrunk {
    if (systemClassic) return false;
    return switch (dash) {
      PackElements(:final elements) =>
        _hasTrunkWhen(elements, 'navIdle') ||
            host.slots.values.any(
              (elements) => _hasTrunkWhen(elements, 'navIdle'),
            ),
      _ => false,
    };
  }

  /// Host layout actually used by the runtime and conformance check. The
  /// bundled Classic keeps its authored host; installed packs keep their
  /// styling but core retains the Apps, quick-controls, tell-tale and nav
  /// entry points.
  PackHost get effectiveHost => systemClassic
      ? host
      : host.withCoreAffordances(
          drawsNav: switch (dash) {
            PackElements(:final elements) => _drawsNav(elements),
            _ => false,
          },
        );
}

/// A navigation readout on the face itself, not on a page the rider may
/// have swiped away from, nor where a banner or toast takes its place.
bool _drawsNav(List<PackElement> elements) => elements.any(
  (e) => switch (e) {
    PackReadout(:final bind, :final rect) =>
      bind.startsWith('nav.') &&
          !rect.overlaps(PackCore.alertReach(stripAtBottom: false)),
    PackGroup(:final children) => _drawsNav(children),
    _ => false,
  },
);

bool _hasAlwaysTrunk(List<PackElement> elements) {
  for (final element in elements) {
    if (element.whens.isNotEmpty) continue;
    switch (element) {
      case PackControl(name: 'trunkKey'):
        return true;
      case PackGroup(:final children):
        if (_hasAlwaysTrunk(children)) return true;
      default:
        break;
    }
  }
  return false;
}

bool _hasTrunkWhen(List<PackElement> elements, String when) {
  for (final element in elements) {
    if (element is PackControl &&
        element.name == 'trunkKey' &&
        element.whens.any((condition) => condition.kind == when)) {
      return true;
    }
    if (element case PackGroup(:final children)) {
      if (_hasTrunkWhen(children, when)) return true;
    }
  }
  return false;
}

/// Reads a pack file. Never throws: a file that cannot be ridden with comes
/// back with no pack and the reasons.
///
/// [fromGallery]: a pack whose hash a verified gallery index lists, which
/// may take the id of a built-in theme that moved to the gallery
/// ([PackCore.galleryIds]).
({Pack? pack, List<PackRefusal> refusals}) parsePack(
  List<int> bytes, {
  bool fromGallery = false,
  bool fromSystemClassic = false,
}) {
  if (fromGallery && fromSystemClassic) {
    return (
      pack: null,
      refusals: [
        const PackRefusal(
          PackRule.badValue,
          'file',
          'A system Classic pack is not a gallery pack.',
        ),
      ],
    );
  }
  if (bytes.length > PackCore.maxBytes) {
    return (
      pack: null,
      refusals: [
        PackRefusal(
          PackRule.tooBig,
          'file',
          'A pack may be at most ${PackCore.maxBytes >> 20} MB.',
        ),
      ],
    );
  }
  final String text;
  try {
    text = utf8.decode(bytes);
  } on FormatException {
    return (
      pack: null,
      refusals: [
        const PackRefusal(
          PackRule.unreadable,
          'file',
          'The file is not UTF-8 text.',
        ),
      ],
    );
  }
  if (_tooDeep(text, 13)) {
    return (
      pack: null,
      refusals: [
        const PackRefusal(
          PackRule.unreadable,
          'file',
          'The file nests deeper than a pack can.',
        ),
      ],
    );
  }
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    return (
      pack: null,
      refusals: [
        const PackRefusal(PackRule.unreadable, 'file', 'The file is not JSON.'),
      ],
    );
  }
  final r = _Reader(
    fromGallery: fromGallery,
    fromSystemClassic: fromSystemClassic,
  );
  Pack? pack;
  try {
    pack = r.pack(json);
  } on _Stop {
    pack = null;
  }
  return (
    pack: r.refusals.isEmpty ? pack : null,
    refusals: capRefusals(r.refusals),
  );
}

/// At most 50, then one line saying how many more: an author fixes the first
/// ones and checks again.
List<PackRefusal> capRefusals(List<PackRefusal> all) => all.length <= 50
    ? all
    : [
        ...all.take(50),
        PackRefusal(PackRule.cap, 'pack', 'And ${all.length - 50} more.'),
      ];

/// Brackets deeper than [limit], outside strings, found without building anything.
bool _tooDeep(String text, int limit) {
  var depth = 0;
  var inString = false;
  for (var i = 0; i < text.length; i++) {
    final c = text.codeUnitAt(i);
    if (inString) {
      if (c == 0x5C) {
        i++;
      } else if (c == 0x22) {
        inString = false;
      }
    } else if (c == 0x22) {
      inString = true;
    } else if (c == 0x5B || c == 0x7B) {
      if (++depth > limit) return true;
    } else if (c == 0x5D || c == 0x7D) {
      depth--;
    }
  }
  return false;
}

class _Stop implements Exception {}

final _id = RegExp(r'^[a-z][a-z0-9-]{2,23}$');
final _key = RegExp(r'^[a-z][a-zA-Z0-9-]{0,23}$');
final _hex = RegExp(r'^#[0-9A-Fa-f]{6}$');
final _unsafe = RegExp(
  r'[\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028\u2029\u202A-\u202E\u2060-\u2069\uFEFF]',
  unicode: true,
);
final _anyDigit = RegExp(r'\p{N}', unicode: true);

const _roles = PackColors.roles;
const _signals = {'critical', 'warning'};
const _alignments = {
  'topLeft',
  'topCenter',
  'topRight',
  'centerLeft',
  'center',
  'centerRight',
  'bottomLeft',
  'bottomCenter',
  'bottomRight',
};
const _wrapping = {
  'modeBadge',
  'temps',
  'shortcutKey',
  'chargeLimitKey',
  'volumeKey',
};
const _styleKeys = {
  'fill',
  'foreground',
  'border',
  'radius',
  'fontFamily',
  'labelSize',
  'upperCase',
  'onGround',
  'primary',
  'rowShape',
  'flow',
};
const _primaryKeys = {'fill', 'foreground', 'border', 'radius'};
const _common = {'kind', 'rect', 'when', 'entrance', 'id'};

const _newer = 'needs a newer OpenDash';

class _Reader {
  _Reader({this.fromGallery = false, this.fromSystemClassic = false});
  final bool fromGallery;
  final bool fromSystemClassic;
  final refusals = <PackRefusal>[];
  String? packId;

  /// Whether this reserved gallery theme is let off [w], by its id.
  bool waived(PackWaiver w) => _galleryCopy && waiversOf(packId).contains(w);

  bool get _galleryCopy => fromGallery && PackCore.galleryIds.contains(packId);
  Set<String> extras = {};
  Set<String> assetKeys = {};
  bool complete = false;
  final usedAssets = <(String, String)>[];
  Set<String> paletteIds = {}, lightPaletteIds = {};

  void refuse(PackRule rule, String where, String message) =>
      refusals.add(PackRefusal(rule, where, message));
  void bad(String where, String message) =>
      refuse(PackRule.badValue, where, message);

  /// A map with only [allowed] keys; [required] must be there.
  Map<String, dynamic>? map(
    Object? v,
    String where,
    Set<String> allowed, {
    Set<String> required = const {},
  }) {
    if (v is! Map<String, dynamic>) {
      bad(where, 'Expected an object.');
      return null;
    }
    for (final k in v.keys) {
      if (!allowed.contains(k)) {
        refuse(
          PackRule.unknownKey,
          _join(where, k),
          '"$k" is not something this OpenDash knows: the pack $_newer.',
        );
      }
    }
    for (final k in required) {
      if (!v.containsKey(k)) bad(_join(where, k), 'Missing.');
    }
    return v;
  }

  String? str(
    Map<String, dynamic> m,
    String key,
    String where, {
    bool required = false,
    int max = 120,
    RegExp? pattern,
    Set<String>? oneOf,
  }) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! String) {
      bad(at, 'Expected text.');
      return null;
    }
    if (v.runes.length > max) {
      bad(at, 'At most $max characters.');
      return null;
    }
    if (_unsafe.hasMatch(v)) {
      bad(at, 'Holds a control or direction character.');
      return null;
    }
    if (pattern != null && !pattern.hasMatch(v)) {
      bad(at, '"$v" is not of the form ${pattern.pattern}.');
      return null;
    }
    if (oneOf != null && !oneOf.contains(v)) {
      bad(at, '"$v" is not one of ${oneOf.join(', ')}.');
      return null;
    }
    return v;
  }

  double? number(
    Map<String, dynamic> m,
    String key,
    String where, {
    bool required = false,
    double min = 0,
    double max = 1e6,
  }) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! num || !v.isFinite || v < min || v > max) {
      bad(at, 'Expected a number from $min to $max.');
      return null;
    }
    return v.toDouble();
  }

  int? integer(
    Map<String, dynamic> m,
    String key,
    String where, {
    bool required = false,
    int min = 0,
    int max = 1 << 31,
  }) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! int || v < min || v > max) {
      bad(at, 'Expected a whole number from $min to $max.');
      return null;
    }
    return v;
  }

  bool? boolean(Map<String, dynamic> m, String key, String where) {
    final v = m[key];
    if (v == null) return null;
    if (v is! bool) {
      bad(_join(where, key), 'Expected true or false.');
      return null;
    }
    return v;
  }

  List<dynamic>? list(
    Map<String, dynamic> m,
    String key,
    String where, {
    required int max,
    bool required = false,
  }) {
    final v = m[key];
    final at = _join(where, key);
    if (v == null) {
      if (required) bad(at, 'Missing.');
      return null;
    }
    if (v is! List) {
      bad(at, 'Expected a list.');
      return null;
    }
    if (v.length > max) {
      refuse(PackRule.cap, at, 'At most $max; this has ${v.length}.');
      return null;
    }
    return v;
  }

  Color? hex(Object? v, String where) {
    if (v is! String || !_hex.hasMatch(v)) {
      bad(where, 'Expected a colour as #RRGGBB.');
      return null;
    }
    return Color(0xFF000000 | int.parse(v.substring(1), radix: 16));
  }

  /// A colour by name: a role, an extra, or the live `accent` / `mode`.
  String? colour(
    Map<String, dynamic> m,
    String key,
    String where, {
    bool required = false,
    bool live = true,
  }) {
    final v = str(m, key, where, required: required, max: 24);
    if (v == null) return null;
    final at = _join(where, key);
    if (_signals.contains(v)) {
      bad(
        at,
        'The warning and fault colours are core\'s: use fillByLevel for a level.',
      );
      return null;
    }
    final known =
        _roles.contains(v) ||
        v == 'brand' ||
        v == 'diy' ||
        extras.contains(v) ||
        (live && (v == 'accent' || v == 'mode' || v == 'charge'));
    if (!known) {
      bad(at, '"$v" is not a colour of this pack.');
      return null;
    }
    return v;
  }

  Rect? rect(Object? v, String where) {
    if (v is! List || v.length != 4 || v.any((n) => n is! num || !n.isFinite)) {
      bad(where, 'A rect is four numbers: [x, y, width, height].');
      return null;
    }
    final n = [for (final x in v) (x as num).toDouble()];
    if (n[2] <= 0 || n[3] <= 0 || n.any((x) => x.abs() > 100000)) {
      bad(where, 'A rect needs a width and a height above 0.');
      return null;
    }
    return Rect.fromLTWH(n[0], n[1], n[2], n[3]);
  }

  /// [x, y] on the canvas.
  Offset? point(Object? v, String where) {
    if (v is! List ||
        v.length != 2 ||
        v.any((n) => n is! num || !n.isFinite || n < 0 || n > 1280)) {
      bad(where, 'A point is [x, y] on the canvas.');
      return null;
    }
    return Offset((v[0] as num).toDouble(), (v[1] as num).toDouble());
  }

  String? asset(
    Map<String, dynamic> m,
    String key,
    String where, {
    bool required = false,
  }) {
    final v = str(m, key, where, required: required, max: 24);
    if (v != null) usedAssets.add((v, _join(where, key)));
    return v;
  }

  Pack? pack(Object? json) {
    if (json is Map && json.containsKey('licensed')) {
      refuse(
        PackRule.licensed,
        'licensed',
        'Paid themes are not taken by this OpenDash.',
      );
      throw _Stop();
    }
    final m = map(
      json,
      '',
      const {
        'format',
        'id',
        'version',
        'name',
        'blurb',
        'credits',
        'minOpenDash',
        'appearance',
        'family',
        'baseable',
        'ownPicture', //
        'palettes',
        'assets',
        'background',
        'backgrounds',
        'host',
        'dash',
        'charging',
        'lock',
        'preview',
      },
      required: const {
        'format',
        'id',
        'version',
        'name',
        'credits',
        'appearance',
        'palettes',
        'dash',
      },
    );
    if (m == null) throw _Stop();
    final format = m['format'];
    if (format is int && format > 1) {
      refuse(PackRule.format, 'format', 'Format $format: the pack $_newer.');
      throw _Stop();
    }
    if (format != 1) bad('format', 'Expected 1.');
    if (refusals.any((r) => r.rule == PackRule.unknownKey)) throw _Stop();

    final id = str(m, 'id', '', required: true, max: 24, pattern: _id);
    packId = id;
    if (fromSystemClassic && id != 'classic') {
      bad('id', 'A system Classic pack has id "classic".');
    }
    if (id != null &&
        PackCore.builtInIds.contains(id) &&
        !(fromGallery && PackCore.galleryIds.contains(id)) &&
        !(fromSystemClassic && id == 'classic')) {
      bad('id', '"$id" is a built-in theme\'s.');
    }
    final version = integer(m, 'version', '', required: true, min: 1);
    final name = str(m, 'name', '', required: true, max: 24);
    final blurb = str(m, 'blurb', '', max: 80) ?? '';
    final credits = _credits(m['credits']);
    final minOpenDash = integer(m, 'minOpenDash', '');
    final appearance = str(
      m,
      'appearance',
      '',
      required: true,
      oneOf: const {'dark', 'light', 'both'},
    );
    PackFamily? family;
    if (m['family'] != null) {
      final fm = map(
        m['family'],
        'family',
        const {'id', 'name', 'blurb'},
        required: const {'id', 'name'},
      );
      if (fm != null) {
        final fid = str(
          fm,
          'id',
          'family',
          required: true,
          max: 24,
          pattern: _id,
        );
        final fname = str(fm, 'name', 'family', required: true, max: 24);
        final fblurb = str(fm, 'blurb', 'family', max: 80) ?? '';
        if (fid != null && fname != null) {
          family = PackFamily(fid, fname, fblurb);
        }
      }
    }
    final baseable = boolean(m, 'baseable', '') ?? false;
    final ownPicture = boolean(m, 'ownPicture', '') ?? false;

    final assets = _assets(m['assets']);
    final palettes = _palettes(m);
    final palettesComplete = complete && palettes.isNotEmpty;
    if (appearance != null && palettesComplete) {
      final lights = palettes.where((p) => p.light).length;
      final fits = switch (appearance) {
        'dark' => lights == 0,
        'light' => lights == palettes.length,
        _ => lights > 0 && lights < palettes.length,
      };
      if (!fits) {
        refuse(
          PackRule.appearance,
          'appearance',
          'Says "$appearance", but the palettes are $lights light of ${palettes.length}.',
        );
      }
    }

    if (m.containsKey('background') && m.containsKey('backgrounds')) {
      bad('background', 'Give "background" or "backgrounds", not both.');
    }
    final backgrounds = <PackBackground>[];
    if (m['background'] != null) {
      if (_background(m['background'], 'background', 'default', '')
          case final b?) {
        backgrounds.add(b);
      }
    } else if (list(m, 'backgrounds', '', max: PackCore.maxBackgrounds)
        case final l?) {
      final ids = <String>{};
      for (final (i, b) in l.indexed) {
        final at = 'backgrounds[$i]';
        final bm = map(
          b,
          at,
          const {
            'id',
            'name',
            'color',
            'gradient',
            'image',
            'dark',
            'light',
            'palette',
          },
          required: const {'id', 'name'},
        );
        if (bm == null) continue;
        final bid = str(bm, 'id', at, required: true, max: 24, pattern: _key);
        final bname = str(bm, 'name', at, required: true, max: 24);
        if (bid != null && !ids.add(bid)) {
          bad(_join(at, 'id'), 'Two backgrounds are "$bid".');
        }
        final rest = {...bm}
          ..remove('id')
          ..remove('name')
          ..remove('palette');
        final pair = bm.containsKey('palette')
            ? _backgroundPalettes(bm['palette'], at, appearance, palettes)
            : null;
        if (bid != null && bname != null) {
          if (_background(rest, at, bid, bname) case final g?) {
            backgrounds.add(
              pair == null ? g : g.withPalettes(pair.dark, pair.light),
            );
          }
        }
      }
      final paired = l.where((b) => b is Map && b.containsKey('palette'));
      if (paired.isNotEmpty && paired.length < l.length) {
        bad(
          'backgrounds',
          'Name a palette on every background or on none: the rider picks one or the other.',
        );
      }
    }

    final host = _host(m['host']);
    final dash = _dash(m['dash'], id);
    final charging = m['charging'] == null
        ? null
        : _face(m['charging'], 'charging', PackFace.charging);
    PackLock? lock;
    if (m['lock'] != null) {
      final lm = map(m['lock'], 'lock', const {'background', 'elements'});
      if (lm != null) {
        final bg = lm['background'] == null
            ? null
            : _background(lm['background'], 'lock.background', 'lock', '');
        lock = PackLock(
          bg,
          _face(lm['elements'] ?? const [], 'lock.elements', PackFace.lock),
        );
      }
    }
    final preview = asset(m, 'preview', '');

    for (final (key, at) in usedAssets) {
      if (!assetKeys.contains(key)) {
        bad(at, '"$key" is not one of the pack\'s pictures.');
      }
    }

    if (refusals.isNotEmpty) return null;
    return Pack(
      format: 1,
      id: id!,
      version: version!,
      name: name!,
      blurb: blurb,
      credits: credits!,
      minOpenDash: minOpenDash,
      appearance: appearance!,
      family: family,
      baseable: baseable,
      ownPicture: ownPicture,
      palettes: palettes,
      assets: assets,
      backgrounds: backgrounds,
      host: host ?? const PackHost(),
      dash: dash!,
      charging: charging,
      lock: lock,
      preview: preview,
      galleryCopy: _galleryCopy,
      systemClassic: fromSystemClassic,
    );
  }

  PackCredits? _credits(Object? v) {
    final m = map(
      v,
      'credits',
      const {'author', 'license', 'note', 'thirdParty'},
      required: const {'author', 'license'},
    );
    if (m == null) return null;
    final author = str(m, 'author', 'credits', required: true);
    final license = str(m, 'license', 'credits', required: true);
    final note = str(m, 'note', 'credits') ?? '';
    final third = <PackThirdParty>[];
    if (list(m, 'thirdParty', 'credits', max: PackCore.maxThirdParty)
        case final l?) {
      for (final (i, t) in l.indexed) {
        final at = 'credits.thirdParty[$i]';
        final tm = map(
          t,
          at,
          const {'what', 'author', 'license', 'url'},
          required: const {'what', 'author', 'license'},
        );
        if (tm == null) continue;
        final what = str(tm, 'what', at, required: true),
            a = str(tm, 'author', at, required: true);
        final l2 = str(tm, 'license', at, required: true),
            url = str(tm, 'url', at) ?? '';
        if (what != null && a != null && l2 != null) {
          third.add(PackThirdParty(what, a, l2, url));
        }
      }
    }
    if (author == null || license == null) return null;
    return PackCredits(author, license, note, third);
  }

  Map<String, PackAsset> _assets(Object? v) {
    final out = <String, PackAsset>{};
    if (v == null) return out;
    if (v is! Map<String, dynamic>) {
      bad('assets', 'Expected an object of pictures.');
      return out;
    }
    if (v.length > PackCore.maxAssets) {
      refuse(
        PackRule.cap,
        'assets',
        'At most ${PackCore.maxAssets} pictures; this has ${v.length}.',
      );
      assetKeys.addAll(v.keys);
      return out;
    }
    for (final MapEntry(:key, :value) in v.entries) {
      final at = 'assets.$key';
      if (!_key.hasMatch(key)) {
        bad(at, 'A picture\'s name is of the form ${_key.pattern}.');
        continue;
      }
      assetKeys.add(key);
      // Each is stored as `<name>.png`, on storage that may not tell case apart.
      if (out.keys.any((k) => k.toLowerCase() == key.toLowerCase())) {
        bad(at, 'Two pictures are named alike but for their capitals.');
        continue;
      }
      final am = map(
        value,
        at,
        const {'type', 'data'},
        required: const {'type', 'data'},
      );
      if (am == null) continue;
      final type = str(
        am,
        'type',
        at,
        required: true,
        oneOf: const {'image/jpeg', 'image/png', 'image/webp'},
      );
      final data = am['data'];
      if (type == null || data is! String) {
        if (data is! String) bad(_join(at, 'data'), 'Expected base64.');
        continue;
      }
      final Uint8List bytes;
      try {
        bytes = base64.decode(data);
      } on FormatException {
        bad(at, 'The picture is not valid base64.');
        continue;
      }
      if (!_looksLike(type, bytes)) {
        bad(at, 'The picture is not the $type it says it is.');
        continue;
      }
      out[key] = PackAsset(type, bytes);
    }
    return out;
  }

  static bool _looksLike(String type, Uint8List b) => switch (type) {
    'image/jpeg' =>
      b.length > 3 && b[0] == 0xFF && b[1] == 0xD8 && b[2] == 0xFF,
    'image/png' =>
      b.length > 8 &&
          b[0] == 0x89 &&
          b[1] == 0x50 &&
          b[2] == 0x4E &&
          b[3] == 0x47,
    _ =>
      b.length > 12 &&
          String.fromCharCodes(b.sublist(0, 4)) == 'RIFF' &&
          String.fromCharCodes(b.sublist(8, 12)) == 'WEBP',
  };

  List<PackPalette> _palettes(Map<String, dynamic> m) {
    final out = <PackPalette>[];
    final l = list(
      m,
      'palettes',
      '',
      max: fromSystemClassic
          ? PackCore.maxSystemClassicPalettes
          : PackCore.maxPalettes,
      required: true,
    );
    if (l == null) throw _Stop();
    if (l.isEmpty) bad('palettes', 'At least one palette.');
    final ids = <String>{}, names = <String>{};
    Set<String>? extraNames;
    for (final (i, p) in l.indexed) {
      final pm0 = p is Map ? p : null;
      final label = pm0?['id'] is String ? pm0!['id'] as String : '$i';
      final at = 'palettes[$label]';
      final pm = map(
        p,
        at,
        const {'id', 'name', 'light', 'colors', 'extras'},
        required: const {'id', 'light', 'colors'},
      );
      if (pm == null) continue;
      final pid = str(pm, 'id', at, required: true, max: 24, pattern: _key);
      if (pid != null && !ids.add(pid)) {
        bad(_join(at, 'id'), 'Two palettes are "$pid".');
      }
      final light = boolean(pm, 'light', at);
      if (pid != null && light == true) lightPaletteIds.add(pid);
      final pname = str(pm, 'name', at, max: 24);
      if (!names.add(pname ?? pid ?? '$i')) {
        bad(_join(at, 'name'), 'Two palettes read "${pname ?? pid}".');
      }
      final cm = map(pm['colors'], _join(at, 'colors'), {
        ..._roles,
        'brand',
        'diy',
      }, required: _roles.toSet());
      final extrasMap = <String, Color>{};
      if (pm['extras'] != null) {
        final em = pm['extras'];
        if (em is! Map<String, dynamic>) {
          bad(_join(at, 'extras'), 'Expected an object of colours.');
        } else if (em.length > PackCore.maxExtras) {
          refuse(
            PackRule.cap,
            _join(at, 'extras'),
            'At most ${PackCore.maxExtras} colours of the pack\'s own; this has ${em.length}.',
          );
          extras.addAll(em.keys);
          continue;
        } else {
          for (final MapEntry(:key, :value) in em.entries) {
            final reserved =
                _roles.contains(key) ||
                const {
                  'brand',
                  'diy',
                  'accent',
                  'mode',
                  'charge',
                  'redline',
                }.contains(key);
            if (reserved ||
                !RegExp(r'^[a-z][a-zA-Z0-9]{0,15}$').hasMatch(key)) {
              bad(
                '$at.extras.$key',
                'A colour of the pack\'s own needs a name of its own.',
              );
              continue;
            }
            if (hex(value, '$at.extras.$key') case final c?) extrasMap[key] = c;
          }
        }
      }
      if (extraNames == null) {
        extraNames = extrasMap.keys.toSet();
      } else if (extraNames.length != extrasMap.length ||
          !extraNames.containsAll(extrasMap.keys)) {
        bad(
          _join(at, 'extras'),
          'Every palette names the same colours of the pack\'s own.',
        );
      }
      if (cm == null || pid == null || light == null) continue;
      Color? c(String role) =>
          cm[role] == null ? null : hex(cm[role], '$at.colors.$role');
      final got = {
        for (final r in [..._roles, 'brand', 'diy']) r: c(r),
      };
      if (_roles.any((r) => got[r] == null)) continue;
      out.add(
        PackPalette(
          pid,
          PackColors(
            light: light,
            ink: got['ink']!,
            inkLift: got['inkLift']!,
            bone: got['bone']!,
            ash: got['ash']!,
            slate: got['slate']!,
            eco: got['eco']!,
            normal: got['normal']!,
            sport: got['sport']!,
            hyper: got['hyper']!,
            charging: got['charging']!,
            parked: got['parked']!,
            critical: got['critical']!,
            warning: got['warning']!,
            brand: got['brand'],
            diyColor: got['diy'],
            extras: extrasMap,
          ),
          name: pname,
        ),
      );
    }
    extras = {...extras, ...?extraNames};
    paletteIds = ids;
    complete = out.length == l.length;
    return out;
  }

  PackGround? _ground(Map<String, dynamic> m, String at) {
    final given = ['color', 'gradient', 'image'].where(m.containsKey).toList();
    if (given.length != 1) {
      bad(at, 'A ground is one of "color", "gradient" or "image".');
      return null;
    }
    switch (given.single) {
      case 'color':
        final c = colour(m, 'color', at, required: true, live: false);
        return c == null ? null : PackSolid(c);
      case 'image':
        final a = asset(m, 'image', at, required: true);
        return a == null ? null : PackImage(a);
      default:
        final gat = _join(at, 'gradient');
        final gm = map(
          m['gradient'],
          gat,
          const {'colors', 'stops', 'begin', 'end'},
          required: const {'colors'},
        );
        if (gm == null) return null;
        final cl = list(gm, 'colors', gat, max: 4, required: true);
        if (cl == null) return null;
        if (cl.length < 2) {
          bad(_join(gat, 'colors'), 'A gradient has 2 to 4 colours.');
          return null;
        }
        final colors = <String>[];
        for (final (i, c) in cl.indexed) {
          if (colour(
                {'c': c},
                'c',
                '$gat.colors[$i]',
                required: true,
                live: false,
              )
              case final s?) {
            colors.add(s);
          }
        }
        List<double>? stops;
        if (list(gm, 'stops', gat, max: 4) case final sl?) {
          if (sl.length != cl.length ||
              sl.any((s) => s is! num || !s.isFinite || s < 0 || s > 1)) {
            bad(_join(gat, 'stops'), 'One stop from 0 to 1 for each colour.');
          } else {
            stops = [for (final s in sl) (s as num).toDouble()];
          }
        }
        final begin = str(gm, 'begin', gat, oneOf: _alignments) ?? 'topCenter';
        final end = str(gm, 'end', gat, oneOf: _alignments) ?? 'bottomCenter';
        return colors.length == cl.length
            ? PackGradient(colors, stops, begin, end)
            : null;
    }
  }

  /// A background's `palette`: one id where the pack has one side, else
  /// `{"dark": id, "light": id}`, each a palette of that side.
  ({String? dark, String? light})? _backgroundPalettes(
    Object? v,
    String at,
    String? appearance,
    List<PackPalette> palettes,
  ) {
    final pat = _join(at, 'palette');
    PackPalette? named(Object? id, String where, {bool? light}) {
      if (id == null) return null;
      if (id is! String) {
        bad(where, 'Expected a palette id.');
        return null;
      }
      final p = palettes.where((p) => p.id == id).firstOrNull;
      if (p == null) {
        bad(where, '"$id" is not one of the pack\'s palettes.');
        return null;
      }
      if (light != null && p.light != light) {
        bad(where, '"$id" is a ${p.light ? 'light' : 'dark'} palette.');
        return null;
      }
      return p;
    }

    if (v is String) {
      if (appearance == 'both') {
        bad(
          pat,
          'This theme has light and dark palettes: name one of each, {"dark": id, "light": id}.',
        );
        return null;
      }
      final p = named(v, pat);
      if (p == null) return null;
      return p.light ? (dark: null, light: p.id) : (dark: p.id, light: null);
    }
    final m = map(
      v,
      pat,
      const {'dark', 'light'},
      required: const {'dark', 'light'},
    );
    if (m == null) return null;
    if (appearance != 'both') {
      bad(pat, 'This theme has one side: name its palette, as a string.');
      return null;
    }
    final d = named(m['dark'], _join(pat, 'dark'), light: false);
    final l = named(m['light'], _join(pat, 'light'), light: true);
    return d == null || l == null ? null : (dark: d.id, light: l.id);
  }

  PackBackground? _background(Object? v, String at, String id, String name) {
    if (v is! Map<String, dynamic>) {
      bad(at, 'Expected a ground.');
      return null;
    }
    if (v.containsKey('dark') || v.containsKey('light')) {
      final m = map(
        v,
        at,
        const {'dark', 'light'},
        required: const {'dark', 'light'},
      );
      if (m == null) return null;
      final dm = map(m['dark'], _join(at, 'dark'), const {
        'color',
        'gradient',
        'image',
      });
      final lm = map(m['light'], _join(at, 'light'), const {
        'color',
        'gradient',
        'image',
      });
      final d = dm == null ? null : _ground(dm, _join(at, 'dark'));
      final l = lm == null ? null : _ground(lm, _join(at, 'light'));
      return d == null || l == null ? null : PackBackground(id, name, d, l);
    }
    final m = map(v, at, const {'color', 'gradient', 'image'});
    final g = m == null ? null : _ground(m, at);
    return g == null ? null : PackBackground(id, name, g, g);
  }

  PackHost? _host(Object? v) {
    if (v == null) return null;
    final m = map(v, 'host', const {
      'statusStrip',
      'quickControls',
      'appsEntry',
      'telltales',
      'nav',
      'shade',
      'settingsKey',
      'strip',
      'lock',
      'settings',
      'chrome',
      'volume',
      'badge',
      'noticeAt',
      'tourMode',
    });
    if (m == null) return null;
    final slots = <String, List<PackElement>>{};
    var clear = false, onCharging = false;
    if (m['strip'] != null) {
      final sm = map(m['strip'], 'host.strip', const {
        'slots',
        'clear',
        'onCharging',
      });
      if (sm != null) {
        clear = boolean(sm, 'clear', 'host.strip') ?? false;
        onCharging = boolean(sm, 'onCharging', 'host.strip') ?? false;
        if (sm['slots'] != null) {
          final slm = map(
            sm['slots'],
            'host.strip.slots',
            PackCore.stripSlots.keys.toSet(),
          );
          if (slm != null) {
            for (final name in PackCore.stripSlots.keys) {
              if (slm[name] != null) {
                slots[name] = _face(
                  slm[name],
                  'host.strip.slots.$name',
                  PackFace.dash,
                  slot: true,
                );
              }
            }
          }
        }
      }
    }
    var lockLayout = 'side';
    String? lockPalette, lockPaletteLight;
    var lockLook = const PackLockLook();
    if (m['lock'] != null) {
      const at = 'host.lock';
      final lm = map(m['lock'], at, const {
        'layout',
        'palette',
        'keyShape',
        'slantedSlots',
        'fontFamily',
        'accent',
        'buttonRadius',
        'filledButtons',
        'upperCase',
        'emergencyHeight',
        'faceLeft', //
      });
      if (lm != null) {
        lockLayout =
            str(lm, 'layout', at, oneOf: PackHost.lockLayouts) ?? 'side';
        if (lm['palette'] is Map) {
          const pat = '$at.palette';
          final pm = map(lm['palette'], pat, const {
            'dark',
            'light',
          }, required: const {'dark', 'light'});
          if (pm != null) {
            lockPalette = str(pm, 'dark', pat, max: 24);
            lockPaletteLight = str(pm, 'light', pat, max: 24);
            for (final (side, id, light) in [
              ('dark', lockPalette, false),
              ('light', lockPaletteLight, true),
            ]) {
              if (id == null || !complete || !paletteIds.contains(id)) continue;
              if (lightPaletteIds.contains(id) != light) {
                bad(
                  '$pat.$side',
                  '"$id" is not one of the pack\'s $side palettes.',
                );
              }
            }
          }
        } else {
          lockPalette = str(lm, 'palette', at, max: 24);
        }
        for (final id in {?lockPalette, ?lockPaletteLight}) {
          if (complete && !paletteIds.contains(id)) {
            bad(
              'host.lock.palette',
              '"$id" is not one of the pack\'s palettes.',
            );
          }
        }
        lockLook = PackLockLook(
          keyShape:
              str(lm, 'keyShape', at, oneOf: const {'round', 'square'}) ??
              'round',
          slantedSlots: boolean(lm, 'slantedSlots', at) ?? false,
          fontFamily: str(
            lm,
            'fontFamily',
            at,
            oneOf: PackCore.families.toSet(),
          ),
          accent: str(lm, 'accent', at, oneOf: PackHost.roles),
          buttonRadius: number(lm, 'buttonRadius', at, max: 64),
          filledButtons: boolean(lm, 'filledButtons', at) ?? false,
          upperCase: boolean(lm, 'upperCase', at) ?? false,
          emergencyHeight:
              number(lm, 'emergencyHeight', at, min: 56, max: 112) ?? 56,
          faceLeft: number(lm, 'faceLeft', at, min: 24, max: 96) ?? 96,
        );
        if (lockLayout == 'centre' && lm['faceLeft'] != null) {
          bad('$at.faceLeft', 'The centred lock has its face under the keys.');
        }
      }
    }
    var settings = const PackSettingsLook();
    if (m['settings'] != null) {
      const at = 'host.settings';
      final sm = map(m['settings'], at, const {
        'fontFamily',
        'upperCase',
        'accent',
        'header',
        'radius',
        'slanted',
        'filled',
      });
      if (sm != null) {
        settings = PackSettingsLook(
          fontFamily: str(
            sm,
            'fontFamily',
            at,
            oneOf: PackCore.families.toSet(),
          ),
          upperCase: boolean(sm, 'upperCase', at) ?? false,
          accent: str(sm, 'accent', at, oneOf: PackHost.roles) ?? 'bone',
          header: str(sm, 'header', at, oneOf: PackHost.roles) ?? 'ash',
          radius: number(sm, 'radius', at, max: 64),
          slanted: boolean(sm, 'slanted', at) ?? false,
          filled: boolean(sm, 'filled', at) ?? false,
        );
      }
    }
    String? chromeFamily;
    var chromeUpper = false;
    if (m['chrome'] != null) {
      final cm = map(m['chrome'], 'host.chrome', const {
        'fontFamily',
        'upperCase',
      });
      if (cm != null) {
        chromeFamily = str(
          cm,
          'fontFamily',
          'host.chrome',
          oneOf: PackCore.families.toSet(),
        );
        chromeUpper = boolean(cm, 'upperCase', 'host.chrome') ?? false;
      }
    }
    PackVolumeLook? volume;
    if (m['volume'] != null) {
      const at = 'host.volume';
      final vm = map(
        m['volume'],
        at,
        const {'at', 'fontFamily', 'accent', 'onCharging'},
        required: const {'at'},
      );
      final o = vm == null ? null : point(vm['at'], '$at.at');
      // The meter lies on the dashboard, under the strip: `VolumeLook`'s rule.
      if (o != null &&
          (o.dx < 0 ||
              o.dx + PackCore.volumeMeter.width > 1280 ||
              o.dy < 72 ||
              o.dy + PackCore.volumeMeter.height > 768)) {
        bad(
          '$at.at',
          'The volume meter (${PackCore.volumeMeter.width.toInt()}x${PackCore.volumeMeter.height.toInt()}) lies on the dashboard, under the status strip.',
        );
      } else if (vm != null && o != null) {
        volume = PackVolumeLook(
          o,
          fontFamily: str(
            vm,
            'fontFamily',
            at,
            oneOf: PackCore.families.toSet(),
          ),
          accent: str(vm, 'accent', at, oneOf: PackHost.roles),
          onCharging: boolean(vm, 'onCharging', at) ?? false,
        );
      }
    }
    double? badgeTop;
    var badgeOnCharging = false;
    if (m['badge'] != null) {
      final bm = map(
        m['badge'],
        'host.badge',
        const {'top', 'onCharging'},
        required: const {'top'},
      );
      if (bm != null) {
        badgeTop = number(
          bm,
          'top',
          'host.badge',
          required: true,
          min: 72,
          max: 768 - 40,
        );
        badgeOnCharging = boolean(bm, 'onCharging', 'host.badge') ?? false;
      }
    }
    final noticeAt = m['noticeAt'] == null
        ? null
        : point(m['noticeAt'], 'host.noticeAt');
    final entries = <String>{};
    if (list(m, 'appsEntry', 'host', max: 2) case final l?) {
      for (final (i, e) in l.indexed) {
        if (str(
              {'e': e},
              'e',
              'host.appsEntry[$i]',
              required: true,
              oneOf: PackHost.entries,
            )
            case final s?) {
          entries.add(s);
        }
      }
    }
    var shade = false;
    double radius = 16;
    String? shadeFamily, shadeAccent;
    if (m['shade'] != null) {
      final sm = map(m['shade'], 'host.shade', const {
        'radius',
        'fontFamily',
        'accent',
      });
      if (sm != null) {
        shade = true;
        radius = number(sm, 'radius', 'host.shade', max: 64) ?? 16;
        shadeFamily = str(
          sm,
          'fontFamily',
          'host.shade',
          oneOf: PackCore.families.toSet(),
        );
        shadeAccent = colour(sm, 'accent', 'host.shade', live: false);
      }
    }
    return PackHost(
      statusStrip:
          str(m, 'statusStrip', 'host', oneOf: PackHost.strips) ?? 'top',
      quickControls:
          str(m, 'quickControls', 'host', oneOf: PackHost.pulls) ??
          PackHost.pullFor(
            str(m, 'statusStrip', 'host', oneOf: PackHost.strips) ?? 'top',
          ),
      appsEntry: m.containsKey('appsEntry') ? entries : const {'swipeUp'},
      telltales:
          str(m, 'telltales', 'host', oneOf: PackHost.anchors) ?? 'belowStatus',
      nav: str(m, 'nav', 'host', oneOf: PackHost.navs) ?? 'bar',
      shade: shade,
      shadeRadius: radius,
      shadeFamily: shadeFamily,
      shadeAccent: shadeAccent,
      settingsKey: boolean(m, 'settingsKey', 'host') ?? false,
      slots: slots,
      stripClear: clear,
      stripOnCharging: onCharging,
      lockLayout: lockLayout,
      lockPalette: lockPalette,
      lockPaletteLight: lockPaletteLight,
      lockLook: lockLook,
      settings: settings,
      chromeFamily: chromeFamily,
      chromeUpperCase: chromeUpper,
      volume: volume,
      badgeTop: badgeTop,
      badgeOnCharging: badgeOnCharging,
      noticeAt: noticeAt,
      tourMode: str(m, 'tourMode', 'host', max: 40),
    );
  }

  PackDash? _dash(Object? v, String? ownId) {
    final m = map(v, 'dash', const {'base', 'elements'});
    if (m == null) return null;
    if (m.containsKey('base') == m.containsKey('elements')) {
      bad('dash', 'A dash is "base" or "elements", one of the two.');
      return null;
    }
    if (m.containsKey('base')) {
      final base = str(m, 'base', 'dash', required: true, max: 24);
      if (base == null) return null;
      if (base != 'classic' && !_id.hasMatch(base) ||
          base == ownId ||
          (base != 'classic' && PackCore.builtInIds.contains(base))) {
        bad('dash.base', '"$base" cannot be a base: Classic or another pack.');
        return null;
      }
      return PackBase(base);
    }
    return PackElements(_face(m['elements'], 'dash.elements', PackFace.dash));
  }

  /// A face's element list, with its caps.
  List<PackElement> _face(
    Object? v,
    String at,
    PackFace face, {
    bool slot = false,
  }) {
    if (v is! List) {
      bad(at, 'Expected a list of elements.');
      return const [];
    }
    final ctx = _Face(face)..slot = slot;
    final out = _elements(v, at, ctx, _Nest.top);
    final faceName = slot ? at : at.split('.').first;
    final cap = slot ? PackCore.maxSlotElements : PackCore.maxElements;
    if (ctx.count > cap &&
        !(waived(PackWaiver.fullFace) && ctx.count <= 2 * cap)) {
      refuse(
        PackRule.cap,
        faceName,
        'At most $cap elements ${slot ? 'in a slot' : 'on a face'}; this has ${ctx.count}.',
      );
    }
    if (ctx.labels > PackCore.maxLabels && !waived(PackWaiver.ownWords)) {
      refuse(
        PackRule.cap,
        '$faceName: labels',
        'At most ${PackCore.maxLabels} labels on a face; this has ${ctx.labels}.',
      );
    }
    return out;
  }

  List<PackElement> _elements(
    List<dynamic> l,
    String at,
    _Face ctx,
    _Nest nest, {
    String? inside,
  }) => [
    for (final (i, e) in l.indexed) ?_element(e, '$at[$i]', ctx, nest, inside),
  ];

  PackElement? _element(
    Object? v,
    String at0,
    _Face ctx,
    _Nest nest,
    String? inside,
  ) {
    ctx.count++;
    if (v is! Map<String, dynamic>) {
      bad(at0, 'Expected an element.');
      return null;
    }
    final kind = v['kind'];
    const kinds = {
      'readout',
      'label',
      'arc',
      'bar',
      'segments',
      'path',
      'band',
      'shape',
      'image',
      'control',
      'pages',
      'art',
      'glyph',
      'block',
      'group',
      'classic',
    };
    if (kind is! String || !kinds.contains(kind)) {
      refuse(
        PackRule.unknownKind,
        at0,
        '"$kind" is not an element this OpenDash knows: the pack $_newer.',
      );
      return null;
    }
    final desc = switch (kind) {
      'readout' ||
      'arc' ||
      'bar' ||
      'segments' ||
      'path' ||
      'band' => '$kind ${v['bind']}',
      'label' => 'label "${v['text']}"',
      'shape' => 'shape ${v['shape']}',
      'control' => 'control ${v['name']}',
      'pages' => 'pages ${v['id']}',
      'art' => 'art ${v['name']}',
      'glyph' => 'glyph ${v['name']}',
      'block' => 'block ${v['name']}',
      'classic' => 'Classic part ${v['name']}',
      _ => kind,
    };
    final at = '$at0 ($desc)';
    if (kind == 'classic' &&
        (!fromSystemClassic || packId != 'classic' || nest != _Nest.top)) {
      refuse(
        PackRule.unknownKind,
        at,
        'Classic core parts are only available at the top level of the bundled system pack.',
      );
      return null;
    }
    if (kind == 'group' && (nest == _Nest.control || nest == _Nest.group)) {
      bad(
        at,
        'A group goes on the face or a page, never inside a control or another group.',
      );
      return null;
    }
    if (kind == 'pages' && nest != _Nest.top) {
      bad(
        at,
        'Pages go only on the face itself, never inside pages or a control.',
      );
      return null;
    }
    if ((kind == 'control' || kind == 'art' || kind == 'block') &&
        nest == _Nest.control) {
      bad(at, 'A control holds what it draws, never another control or art.');
      return null;
    }
    if (kind == 'pages' && nest == _Nest.group) {
      bad(at, 'Pages go only on the face itself.');
      return null;
    }
    if (kind == 'art' && nest != _Nest.top) {
      bad(at, 'Art goes only on the face itself.');
      return null;
    }
    if (ctx.slot &&
        !const {
          'readout',
          'label',
          'arc',
          'bar',
          'segments',
          'path',
          'control',
        }.contains(kind)) {
      bad(
        at,
        'A strip slot holds readouts, gauges and the strip\'s keys only.',
      );
      return null;
    }
    if (ctx.slot &&
        kind == 'control' &&
        !PackCore.slotControls.contains(v['name'])) {
      bad(
        at,
        'A strip slot holds only the strip\'s keys: ${PackCore.slotControls.join(', ')}.',
      );
      return null;
    }
    final allowed = {
      ..._common,
      ...switch (kind) {
        'readout' => const {
          'bind',
          'size',
          'family',
          'weight',
          'color',
          'align',
          'tabular',
          'spacing',
          'lineHeight',
          'upperCase',
          'suffix',
          'lines',
          'colorParked',
          'valign',
          'shrink',
          'glow',
        },
        'label' => const {
          'text',
          'size',
          'family',
          'weight',
          'color',
          'align',
          'spacing',
          'lineHeight',
          'suffix',
          'valign',
        },
        'arc' => const {
          'bind',
          'track',
          'fill',
          'fillByLevel',
          'thickness',
          'start',
          'sweep',
          'zones',
          'regenFill',
          'ticks',
        },
        'bar' => const {
          'bind',
          'track',
          'fill',
          'fillByLevel',
          'thickness',
          'axis',
          'zones',
          'regenFill',
        },
        'segments' => const {
          'bind',
          'track',
          'fill',
          'fillByLevel',
          'thickness',
          'axis',
          'count',
          'zones',
          'gap',
          'lean',
          'roundUp',
          'radius',
          'regenFill',
        },
        'glyph' => const {'name', 'color', 'follows', 'glow'},
        'block' => const {'name', 'family', 'slanted', 'accent'},
        'group' => const {'children'},
        'path' => const {
          'bind',
          'track',
          'fill',
          'fillByLevel',
          'thickness',
          'points',
          'zones',
        },
        'band' => const {
          'bind',
          'track',
          'fill',
          'fillByLevel',
          'points',
          'inner',
          'zones',
          'regenFill',
          'ticks',
          'fade',
          'head',
          'glow',
          'rail',
          'flow',
        },
        'shape' => const {
          'shape',
          'fill',
          'stroke',
          'strokeWidth',
          'radius',
          'points',
          'edge',
          'opacity',
          'blur',
          'fade',
          'appearance',
        },
        'image' => const {'asset', 'fit', 'opacity'},
        'control' => const {
          'name',
          'style',
          'child',
          'childOpen',
          'figure',
          'reset',
        },
        'pages' => const {'id', 'children', 'dot', 'names', 'trip'},
        'classic' => const {'name', 'gap'},
        _ => const {'name', 'colors', 'fields'},
      },
    };
    final m = map(v, at, allowed, required: const {'rect'});
    if (m == null) return null;
    final unknownBefore = refusals
        .where((r) => r.rule == PackRule.unknownKey)
        .length;
    final rect = m.containsKey('rect')
        ? this.rect(m['rect'], _join(at, 'rect'))
        : null;
    final whens = <PackWhen>[];
    if (m['when'] != null) {
      final w = m['when'];
      final given = w is List ? w : [w];
      if (given.isEmpty || given.length > 3) {
        bad(
          _join(at, 'when'),
          'One condition, or a list of up to three that must all hold.',
        );
      }
      for (final g in given.take(3)) {
        final one = g is String ? PackWhen.parse(g) : null;
        if (one == null) {
          bad(
            _join(at, 'when'),
            '"$g" is not one of ${PackWhen.kinds.join(', ')}, mode:<MODE>.',
          );
        } else {
          whens.add(one);
        }
      }
    }
    final when = whens.firstOrNull;
    final entrance =
        str(m, 'entrance', at, oneOf: const {'none', 'fade', 'sweep'}) ??
        'none';
    final tag = str(
      m,
      'id',
      at,
      max: 32,
      pattern: RegExp(r'^[a-z][a-z0-9-]{1,31}$'),
    );
    if (tag != null) {
      // One name, one element at a time: two may share it only where they
      // can never show together.
      final mine = [...ctx.inherited, ...whens];
      final others = ctx.tags.putIfAbsent(tag, () => []);
      if (others.any(
        (o) => !o.any((a) => mine.any((b) => PackWhen.apart(a, b))),
      )) {
        bad(_join(at, 'id'), 'Two elements that can show together are "$tag".');
      }
      others.add(mine);
    }
    if (refusals.where((r) => r.rule == PackRule.unknownKey).length >
        unknownBefore) {
      return null;
    }

    String? bind(BindKind want) {
      final b = m['bind'];
      if (b is! String || !packBindings.containsKey(b)) {
        refuse(
          PackRule.unknownBinding,
          _join(at, 'bind'),
          '"$b" is not a readout this OpenDash knows: the pack $_newer.',
        );
        return null;
      }
      final binding = packBindings[b]!;
      if (binding.kind != want) {
        bad(
          _join(at, 'bind'),
          want == BindKind.text
              ? '"$b" is a gauge\'s 0 to 1, not text.'
              : '"$b" is text, not a gauge\'s 0 to 1.',
        );
        return null;
      }
      if (ctx.slot) {
        if (!binding.faces.contains(PackFace.dash) &&
            !(binding.faces.contains(PackFace.charging) &&
                when?.kind == 'charging')) {
          bad(
            _join(at, 'bind'),
            '"$b" is shown in the strip only on the charging face: give it "when": "charging".',
          );
          return null;
        }
      } else if (!binding.faces.contains(ctx.face)) {
        bad(
          _join(at, 'bind'),
          '"$b" is not shown on the ${ctx.face.name} face.',
        );
        return null;
      }
      if (binding.onlyInside != null && binding.onlyInside != inside) {
        bad(
          _join(at, 'bind'),
          '"$b" is drawn only inside a ${binding.onlyInside} control.',
        );
        return null;
      }
      return b;
    }

    double size() =>
        number(m, 'size', at, required: true, min: 1, max: 400) ?? 0;
    String family() =>
        str(m, 'family', at, oneOf: PackCore.families.toSet()) ??
        PackCore.families.first;
    int weight() {
      final w = integer(m, 'weight', at, min: 100, max: 900) ?? 500;
      if (w % 100 != 0) {
        bad(_join(at, 'weight'), 'A weight is a hundred from 100 to 900.');
      }
      return w;
    }

    String align() =>
        str(m, 'align', at, oneOf: const {'left', 'center', 'right'}) ?? 'left';

    String valign() =>
        str(m, 'valign', at, oneOf: const {'top', 'center', 'bottom'}) ??
        'center';

    /// A unit, a word or a figure after the value, on its baseline.
    PackSuffix? one(Object? raw, String sat, int weightOfHost) {
      final sm = map(
        raw,
        sat,
        const {
          'bind',
          'text',
          'size',
          'color',
          'weight',
          'spacing',
          'gap',
          'keep',
          'space',
          'id',
        },
        required: const {'size', 'color'},
      );
      if (sm == null) return null;
      if (sm.containsKey('bind') == sm.containsKey('text')) {
        bad(sat, 'A suffix is a "bind" or a "text", one of the two.');
        return null;
      }
      String? sb, st;
      if (sm.containsKey('bind')) {
        final b = sm['bind'];
        final binding = b is String ? packBindings[b] : null;
        if (binding == null) {
          refuse(
            PackRule.unknownBinding,
            _join(sat, 'bind'),
            '"$b" is not a readout this OpenDash knows: the pack $_newer.',
          );
          return null;
        }
        if (binding.kind != BindKind.text || binding.widest == null) {
          bad(
            _join(sat, 'bind'),
            'A suffix is a unit, a word or a figure, never free text.',
          );
          return null;
        }
        if (!binding.faces.contains(ctx.face) ||
            (binding.onlyInside != null && binding.onlyInside != inside)) {
          bad(_join(sat, 'bind'), '"$b" is not shown here.');
          return null;
        }
        sb = b as String;
      } else {
        st = str(sm, 'text', sat, required: true, max: 6);
        if (st == null || st.isEmpty) return null;
        if (_anyDigit.hasMatch(st)) {
          refuse(
            PackRule.label,
            _join(sat, 'text'),
            'The suffix "$st" has a digit; it may not, so it never reads as a figure.',
          );
          return null;
        }
      }
      final ssize =
          number(sm, 'size', sat, required: true, min: 1, max: 400) ?? 0;
      final sc = colour(sm, 'color', sat, required: true);
      final sw = integer(sm, 'weight', sat, min: 100, max: 900) ?? weightOfHost;
      if (sw % 100 != 0) {
        bad(_join(sat, 'weight'), 'A weight is a hundred from 100 to 900.');
      }
      final ssp = number(sm, 'spacing', sat, min: -10, max: 20) ?? 0;
      final gap = number(sm, 'gap', sat, max: 64) ?? 0;
      if (sc == null) return null;
      return PackSuffix(
        bind: sb,
        text: st,
        size: ssize,
        color: sc,
        weight: sw,
        spacing: ssp,
        gap: gap,
        keep: boolean(sm, 'keep', sat) ?? false,
        space: boolean(sm, 'space', sat) ?? false,
        tag: str(
          sm,
          'id',
          sat,
          max: 32,
          pattern: RegExp(r'^[a-z][a-z0-9-]{1,31}$'),
        ),
      );
    }

    List<PackSuffix> suffix(int weightOfHost) {
      final v = m['suffix'];
      if (v == null) return const [];
      final given = v is List ? v : [v];
      if (given.isEmpty || given.length > 3) {
        bad(_join(at, 'suffix'), 'One suffix, or a list of up to three.');
      }
      return [
        for (final (i, g) in given.take(3).indexed)
          ?one(
            g,
            v is List ? '$at.suffix[$i]' : _join(at, 'suffix'),
            weightOfHost,
          ),
      ];
    }

    double spacing() => number(m, 'spacing', at, min: -10, max: 20) ?? 0;
    double? lineHeight() => number(m, 'lineHeight', at, min: 0.8, max: 2);

    /// Points [x, y] inside the element's rect, 2 or 3 at least.
    List<Offset> points(int least, {String key = 'points'}) {
      final out = <Offset>[];
      if (list(m, key, at, max: PackCore.maxPolyPoints, required: true)
          case final pl?) {
        for (final (i, p) in pl.indexed) {
          if (p is! List ||
              p.length != 2 ||
              p.any((n) => n is! num || !n.isFinite)) {
            bad(
              '$at.$key[$i]',
              'A point is [x, y] inside the element\'s rect.',
            );
            continue;
          }
          final o = Offset((p[0] as num).toDouble(), (p[1] as num).toDouble());
          if (rect != null &&
              !(Offset.zero & rect.size).inflate(0.01).contains(o)) {
            bad(
              '$at.$key[$i]',
              'A point is [x, y] inside the element\'s rect.',
            );
            continue;
          }
          out.add(o);
        }
        if (pl.length < least) {
          bad(
            _join(at, key),
            'At least $least points, up to ${PackCore.maxPolyPoints}.',
          );
        }
      }
      return out;
    }

    switch (kind) {
      case 'readout':
        final b = bind(BindKind.text);
        final s = size(), f = family(), w = weight(), a = align();
        final c = colour(m, 'color', at, required: true);
        final tab = boolean(m, 'tabular', at) ?? true;
        final sp = spacing(),
            lh = lineHeight(),
            upper = boolean(m, 'upperCase', at) ?? false;
        final sfx = suffix(w);
        final lines = integer(m, 'lines', at, min: 1, max: 2) ?? 1;
        final parked = colour(m, 'colorParked', at, live: false);
        if (b == null || c == null || rect == null) return null;
        if (lines > 1 && packBindings[b]!.widest != null) {
          bad(
            _join(at, 'lines'),
            'Only free text (an instruction, a title) runs onto a second line.',
          );
        }
        if (lines > 1 && sfx.isNotEmpty) {
          bad(_join(at, 'suffix'), 'Text on two lines has no suffix.');
        }
        if (parked != null && b != 'hero.text') {
          bad(_join(at, 'colorParked'), 'Only the speed (hero.text) reads P.');
        }
        return PackReadout(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          bind: b,
          size: s,
          family: f,
          weight: w,
          color: c,
          align: a,
          tabular: tab,
          spacing: sp,
          lineHeight: lh,
          upperCase: upper,
          suffix: sfx,
          lines: lines,
          colorParked: parked,
          valign: valign(),
          shrink: boolean(m, 'shrink', at) ?? false,
          glow: number(m, 'glow', at, max: 32) ?? 0,
        );
      case 'label':
        ctx.labels++;
        final t = m['text'];
        if (t is! String || t.isEmpty) {
          bad(_join(at, 'text'), 'A label needs its word.');
          return null;
        }
        if (_unsafe.hasMatch(t)) {
          bad(_join(at, 'text'), 'Holds a control or direction character.');
          return null;
        }
        if (t.runes.length > PackCore.maxLabelChars &&
            !waived(PackWaiver.ownWords)) {
          refuse(
            PackRule.label,
            _join(at, 'text'),
            'A label is at most ${PackCore.maxLabelChars} characters; "$t" has ${t.runes.length}.',
          );
          return null;
        }
        if (_anyDigit.hasMatch(t) && !waived(PackWaiver.ownWords)) {
          refuse(
            PackRule.label,
            _join(at, 'text'),
            'The label "$t" has a digit; a label may not, so it never reads as a figure.',
          );
          return null;
        }
        final s = size(),
            f = family(),
            w = weight(),
            a = align(),
            sp = spacing(),
            lh = lineHeight();
        final c = colour(m, 'color', at, required: true);
        final sfx = suffix(w);
        if (c == null || rect == null) return null;
        return PackLabel(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          text: t,
          size: s,
          family: f,
          weight: w,
          color: c,
          align: a,
          spacing: sp,
          lineHeight: lh,
          suffix: sfx,
          valign: valign(),
        );
      case 'arc' || 'bar' || 'segments' || 'path' || 'band':
        final b = bind(BindKind.fraction);
        final track = colour(m, 'track', at);
        final byLevel = boolean(m, 'fillByLevel', at) ?? false;
        final fill = colour(m, 'fill', at, required: !byLevel) ?? 'accent';
        final thickness = number(m, 'thickness', at, min: 1, max: 200) ?? 12;
        final start = number(m, 'start', at, min: -360, max: 360) ?? 135;
        final sweep = number(m, 'sweep', at, min: 1, max: 360) ?? 270;
        final axis =
            str(m, 'axis', at, oneOf: const {'horizontal', 'vertical'}) ??
            'horizontal';
        final count = integer(m, 'count', at, min: 2, max: 40) ?? 10;
        final gap = number(m, 'gap', at, max: 40) ?? 4;
        final lean = number(m, 'lean', at, max: 0.5) ?? 0;
        final pts = kind == 'path' || kind == 'band'
            ? points(2)
            : const <Offset>[];
        final inner = kind == 'band'
            ? points(2, key: 'inner')
            : const <Offset>[];
        if (kind == 'band' && inner.length != pts.length) {
          bad(
            _join(at, 'inner'),
            'A band\'s inner edge has as many points as its outer one.',
          );
        }
        var fade = const [1.0, 1.0];
        if ((kind == 'band' ? list(m, 'fade', at, max: 2) : null)
            case final fl?) {
          if (fl.length != 2 || fl.any((x) => x is! num || x < 0 || x > 1)) {
            bad(
              _join(at, 'fade'),
              'Two opacities, 0 to 1: at the foot and at the value.',
            );
          } else {
            fade = [for (final x in fl) (x as num).toDouble()];
          }
        }
        final head = kind == 'band' ? colour(m, 'head', at) : null;
        final rail = kind == 'band' ? colour(m, 'rail', at) : null;
        final glow = kind == 'band' ? number(m, 'glow', at, max: 32) ?? 0 : 0.0;
        final flow = kind == 'band' && (boolean(m, 'flow', at) ?? false);
        if (flow && m['bind'] != 'charging.level') {
          bad(
            _join(at, 'flow'),
            'Only a band of the charge (charging.level) runs while the charge goes in.',
          );
        }
        final zones = <PackZone>[];
        if (list(m, 'zones', at, max: 4) case final zl?) {
          var last = 0.0;
          for (final (i, z) in zl.indexed) {
            final zat = '$at.zones[$i]';
            final zm = map(
              z,
              zat,
              const {'from', 'fill'},
              required: const {'from', 'fill'},
            );
            if (zm == null) continue;
            final from = number(zm, 'from', zat, required: true, max: 1);
            final redline = zm['fill'] == packRedline;
            if (redline &&
                (m['bind'] != 'power.fraction' || (from ?? 0) < 0.8)) {
              bad(
                _join(zat, 'fill'),
                'The redline is the last fifth of a power gauge (power.fraction, from 0.8 or more).',
              );
            }
            final zf = redline
                ? packRedline
                : colour(zm, 'fill', zat, required: true);
            if (from != null && from <= last && i > 0) {
              bad(
                _join(zat, 'from'),
                'Zones go along the gauge: each starts after the one before.',
              );
            }
            if (from != null) last = from;
            if (from != null && zf != null) zones.add(PackZone(from, zf));
          }
          if (byLevel && zones.isNotEmpty) {
            bad(
              _join(at, 'zones'),
              'A gauge filled by its level has no zones: the level\'s colour is core\'s.',
            );
          }
        }
        final roundUp = boolean(m, 'roundUp', at) ?? false;
        final segRadius = number(m, 'radius', at, max: 40) ?? 0;
        final regenFill = colour(m, 'regenFill', at, live: false);
        if (regenFill != null && b != null && b != 'power.fraction') {
          bad(
            _join(at, 'regenFill'),
            'Only power (power.fraction) goes back in.',
          );
        }
        PackTicks? ticks;
        if (m['ticks'] != null) {
          final tat = _join(at, 'ticks');
          final tm = map(
            m['ticks'],
            tat,
            const {
              'count',
              'minor',
              'color',
              'length',
              'numerals',
              'size',
              'family',
              'numeralColor',
              'inset',
              'step',
              'every',
              'width',
              'weight',
            },
            required: const {'color'},
          );
          if (tm != null) {
            if (kind != 'arc' && kind != 'band') {
              bad(tat, 'Only an arc or a band has a scale.');
            }
            final scaled = PackTicks.scaled.contains(b);
            if (b != null &&
                !scaled &&
                (tm['numerals'] == true || tm['step'] != null)) {
              bad(
                tat,
                'Only a binding with a scale (${PackTicks.scaled.join(', ')}) has numerals or a step core can count.',
              );
            }
            if (tm['count'] == null && tm['step'] == null) {
              bad(tat, 'Ticks need a count or a step.');
            }
            final tc = colour(tm, 'color', tat, required: true, live: false);
            final nc = colour(tm, 'numeralColor', tat, live: false);
            if (tc != null) {
              ticks = PackTicks(
                count: integer(tm, 'count', tat, min: 2, max: 12) ?? 4,
                step: integer(tm, 'step', tat, min: 1, max: 100),
                every: integer(tm, 'every', tat, min: 1, max: 10) ?? 2,
                width: number(tm, 'width', tat, min: 0.5, max: 8) ?? 3,
                weight:
                    ((integer(tm, 'weight', tat, min: 100, max: 900) ?? 500) ~/
                        100) *
                    100,
                minor: integer(tm, 'minor', tat, max: 9) ?? 0,
                color: tc,
                length: number(tm, 'length', tat, min: 2, max: 40) ?? 10,
                numerals: boolean(tm, 'numerals', tat) ?? false,
                size: number(tm, 'size', tat, min: 1, max: 80) ?? 20,
                family:
                    str(tm, 'family', tat, oneOf: PackCore.families.toSet()) ??
                    PackCore.families.first,
                numeralColor: nc ?? tc,
                inset: number(tm, 'inset', tat, max: 120) ?? 0,
              );
            }
          }
        }
        if (b == null || rect == null) return null;
        return PackGauge(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          roundUp: roundUp,
          radius: segRadius,
          regenFill: regenFill,
          ticks: ticks,
          inner: inner,
          fade: fade,
          head: head,
          glow: glow,
          rail: rail,
          flow: flow,
          kind: kind,
          bind: b,
          track: track,
          fill: fill,
          fillByLevel: byLevel,
          thickness: thickness,
          start: start,
          sweep: sweep,
          axis: axis,
          count: count,
          zones: zones,
          gap: gap,
          lean: lean,
          points: pts,
        );
      case 'shape':
        final shape = str(
          m,
          'shape',
          at,
          required: true,
          oneOf: const {'rect', 'rrect', 'circle', 'line', 'poly'},
        );
        final fill = colour(m, 'fill', at), stroke = colour(m, 'stroke', at);
        final strokeWidth =
            number(m, 'strokeWidth', at, min: 0, max: 64) ??
            (stroke == null ? 0 : 2);
        final radius = number(m, 'radius', at, max: 400) ?? 0;
        final points = <Offset>[];
        if (shape == 'poly') {
          if (list(m, 'points', at, max: PackCore.maxPolyPoints, required: true)
              case final pl?) {
            for (final (i, p) in pl.indexed) {
              if (p is! List ||
                  p.length != 2 ||
                  p.any((n) => n is! num || !n.isFinite)) {
                bad(
                  '$at.points[$i]',
                  'A point is [x, y] inside the shape\'s rect.',
                );
                continue;
              }
              final o = Offset(
                (p[0] as num).toDouble(),
                (p[1] as num).toDouble(),
              );
              if (rect != null &&
                  !(Offset.zero & rect.size).inflate(0.01).contains(o)) {
                bad(
                  '$at.points[$i]',
                  'A point is [x, y] inside the shape\'s rect.',
                );
                continue;
              }
              points.add(o);
            }
            if (pl.length < 3) {
              bad(
                _join(at, 'points'),
                'A poly has 3 to ${PackCore.maxPolyPoints} points.',
              );
            }
          }
        } else if (m.containsKey('points')) {
          bad(_join(at, 'points'), 'Only a poly has points.');
        }
        final edge = colour(m, 'edge', at);
        if (edge != null && shape != 'rect' && shape != 'rrect') {
          bad(_join(at, 'edge'), 'Only a rect or an rrect has an edge.');
        }
        if (fill == null && stroke == null) {
          bad(at, 'A shape is filled, stroked or both.');
        }
        final opacity = number(m, 'opacity', at, min: 0.05, max: 1) ?? 1;
        final blur = number(m, 'blur', at, max: 24) ?? 0;
        final appearance = str(
          m,
          'appearance',
          at,
          oneOf: const {'dark', 'light'},
        );
        PackFade? fade;
        if (m['fade'] != null) {
          final fat = _join(at, 'fade');
          final fm = map(
            m['fade'],
            fat,
            const {'to', 'opacity', 'stops'},
            required: const {'to', 'opacity'},
          );
          if (fm != null) {
            final to = str(
              fm,
              'to',
              fat,
              required: true,
              oneOf: const {'top', 'bottom', 'left', 'right'},
            );
            List<double>? unit(String k) {
              final l = list(fm, k, fat, max: 4);
              if (l == null) return null;
              if (l.length < 2 || l.any((x) => x is! num || x < 0 || x > 1)) {
                bad(_join(fat, k), 'Two to four numbers, 0 to 1.');
                return null;
              }
              return [for (final x in l) (x as num).toDouble()];
            }

            final op = unit('opacity'), st = unit('stops');
            if (op != null && st != null && st.length != op.length) {
              bad(_join(fat, 'stops'), 'One stop for each opacity.');
            }
            if (to != null && op != null) {
              fade = PackFade(
                to,
                op,
                st ?? [for (var i = 0; i < op.length; i++) i / (op.length - 1)],
              );
            }
          }
        }
        if (shape == null || rect == null) return null;
        return PackShape(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          shape: shape,
          fill: fill,
          stroke: stroke,
          strokeWidth: strokeWidth,
          radius: radius,
          points: points,
          edge: edge,
          opacity: opacity,
          blur: blur,
          fade: fade,
          appearance: appearance,
        );
      case 'image':
        final a = asset(m, 'asset', at, required: true);
        final fit =
            str(m, 'fit', at, oneOf: const {'cover', 'contain', 'fill'}) ??
            'cover';
        final opacity = number(m, 'opacity', at, max: 1) ?? 1;
        if (a == null || rect == null) return null;
        return PackImageElement(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          asset: a,
          fit: fit,
          opacity: opacity,
        );
      case 'classic':
        final name = str(
          m,
          'name',
          at,
          required: true,
          oneOf: PackClassic.names,
        );
        final gap = number(m, 'gap', at, max: 80) ?? 12;
        if (name != 'leftKeys' && m.containsKey('gap')) {
          bad(_join(at, 'gap'), 'Only Classic leftKeys has a gap.');
        }
        if (name == null || rect == null) return null;
        return PackClassic(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          name: name,
          gap: gap,
        );
      case 'control':
        final name = m['name'];
        if (name is! String || !PackCore.controlFloors.containsKey(name)) {
          refuse(
            PackRule.unknownKind,
            _join(at, 'name'),
            '"$name" is not a control this OpenDash knows: the pack $_newer.',
          );
          return null;
        }
        final style = <String, Object>{};
        if (m['style'] != null) {
          final sm = map(m['style'], _join(at, 'style'), _styleKeys);
          if (sm != null) {
            for (final k in const ['fill', 'foreground', 'border']) {
              if (colour(sm, k, _join(at, 'style')) case final c?) style[k] = c;
            }
            if (number(sm, 'radius', _join(at, 'style'), max: 400)
                case final r?) {
              style['radius'] = r;
            }
            if (number(sm, 'labelSize', _join(at, 'style'), min: 1, max: 400)
                case final s?) {
              style['labelSize'] = s;
            }
            if (str(
                  sm,
                  'fontFamily',
                  _join(at, 'style'),
                  oneOf: PackCore.families.toSet(),
                )
                case final f?) {
              style['fontFamily'] = f;
            }
            for (final k in const ['upperCase', 'onGround']) {
              if (boolean(sm, k, _join(at, 'style')) case final b?) {
                style[k] = b;
              }
            }
            if (sm['flow'] != null) {
              if (name != 'trip') {
                bad(
                  _join(at, 'style.flow'),
                  'Only the trip lays its figure and its reset mark in a row.',
                );
              } else if (str(
                    sm,
                    'flow',
                    _join(at, 'style'),
                    oneOf: const {'left', 'center'},
                  )
                  case final f?) {
                style['flow'] = f;
              }
            }
            if (sm['rowShape'] != null) {
              if (name != 'modePicker') {
                bad(
                  _join(at, 'style.rowShape'),
                  'Only the mode picker has rows.',
                );
              } else if (str(
                    sm,
                    'rowShape',
                    _join(at, 'style'),
                    oneOf: const {'rounded', 'slanted'},
                  )
                  case final r?) {
                style['rowShape'] = r;
              }
            }
            if (sm['primary'] != null) {
              final pat = _join(at, 'style.primary');
              if (name != 'mediaTransport') {
                bad(pat, 'Only the media keys have a primary key.');
              } else if (map(sm['primary'], pat, _primaryKeys) case final pm?) {
                final primary = <String, Object>{};
                for (final k in const ['fill', 'foreground', 'border']) {
                  if (colour(pm, k, pat) case final c?) primary[k] = c;
                }
                if (number(pm, 'radius', pat, max: 400) case final r?) {
                  primary['radius'] = r;
                }
                style['primary'] = primary;
              }
            }
          }
        }
        List<PackElement> inner(String key, {required bool allowed}) {
          if (m[key] == null) return const [];
          if (!allowed) {
            bad(_join(at, key), 'A $name control holds no "$key".');
            return const [];
          }
          final l = m[key];
          if (l is! List) {
            bad(_join(at, key), 'Expected a list of elements.');
            return const [];
          }
          final outer = ctx.inherited;
          ctx.inherited = [...outer, ...whens];
          final held = _elements(
            l,
            _join(at, key),
            ctx,
            _Nest.control,
            inside: name,
          );
          ctx.inherited = outer;
          return held;
        }

        final child = inner('child', allowed: _wrapping.contains(name));
        final childOpen = inner('childOpen', allowed: name == 'modeBadge');
        final figure = inner('figure', allowed: name == 'trip');
        final reset = inner('reset', allowed: name == 'trip');
        if (rect == null) return null;
        return PackControl(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          name: name,
          style: style,
          child: child,
          childOpen: childOpen,
          figure: figure,
          reset: reset,
        );
      case 'pages':
        final id = str(m, 'id', at, required: true, max: 24, pattern: _key);
        final dm = m['dot'] == null
            ? <String, dynamic>{}
            : map(m['dot'], _join(at, 'dot'), const {
                'active',
                'idle',
                'shape',
              });
        final active = dm == null
            ? null
            : colour(dm, 'active', _join(at, 'dot'));
        final idle = dm == null ? null : colour(dm, 'idle', _join(at, 'dot'));
        final shape = dm == null
            ? null
            : str(dm, 'shape', _join(at, 'dot'), oneOf: const {'dot', 'dash'});
        final names = <String>[];
        if (list(m, 'names', at, max: PackCore.maxPages) case final nl?) {
          for (final (i, n) in nl.indexed) {
            if (str(
                  {'n': n},
                  'n',
                  '$at.names[$i]',
                  required: true,
                  max: 16,
                  pattern: RegExp(r'^[a-z][a-z ]{1,15}$'),
                )
                case final w?) {
              names.add(w);
            }
          }
        }
        final trip = integer(m, 'trip', at, max: PackCore.maxPages - 1);
        final pl = list(
          m,
          'children',
          at,
          max: PackCore.maxPages,
          required: true,
        );
        if (pl != null && m['names'] != null && names.length != pl.length) {
          bad(_join(at, 'names'), 'One name for each page.');
        }
        if (pl != null && trip != null && trip >= pl.length) {
          bad(_join(at, 'trip'), 'Not one of the pages.');
        }
        final pages = <List<PackElement>>[];
        if (pl != null) {
          for (final (i, p) in pl.indexed) {
            if (p is! List) {
              bad('$at.children[$i]', 'A page is a list of elements.');
              continue;
            }
            pages.add(_elements(p, '$at.children[$i]', ctx, _Nest.pages));
          }
        }
        if (id == null || rect == null || pl == null) return null;
        return PackPages(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          id: id,
          pages: pages,
          dotActive: active ?? 'bone',
          dotIdle: idle ?? 'slate',
          dotShape: shape ?? 'dot',
          names: names,
          trip: trip,
        );
      case 'group':
        final gl = m['children'];
        if (gl is! List || gl.isEmpty) {
          bad(_join(at, 'children'), 'A group holds its elements.');
          return null;
        }
        final outer = ctx.inherited;
        ctx.inherited = [...outer, ...whens];
        final held = _elements(
          gl,
          _join(at, 'children'),
          ctx,
          _Nest.group,
          inside: inside,
        );
        ctx.inherited = outer;
        if (rect == null) return null;
        return PackGroup(at, rect, whens, entrance, tag: tag, children: held);
      case 'glyph':
        final name = m['name'];
        if (name is! String || !PackGlyph.names.contains(name)) {
          refuse(
            PackRule.unknownKind,
            _join(at, 'name'),
            '"$name" is not a glyph this OpenDash knows: the pack $_newer.',
          );
          return null;
        }
        final c = colour(m, 'color', at, required: true);
        String? follows;
        if (m['follows'] != null) {
          final f = m['follows'];
          final binding = f is String ? packBindings[f] : null;
          if (binding == null) {
            refuse(
              PackRule.unknownBinding,
              _join(at, 'follows'),
              '"$f" is not a readout this OpenDash knows: the pack $_newer.',
            );
            return null;
          }
          if (binding.kind != BindKind.text ||
              !binding.faces.contains(ctx.face) ||
              binding.onlyInside != null) {
            bad(
              _join(at, 'follows'),
              '"$f" is not text shown on the ${ctx.face.name} face.',
            );
            return null;
          }
          follows = f as String;
        }
        if (c == null || rect == null) return null;
        return PackGlyph(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          name: name,
          color: c,
          follows: follows,
          glow: number(m, 'glow', at, max: 32) ?? 0,
        );
      case 'block':
        final name = m['name'];
        if (name is! String || !PackBlock.names.contains(name)) {
          refuse(
            PackRule.unknownKind,
            _join(at, 'name'),
            '"$name" is not a list this OpenDash knows: the pack $_newer.',
          );
          return null;
        }
        if (PackBlock.dashNames.contains(name) != (ctx.face == PackFace.dash) ||
            ctx.face == PackFace.lock) {
          bad(
            _join(at, 'name'),
            '"$name" is not shown on the ${ctx.face.name} face.',
          );
          return null;
        }
        final f = family();
        final accent = colour(m, 'accent', at, live: false) ?? 'bone';
        final slanted = boolean(m, 'slanted', at) ?? false;
        if (rect == null) return null;
        return PackBlock(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          name: name,
          family: f,
          slanted: slanted,
          accent: accent,
        );
      default:
        final name = m['name'];
        if (name is! String || !PackArt.names.contains(name)) {
          refuse(
            PackRule.unknownKind,
            _join(at, 'name'),
            '"$name" is not an art this OpenDash knows: the pack $_newer.',
          );
          return null;
        }
        final colors = <String>[];
        if (list(m, 'colors', at, max: 4) case final cl?) {
          for (final (i, c) in cl.indexed) {
            if (colour({'c': c}, 'c', '$at.colors[$i]', required: true)
                case final s?) {
              colors.add(s);
            }
          }
        }
        final fields =
            str(m, 'fields', at, oneOf: const {'readouts', 'art'}) ??
            'readouts';
        if (fields == 'art' && !waived(PackWaiver.artOwnFields)) {
          bad(
            _join(at, 'fields'),
            'Art keeps every readout clear: only "readouts".',
          );
        }
        if (rect == null) return null;
        return PackArt(
          at,
          rect,
          whens,
          entrance,
          tag: tag,
          name: name,
          colors: colors,
          ownFields: fields == 'art',
        );
    }
  }
}

enum _Nest { top, pages, control, group }

class _Face {
  _Face(this.face);
  final PackFace face;
  int count = 0;
  int labels = 0;

  /// A slot of the status strip, which holds less than a face.
  bool slot = false;

  /// Each element's name on this face, with the conditions it shows under,
  /// and the conditions of what holds the element being read.
  final tags = <String, List<List<PackWhen>>>{};
  List<PackWhen> inherited = const [];
}

String _join(String where, String key) => where.isEmpty ? key : '$where.$key';
