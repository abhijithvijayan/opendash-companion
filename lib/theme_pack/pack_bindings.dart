// Copied from OpenDash's lib/theme_pack/pack_bindings.dart by tool/theme_pack_sync.dart. Do not edit.
import 'pack_scenes.dart';

enum BindKind { text, fraction }

/// One readout a pack may draw, by name. Core formats it, colours its states
/// and rebuilds it; a pack can only place it.
class PackBinding {
  const PackBinding(this.kind, this.faces,
      {this.widest, this.figure = false, this.stateColoured = false, this.onlyInside, this.roles = const [], this.shrinks = false});
  final BindKind kind;
  final Set<PackFace> faces;

  /// The widest reading, in the widest unit; null for free text (a name, a
  /// title, an instruction), which core draws on one line with an ellipsis.
  final String? widest;

  /// Digits read on the move: held to the riding figure floor.
  final bool figure;

  /// Core may draw it in warning, critical or ash whatever the pack says.
  final bool stateColoured;

  /// The palette's colours core may also draw it in, by name (`accent`:
  /// each mode's): what says its state, held to the same floors.
  final List<String> roles;

  /// The control a binding is drawn inside, and nowhere else: the kit has no
  /// tap-less form of the trip or the temperatures.
  final String? onlyInside;

  /// [widest] may be drawn smaller to fit its rect, as core draws any text
  /// that is not free (`PackFace`, a scale-down fit), so long as it stays
  /// at or above the text floor. The mode slot's SMART PARK (0.6.0-beta.28)
  /// is wider than the CHARGING packs were made for; held to the full size
  /// it set aside every pack the companion had made.
  final bool shrinks;
}

const _dash = {PackFace.dash, PackFace.charging};
const _charging = {PackFace.charging};
const _lock = {PackFace.lock};

PackBinding _t(String? widest,
        {Set<PackFace> faces = _dash,
        bool figure = false,
        bool state = false,
        String? inside,
        List<String> roles = const [],
        bool shrinks = false}) =>
    PackBinding(BindKind.text, faces,
        widest: widest, figure: figure, stateColoured: state, onlyInside: inside, roles: roles, shrinks: shrinks);
PackBinding _f({Set<PackFace> faces = _dash}) => PackBinding(BindKind.fraction, faces);

