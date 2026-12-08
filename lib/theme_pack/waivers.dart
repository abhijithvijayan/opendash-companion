// Copied from OpenDash's lib/theme_pack/waivers.dart by tool/theme_pack_sync.dart. Do not edit.
/// Rules of the pack check a bundled pack may be let off, each by name and
/// with its reason. A bundled pack ports a theme riders already use: it is
/// checked when OpenDash is built and runs through every conformance test
/// as that theme (layout, extremes, safety on top, pixel contrast on the
/// drawn frame), so where the theme itself does what a rule forbids, the
/// pack keeps the theme's place rather than move it. The gallery's copy of
/// a built-in theme, proven by a verified index, is let off the same. Any
/// other installed pack is let off nothing. Listed in `test/theme_pack/waivers_test.dart`.
enum PackWaiver {
  /// The speed or the mode badge starts above y 216, where core's banner
  /// and call bar reach. The themes stood there before the rule: the
  /// banner covers the top of the speed's box, not its digits, and
  /// `safety_on_top_test.dart` holds the speed readable under each.
  mustHaveInBannerReach('the speed and the mode badge start where the theme put them, in the banner\'s reach'),

  /// The line under the speed says what the scooter is doing (READY,
  /// CRUISE) in the unit's place, as the Motion themes always have.
  stateWordForUnit('the state word takes the unit\'s place under the speed'),

  /// The art keeps the Motion layout's own fields clear at its own
  /// strength, as the code themes drew it, instead of veiling every
  /// readout's rect; pixel contrast is measured on the drawn frame.
  artOwnFields('the art keeps its own fields clear, not every readout\'s rect'),

  /// A figure with its unit, or the mode's word, is drawn at the theme's
  /// size in the theme's room and shrinks if a wider reading ever comes (a
  /// six-figure trip in miles, a rider's own mode name), as the theme's
  /// did; `extremes_test.dart` holds that nothing is cut.
  shrinksToFit('text is sized as the theme sized it and shrinks to fit a wider reading'),

  /// While a route runs and the panel is off its battery page, the turn
  /// has the trip's row and the battery is on that page alone, as on the
  /// theme.
  batteryOnItsPage('while navigating, the battery is on the panel\'s battery page only'),

  /// The bottom keys end at y 752, 4 px into the band the Apps handle is
  /// drawn in (748 on), as the Motion themes' keys always have.
  keysToTheAppsHandle('the bottom keys reach 4 px into the Apps handle\'s band'),

  /// The open mode picker is given the room the theme gave it (four rows
  /// of 80); core never draws a row under 80, and a fifth runs past it.
  pickerRoom('the open mode picker has the theme\'s room, four rows'),

  /// More than 80 elements on a face: a whole theme with its pages, held
  /// by `frame_cost_test.dart` as the theme it ports.
  fullFace('more than 80 elements on a face'),

  /// More than 16 labels on a face, a label over 12 characters, or one
  /// with a digit ("80% AT"): the theme's own words, read by the owner.
  ownWords('the theme\'s own words: more labels, longer, or with a digit');

  const PackWaiver(this.reason);
  final String reason;
}

/// Which bundled pack is let off what. Nothing here is read for a pack
/// that was not parsed as bundled.
const bundledWaivers = <String, Set<PackWaiver>>{
  'apex': {PackWaiver.mustHaveInBannerReach, PackWaiver.ownWords, PackWaiver.pickerRoom, PackWaiver.fullFace, PackWaiver.shrinksToFit, PackWaiver.batteryOnItsPage},
  'pulse': _motion,
  'ember': _motion,
  'blades': _motion,
  'ribbon': _motion,
  'terrain': _motion,
  'cockpit': {PackWaiver.mustHaveInBannerReach, PackWaiver.shrinksToFit, PackWaiver.keysToTheAppsHandle},
};

/// For the waivers' own test, which takes them away one at a time: stands
/// in for [bundledWaivers] while set.
Map<String, Set<PackWaiver>>? debugWaivers;

/// What the bundled pack [id] is let off.
Set<PackWaiver> waiversOf(String? id) => (debugWaivers ?? bundledWaivers)[id] ?? const {};

const _motion = {
  PackWaiver.mustHaveInBannerReach,
  PackWaiver.stateWordForUnit,
  PackWaiver.artOwnFields,
  PackWaiver.shrinksToFit,
  PackWaiver.keysToTheAppsHandle,
  PackWaiver.pickerRoom,
};
