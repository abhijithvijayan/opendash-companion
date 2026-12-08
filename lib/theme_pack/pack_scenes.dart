// Copied from OpenDash's lib/theme_pack/pack_scenes.dart by tool/theme_pack_sync.dart. Do not edit.
enum PackFace { dash, charging, lock }

/// When an element shows. One condition, never combined.
class PackWhen {
  const PackWhen._(this.kind, [this.mode]);
  final String kind;

  /// For `mode:<name>`: the mode's name as the scooter says it (ECO, NORMAL, SPORT, HYPER, DIY).
  final String? mode;

  static const kinds = {
    'parked', 'riding', 'navActive', 'navIdle', 'mediaHasTrack', 'mediaNone', 'charging', //
    'batteryAside', 'batteryAsideOff', 'tempsAll', 'tempsOne', 'tempsHeat', 'tempsCalm', 'chargeBelow80', 'chargeTimed', 'chargeFull', 'chargeIdle', 'lockCharging', 'shortcutSet', 'shortcutNone', 'heroSpeed', 'heroLetter', 'todayRated', 'todayUnrated',
  };

  /// Conditions of which only one holds at a time, in every scene: two
  /// elements that wait for different ones of a set are never drawn
  /// together. The battery aside shows while the pack's pages are off their
  /// `battery` page; the temperatures are one figure or all four, by the
  /// rider's tap; a charge is under 80 % with both times known, timed to
  /// full, full, or neither; the rider has a shortcut key or none; the
  /// speed reads a number (`heroSpeed`) or a letter, P, R or H; today's
  /// efficiency is known (`todayRated`) or not yet.
  static const exclusive = [
    {'navActive', 'navIdle'},
    {'mediaHasTrack', 'mediaNone'},
    {'batteryAside', 'batteryAsideOff'},
    {'tempsAll', 'tempsOne'},
    {'tempsHeat', 'tempsCalm'},
    {'chargeBelow80', 'chargeTimed', 'chargeFull', 'chargeIdle'},
    {'shortcutSet', 'shortcutNone'},
    {'heroSpeed', 'heroLetter'},
    {'todayRated', 'todayUnrated'},
  ];

  /// Whether [a] and [b] can never hold together.
  static bool apart(PackWhen a, PackWhen b) => a.kind != b.kind && exclusive.any((set) => set.contains(a.kind) && set.contains(b.kind));
  static const modes = {'ECO', 'NORMAL', 'SPORT', 'HYPER', 'DIY'};

  /// Null when [text] is not one of the closed set.
  static PackWhen? parse(String text) {
    if (kinds.contains(text)) return PackWhen._(text);
    if (text.startsWith('mode:') && modes.contains(text.substring(5))) return PackWhen._('mode', text.substring(5));
    return null;
  }

  @override
  String toString() => mode == null ? kind : 'mode:$mode';
}

/// The scenes a pack is checked in.
enum PackScene {
  parked(PackFace.dash),
  riding(PackFace.dash, moving: true),
  ridingAlert(PackFace.dash, moving: true, alert: true),
  callBar(PackFace.dash, moving: true, call: true),
  navActive(PackFace.dash, moving: true, nav: true),
  mediaPlaying(PackFace.dash, moving: true, media: true),
  // Moving, navigating and playing come in any mix: two elements that each
  // wait for one of them are held apart where both can show.
  parkedNav(PackFace.dash, nav: true),
  parkedMedia(PackFace.dash, media: true),
  parkedNavMedia(PackFace.dash, nav: true, media: true),
  ridingNavMedia(PackFace.dash, moving: true, nav: true, media: true),
  charging(PackFace.charging),
  lock(PackFace.lock);

  const PackScene(this.face, {this.moving = false, this.alert = false, this.call = false, this.nav = false, this.media = false});
  final PackFace face;
  final bool moving, alert, call, nav, media;

  /// How far core's banner and call bar push down from the top band.
  double get shift => (alert ? 88.0 : 0) + (call ? 56.0 : 0);

  /// Whether an element with [when] is drawn in this scene. Every mode is
  /// possible in every dash scene, so `mode:` shows in all of them and two
  /// elements of different modes are kept apart by the overlap rule.
  bool shows(PackWhen? when) => switch (when?.kind) {
        null => true,
        'parked' => face == PackFace.dash && !moving,
        'riding' => moving,
        'navActive' => nav,
        'navIdle' => face == PackFace.dash && !nav,
        'mediaHasTrack' => media,
        'mediaNone' => face == PackFace.dash && !media,
        'charging' => face == PackFace.charging,
        'mode' => face == PackFace.dash,
        'batteryAside' || 'batteryAsideOff' || 'tempsAll' || 'tempsOne' || 'tempsHeat' || 'tempsCalm' || 'heroSpeed' || 'heroLetter' || 'todayRated' || 'todayUnrated' => face == PackFace.dash,
        'chargeBelow80' || 'chargeTimed' || 'chargeFull' || 'chargeIdle' => face == PackFace.charging,
        'lockCharging' => face == PackFace.lock,
        'shortcutSet' || 'shortcutNone' => face != PackFace.lock,
        _ => false,
      };
}