/// Every readout a pack may bind. Held to `readouts.dart` by
/// `test/theme_pack/pack_bindings_test.dart`.
final packBindings = <String, PackBinding>{
  'hero.text': _t('199', figure: true, state: true),
  'hero.speed': _t('199', figure: true, state: true),
  'hero.unit': _t('KM/H'),
  'hero.word': _t('PARK ASSIST', state: true),
  'hero.caption': _t('PARK ASSIST', state: true, roles: ['eco', 'normal', 'accent']),
  'hero.stacked': _t('REVERSE\nASSIST', state: true, roles: ['eco', 'normal', 'accent']),
  'hero.gear': _t('D'),
  'hero.dial': _f(),
  'power.kw': _t('-99.9', figure: true),
  'power.magnitude': _t('99.9', figure: true),
  'power.word': _t('POWER', state: true, roles: ['charging']),
  'power.shortWord': _t('REGEN', state: true, roles: ['charging']),
  'power.fraction': _f(),
  'power.limitedWord': _t('LIMITED', state: true),
  'mode.label': _t('SMART PARK', shrinks: true),
  'battery.soc': _t('99.9%', figure: true, state: true),
  'battery.value': _t('99.9', figure: true, state: true, roles: ['charging']),
  'battery.level': _f(),
  'range.value': _t('1608', figure: true, state: true),
  'range.unit': _t('KM'),
  'range.word': _t('BY SCOOTER', state: true),
  'range.unitWord': _t('KM BY SCOOTER', state: true),
  'clock': _t('88:88 PM', figure: true),
  'ride.odo': _t('999 999', figure: true, state: true),
  'ride.unit': _t('KM'),
  'trip.value': _t('99999.9', figure: true, state: true, inside: 'trip'),
  'trip.word': _t('THIS RIDE', inside: 'trip'),
  'trip.unit': _t('KM', inside: 'trip'),
  'nav.instruction': _t(null),
  'nav.distance': _t(null),
  'nav.time': _t(null),
  'nav.total': _t(null),
  'nav.totals': _t(null),
  'media.title': _t(null, state: true),
  'media.subtitle': _t(null),
  'media.progress': _f(),
  'media.connected': _t('NO PHONE', state: true),
  // Temperature reads are numeric; the separately bound unit adds °C/°F.
  'temps.text': _t('999', figure: true, state: true, inside: 'temps'),
  'temps.unit': _t('°C', inside: 'temps'),
  'temps.label': _t('MOTOR', state: true, inside: 'temps'),
  'temps.motorLabel': _t('MOTOR', state: true, inside: 'temps'),
  'temps.controllerLabel': _t('MCU', state: true, inside: 'temps'),
  'temps.bmsLabel': _t('BMS', state: true, inside: 'temps'),
  'temps.packLabel': _t('PACK', state: true, inside: 'temps'),
  'temps.motor': _t('999', state: true, inside: 'temps'),
  'temps.controller': _t('999', state: true, inside: 'temps'),
  'temps.bms': _t('999', state: true, inside: 'temps'),
  'temps.pack': _t('999', state: true, inside: 'temps'),
  'motor.torque': _t('999', figure: true),
  'motor.torqueFraction': _f(),
  'motor.rpm': _t('99999', figure: true),
  'motor.motorTemp': _t('999', state: true),
  'motor.controllerTemp': _t('999', state: true),
  'motor.bmsTemp': _t('999', state: true),
  'motor.packTemp': _t('999', state: true),
  'motor.tempUnit': _t('°C'),
  'motor.motorLabel': _t('MOTOR', state: true),
  'motor.controllerLabel': _t('MCU', state: true),
  'motor.bmsLabel': _t('BMS', state: true),
  'motor.packLabel': _t('PACK', state: true),
  'today.rideDistance': _t('99999.9'),
  'today.distance': _t('99999.9'),
  'today.top': _t('199'),
  'today.average': _t('199'),
  'today.used': _t('99.99'),
  'today.regen': _t('99.99'),
  'today.efficiency': _t('999.9'),
  'today.distanceUnit': _t('KM'),
  'today.speedUnit': _t('KM/H'),
  'today.efficiencyUnit': _t('WH/KM'),
  'charging.soc': _t('100', faces: _charging, figure: true, state: true),
  'charging.tenth': _t('.9', faces: _charging),
  'charging.tenthSign': _t('.9%', faces: _charging),
  'charging.level': _f(faces: _charging),
  'charging.status': _t(null, faces: _charging, state: true),
  'charging.line': _t(null, faces: _charging, state: true),
  'charging.fullWord': _t('FULL', faces: _charging, roles: ['eco']),
  'charging.charger': _t('STANDARD', faces: _charging),
  'charging.limitWord': _t('100%', faces: _charging),
  'charging.stale': _t('NO DATA', faces: _charging, state: true),
  'charging.to80At': _t('88:88 PM', faces: _charging),
  'charging.fullAt': _t('88:88 PM', faces: _charging),
  'charging.rateKw': _t('99.9', faces: _charging),
  'charging.addedKwh': _t('99.99', faces: _charging),
  'charging.started': _t('88:88 PM', faces: _charging),
  'charging.packTemp': _t('999', faces: _charging, state: true),
  'charging.limit': _t('100%', faces: _charging),
  'charging.tempUnit': _t('°C', faces: _charging),
  'charging.distanceUnit': _t('KM', faces: _charging),
  'lock.time': _t('88:88 PM', faces: _lock),
  'lock.date': _t(null, faces: _lock),
  'lock.soc': _t('99.9%', faces: _lock, state: true),
  'lock.value': _t('99.9', faces: _lock, state: true),
  'lock.level': _f(faces: _lock),
  'lock.range': _t('1608', faces: _lock, state: true),
  'lock.unit': _t('KM', faces: _lock),
  'lock.unitWord': _t('KM RANGE', faces: _lock, state: true),
  'lock.charge': _t(null, faces: _lock, state: true),
};
