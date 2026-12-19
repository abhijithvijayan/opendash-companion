import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../state/providers.dart';
import '../state/theme_store.dart';
import '../store/builtin_grounds.dart';
import '../store/own_pack.dart';
import '../store/pack_handoff.dart';
import '../store/picture.dart';
import '../theme_pack/core_data.dart';
import '../theme_pack/pack_format.dart';
import '../store/picture_import.dart';
import '../store/picture_set.dart';
import 'add_pictures.dart';
import 'pick.dart';
import 'theme_send.dart';

enum MakeFor { classicLayout, photoFirst }

enum MakeParts { dash, lock, both }

/// Live checks measure the crop at a quarter of the panel each way.
const _liveSize = Size(320, 192);

/// A standalone wallpaper theme built from one of two checked layouts. Classic
/// and Apex are never edited by this flow.
class MakeThemeScreen extends ConsumerStatefulWidget {
  const MakeThemeScreen({
    super.key,
    this.initial,
    this.initialPictures,
    this.editing,
    this.onConnect,
    this.onManageScooter,
  });

  /// A picture to start from, in place of picking one.
  final Uint8List? initial;

  /// Pictures to start a set from, each with its file's name.
  final List<FoundPicture>? initialPictures;

  /// A saved own-picture theme to continue editing.
  final Pack? editing;

  /// Opens a connection flow above this editor, so the current crop and
  /// settings remain ready when the rider returns.
  final Future<void> Function()? onConnect;

  /// Opens the scooter controls above this editor when OpenDash needs setup.
  final Future<void> Function()? onManageScooter;

  @override
  ConsumerState<MakeThemeScreen> createState() => _MakeThemeScreenState();
}

/// A photo of the theme: where the rider placed it, its dark overlay, its
/// name in a set.
class _Photo {
  _Photo(this.image, String name)
    : frame = CropFrame(Size(image.width.toDouble(), image.height.toDouble())),
      name = TextEditingController(text: name);
  final ui.Image image;
  CropFrame frame;
  final TextEditingController name;
  double shade = 0;
  bool autoShade = true;

  void dispose() {
    image.dispose();
    name.dispose();
  }
}

class _MakeThemeScreenState extends ConsumerState<MakeThemeScreen> {
  int _step = 0;
  final _photos = <_Photo>[];

  /// Photos taken out, kept until the screen closes: a check may still be
  /// drawing them.
  final _retired = <_Photo>[];
  int _sel = 0;
  final _tuner = PictureSetTuner();
  SetTuning? _tuning;
  double _startZoom = 1;
  MakeFor _for = MakeFor.classicLayout;
  MakeParts _parts = MakeParts.dash;
  String? _side;
  bool _sideChosen = false;
  bool _previewLight = false;
  bool _autoOptions = true;
  final _name = TextEditingController();
  String? _pickError;

  Timer? _debounce;
  int _generation = 0;
  bool _checking = false;
  GroundChecked? _result;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    if (widget.editing case final pack?) {
      final set = isEditablePictureSet(pack);
      _for = isEditablePhotoFirstPack(pack) || pack.blurb == kPhotoFirstSetBlurb
          ? MakeFor.photoFirst
          : MakeFor.classicLayout;
      // A set's lock shows the chosen picture when the pack gives none, and
      // is plain when it gives a colour (made here since 2026-12-13).
      _parts = set
          ? (pack.lock?.background?.dark is PackSolid ? MakeParts.dash : MakeParts.both)
          : pack.lock == null
          ? MakeParts.dash
          : pack.backgrounds.isEmpty
          ? MakeParts.lock
          : MakeParts.both;
      _side = pack.appearance;
      _sideChosen = true;
      _name.text = pack.name;
      _add(
        set
            ? setPictures(pack)
            : [(name: 'Picture', bytes: pack.assets['picture']!.data)],
        preserveSide: true,
        autoOptions: false,
        named: set,
      );
    } else if (widget.initialPictures case final pictures?) {
      _add(pictures, autoOptions: true);
    } else if (widget.initial case final b?) {
      _add([(name: 'Picture', bytes: b)], autoOptions: true);
    }
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    for (final p in [..._photos, ..._retired]) {
      p.dispose();
    }
    _name.dispose();
    super.dispose();
  }

  _Photo? get _photo => _photos.isEmpty ? null : _photos[_sel];
  ui.Image? get _image => _photo?.image;
  CropFrame? get _frame => _photo?.frame;
  set _frame(CropFrame? f) {
    if (f != null) _photo?.frame = f;
  }

  double get _shade => _photo?.shade ?? 0;
  set _shade(double v) => _photo?.shade = v;
  bool get _autoShade => _photo?.autoShade ?? true;
  set _autoShade(bool v) => _photo?.autoShade = v;

  /// Two photos or more: a picture set, each its own background.
  bool get _isSet => _photos.length > 1;
  int get _room => kSetMaxPictures - _photos.length;

  bool get _dash => _parts != MakeParts.lock;
  bool get _lock => _parts != MakeParts.dash;
  String get _theme => 'classic';
  String get _sideNow => _side ?? 'dark';

  /// The ink a scrim is drawn in, for the preview.
  Color get _ink => ownPalette(
    _sideNow == 'light' || (_sideNow == 'both' && _previewLight)
        ? 'light'
        : 'dark',
  ).colors.ink;

  /// Replaces the photo shown with one the rider picks.
  Future<void> _pick() async {
    final picked = await pickFileBytes(
      type: FileType.image,
      max: kPickedPictureMax,
    );
    if (picked == null || !mounted) return;
    if (picked.error case final error?) {
      setState(() => _pickError = error);
      return;
    }
    if (picked.tooBig || picked.bytes == null) {
      setState(
        () => _pickError = 'That picture is over 30 MB. Pick a smaller one.',
      );
      return;
    }
    final img = await decodePicture(picked.bytes!);
    if (!mounted) return img?.dispose();
    if (img == null) {
      setState(() => _pickError = _unreadable);
      return;
    }
    final name = pictureNameFrom(picked.name ?? '', number: _sel + 1);
    setState(() {
      _pickError = null;
      if (_photos.isEmpty) {
        _photos.add(_Photo(img, name));
        _sel = 0;
        _autoOptions = true;
      } else {
        _retired.add(_photos[_sel]);
        _photos[_sel] = _Photo(img, name);
      }
      if (!_isSet && _autoOptions) {
        _sideChosen = false;
        _side = null;
      }
      _result = null;
    });
    _changed();
  }

  /// Brings in more photos, from where the rider says; [from] skips asking.
  Future<void> _more({PictureFrom? from}) async {
    if (_room <= 0) {
      return _say('A theme holds up to $kSetMaxPictures pictures. Remove one to add another.');
    }
    final found = await addPictures(context, ref, room: _room, from: from);
    if (found.isEmpty || !mounted) return;
    await _add(found, autoOptions: _photos.isEmpty || _autoOptions);
  }

  static const _unreadable =
      'That file could not be read as a JPEG, PNG or WebP picture of at most 8192 pixels a side.';

  /// Adds [pictures] after the photos there are, as many as there is room
  /// for. [named]: their names are kept as given, not made from a file's.
  Future<void> _add(
    List<FoundPicture> pictures, {
    bool preserveSide = false,
    required bool autoOptions,
    bool named = false,
  }) async {
    final added = <_Photo>[];
    var unreadable = 0;
    for (final p in pictures.take(_room)) {
      final img = await decodePicture(p.bytes);
      if (!mounted) {
        img?.dispose();
        for (final a in added) {
          a.dispose();
        }
        return;
      }
      if (img == null) {
        unreadable++;
        continue;
      }
      final number = _photos.length + added.length + 1;
      added.add(
        _Photo(
          img,
          named
              ? cleanText(p.name, kPictureNameMax)
              : pictureNameFrom(p.name, number: number),
        ),
      );
    }
    setState(() {
      _pickError = unreadable == 0
          ? null
          : unreadable == 1 && pictures.length == 1
          ? _unreadable
          : '$unreadable of those files could not be read as JPEG, PNG or WebP pictures.';
      if (added.isEmpty) return;
      _sel = _photos.length;
      _photos.addAll(added);
      _autoOptions = autoOptions;
      if (!preserveSide && autoOptions) {
        _sideChosen = false;
        _side = null;
      }
      if (_isSet && _parts == MakeParts.lock) _parts = MakeParts.both;
      _result = null;
    });
    if (added.isNotEmpty) _changed();
  }

  void _select(int i) {
    if (i == _sel || i < 0 || i >= _photos.length) return;
    setState(() => _sel = i);
    if (!_isSet) _changed();
  }

  void _move(int by) {
    final to = _sel + by;
    if (to < 0 || to >= _photos.length) return;
    setState(() {
      final p = _photos.removeAt(_sel);
      _photos.insert(to, p);
      _sel = to;
    });
    _changed();
  }

  void _remove() {
    if (_photos.isEmpty) return;
    setState(() {
      _retired.add(_photos.removeAt(_sel));
      if (_sel >= _photos.length) _sel = _photos.isEmpty ? 0 : _photos.length - 1;
      _result = null;
      _tuning = null;
      if (_photos.isEmpty) _step = 0;
    });
    if (_photos.isNotEmpty) _changed();
  }

  void _changed() {
    _generation++;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _check);
    setState(() => _checking = true);
  }

  Future<void> _check() async {
    if (_isSet) return _checkSet();
    final img = _image, frame = _frame;
    if (img == null || frame == null) return;
    final gen = ++_generation;
    final dash = _dash, lock = _lock;

    if (_autoOptions) {
      final choice = await _autoChooseOptions(
        img,
        frame,
        dash: dash,
        lock: lock,
      );
      if (!mounted || gen != _generation) return;
      setState(() {
        _for = choice.layout;
        _side = choice.side;
        _sideChosen = true;
        _previewLight = choice.previewLight;
        _shade = choice.shade;
        _result = choice.result;
        _checking = false;
      });
      return;
    }

    const autoShades = [
      0.0,
      0.05,
      0.10,
      0.15,
      0.20,
      0.25,
      0.30,
      0.35,
      0.40,
      0.45,
      0.50,
      0.55,
      0.60,
      0.65,
      0.70,
      0.75,
      0.80,
    ];
    var shades = _autoShade ? autoShades : [_shade];
    final base = await renderCrop(
      img,
      frame.rect,
      size: _liveSize,
      scrim: const Color(0xFF000000),
      scrimAlpha: _autoShade ? 0 : _shade,
    );
    final side = _sideChosen ? _sideNow : sideFor(base.rgba);
    final bytes = _for == MakeFor.photoFirst
        ? await photoFirstPackBytes(
            id: 'photo-preview',
            version: 1,
            name: 'Photo First preview',
            side: side,
            png: base.png,
            dash: dash,
            lock: lock,
          )
        : ownPackBytes(
            id: 'photo-preview',
            version: 1,
            name: 'Photo preview',
            side: side,
            png: base.png,
            dash: dash,
            lock: lock,
          );
    final parsed = parsePack(bytes);
    final pack = parsed.pack;
    late final List<GroundChecked> checked;
    if (pack == null) {
      checked = List<GroundChecked>.generate(
        shades.length,
        (_) => (refusals: parsed.refusals, scrims: const <String, double>{}),
      );
    } else if (!_autoShade) {
      checked = [
        await checkPackPictureOffThread(pack, {'picture': base.rgba}),
      ];
    } else {
      final zero = await checkPackPictureOffThread(pack, {
        'picture': base.rgba,
      });
      if (zero.refusals.isEmpty) {
        shades = const [0];
        checked = [zero];
      } else {
        final laterShades = autoShades.skip(1).toList();
        final laterChecks = await checkPackPicturesOffThread(pack, [
          for (final shade in laterShades)
            {'picture': shadePicture(base.rgba, shade)},
        ]);
        checked = [zero, ...laterChecks];
      }
    }
    var selected = 0;
    for (var i = 0; i < checked.length; i++) {
      if (checked[i].refusals.isEmpty) {
        selected = i;
        break;
      }
      if (checked[i].refusals.length < checked[selected].refusals.length) {
        selected = i;
      }
    }
    final alpha = shades[selected];
    final chosen = checked[selected];
    if (!mounted || gen != _generation) return;
    setState(() {
      _shade = alpha;
      if (!_sideChosen) _side = side;
      _result = chosen;
      _checking = false;
    });
  }

  Future<void> _checkSet() async {
    final gen = ++_generation;
    final photos = [
      for (final p in _photos)
        SetPhoto(p.image, p.frame.rect, shade: p.autoShade ? null : p.shade),
    ];
    final auto = _autoOptions;
    final SetTuning tuning;
    try {
      tuning = await _tuner.tune(
        photos,
        lock: _lock,
        photoFirst: auto ? null : _for == MakeFor.photoFirst,
        side: auto || !_sideChosen ? null : _sideNow,
      );
    } catch (_) {
      if (mounted && gen == _generation) setState(() => _checking = false);
      return;
    }
    if (!mounted || gen != _generation) return;
    setState(() {
      _tuning = tuning;
      _for = tuning.photoFirst ? MakeFor.photoFirst : MakeFor.classicLayout;
      if (auto || !_sideChosen) {
        _side = tuning.side;
        _sideChosen = true;
        _previewLight = tuning.side == 'light';
      }
      for (final (i, p) in _photos.indexed) {
        if (p.autoShade) p.shade = tuning.photos[i].shade;
      }
      final failing = tuning.failing;
      _result = (
        refusals: failing == null
            ? const <PackRefusal>[]
            : tuning.photos[failing].result.refusals,
        scrims: const <String, double>{},
      );
      _checking = false;
    });
  }

  /// The glass the preview draws over the photo shown, as checked.
  Map<String, double> get _scrimsNow {
    if (_checking) return const {};
    final Map<String, double> scrims;
    if (_isSet) {
      final t = _tuning;
      if (t == null || _sel >= t.photos.length) return const {};
      scrims = t.photos[_sel].result.scrims;
    } else {
      scrims = _result?.scrims ?? const {};
    }
    return _for == MakeFor.photoFirst && _dash
        ? {...scrims, 'dash.host.trunkKey': PackCore.trunkKeyGlassStrength}
        : scrims;
  }

  /// The picture a refusal is about, in a set.
  String? get _failingName {
    final f = _tuning?.failing;
    if (!_isSet || f == null || f >= _photos.length) return null;
    final n = _photos[f].name.text.trim();
    return n.isEmpty ? 'Picture ${f + 1}' : n;
  }

  /// Try every layout and palette at several overlay strengths, then start
  /// with the least intrusive combination that passes the same checker used
  /// when the finished pack is sent.
  Future<
    ({
      MakeFor layout,
      String side,
      bool previewLight,
      double shade,
      GroundChecked result,
    })
  >
  _autoChooseOptions(
    ui.Image image,
    CropFrame frame, {
    required bool dash,
    required bool lock,
  }) async {
    final rendered = await renderCrop(image, frame.rect, size: _liveSize);
    const shades = [
      0.0,
      0.05,
      0.10,
      0.15,
      0.20,
      0.25,
      0.30,
      0.35,
      0.40,
      0.45,
      0.50,
      0.55,
      0.60,
      0.65,
      0.70,
      0.75,
      0.80,
    ];
    final prepared =
        <
          ({
            MakeFor layout,
            String side,
            Pack? pack,
            List<PackRefusal> refusals,
          })
        >[];

    for (final layout in MakeFor.values) {
      for (final side in const ['both', 'dark', 'light']) {
        final bytes = layout == MakeFor.photoFirst
            ? await photoFirstPackBytes(
                id: 'photo-preview',
                version: 1,
                name: 'Photo First preview',
                side: side,
                png: rendered.png,
                dash: dash,
                lock: lock,
              )
            : ownPackBytes(
                id: 'photo-preview',
                version: 1,
                name: 'Photo preview',
                side: side,
                png: rendered.png,
                dash: dash,
                lock: lock,
              );
        final parsed = parsePack(bytes);
        prepared.add((
          layout: layout,
          side: side,
          pack: parsed.pack,
          refusals: parsed.refusals,
        ));
      }
    }

    GroundChecked withLayoutScrims(MakeFor layout, GroundChecked result) =>
        layout == MakeFor.photoFirst && dash
        ? (
            refusals: result.refusals,
            scrims: {
              ...result.scrims,
              'dash.host.trunkKey': PackCore.trunkKeyGlassStrength,
            },
          )
        : result;

    final validOptions = prepared
        .where((option) => option.pack != null)
        .toList();
    final validZeroChecks = await checkPackOptionPicturesOffThread(
      [for (final option in validOptions) option.pack!],
      [
        for (final _ in validOptions)
          [
            {'picture': rendered.rgba},
          ],
      ],
    );
    final options =
        <({MakeFor layout, String side, double shade, GroundChecked result})>[];
    var validIndex = 0;
    for (final option in prepared) {
      final result = option.pack == null
          ? (refusals: option.refusals, scrims: const <String, double>{})
          : validZeroChecks[validIndex++].single;
      options.add((
        layout: option.layout,
        side: option.side,
        shade: 0,
        result: withLayoutScrims(option.layout, result),
      ));
    }

    // Zero overlay is the least-dimmed result possible. If any option passes,
    // choose among those now and avoid checking darker versions needlessly.
    if (options.any((option) => option.result.refusals.isEmpty)) {
      options.removeWhere((option) => option.result.refusals.isNotEmpty);
    } else {
      final shadedOptions = prepared
          .where((option) => option.pack != null)
          .toList();
      final validShadedChecks = await checkPackOptionPicturesOffThread(
        [for (final option in shadedOptions) option.pack!],
        [
          for (final _ in shadedOptions)
            [
              for (final shade in shades.skip(1))
                {'picture': shadePicture(rendered.rgba, shade)},
            ],
        ],
      );
      var shadedIndex = 0;
      for (var optionIndex = 0; optionIndex < prepared.length; optionIndex++) {
        final option = prepared[optionIndex];
        final checks = option.pack == null
            ? [
                for (final _ in shades.skip(1))
                  (refusals: option.refusals, scrims: const <String, double>{}),
              ]
            : validShadedChecks[shadedIndex++];
        for (var shadeIndex = 1; shadeIndex < shades.length; shadeIndex++) {
          options.add((
            layout: option.layout,
            side: option.side,
            shade: shades[shadeIndex],
            result: withLayoutScrims(option.layout, checks[shadeIndex - 1]),
          ));
        }
      }
    }

    double glassCost(GroundChecked result) =>
        result.scrims.values.fold(0, (total, strength) => total + strength);
    int compare(
      ({MakeFor layout, String side, double shade, GroundChecked result}) a,
      ({MakeFor layout, String side, double shade, GroundChecked result}) b,
    ) {
      final aPasses = a.result.refusals.isEmpty;
      final bPasses = b.result.refusals.isEmpty;
      if (aPasses != bPasses) return aPasses ? -1 : 1;
      if (!aPasses && a.result.refusals.length != b.result.refusals.length) {
        return a.result.refusals.length.compareTo(b.result.refusals.length);
      }
      final shadeOrder = a.shade.compareTo(b.shade);
      if (shadeOrder != 0) return shadeOrder;
      final glassOrder = glassCost(a.result).compareTo(glassCost(b.result));
      if (glassOrder != 0) return glassOrder;
      final paletteOrder = (a.side == 'both' ? 0 : 1).compareTo(
        b.side == 'both' ? 0 : 1,
      );
      if (paletteOrder != 0) return paletteOrder;
      return (a.layout == MakeFor.photoFirst ? 0 : 1).compareTo(
        b.layout == MakeFor.photoFirst ? 0 : 1,
      );
    }

    options.sort(compare);
    final best = options.first;
    return (
      layout: best.layout,
      side: best.side,
      previewLight: best.side == 'light',
      shade: best.shade,
      result: best.result,
    );
  }

  /// Made once: a new theme keeps its id while it is tried again and again.
  final _idSuffix = List.generate(
    2,
    (_) => math.Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  String? get _packId {
    if (widget.editing case final pack?) return pack.id;
    final base = packIdFrom(_name.text);
    return base == null ? null : newOwnPackId(base, _idSuffix);
  }

  bool get _passes =>
      !_checking &&
      _result != null &&
      _result!.refusals.isEmpty &&
      _packId != null;

  /// The pack, drawn as large as fits in a pack, and its own check.
  Future<({Uint8List bytes, String id, int version, String? refusal})?>
  _buildPack() async {
    final img = _image, frame = _frame, id = _packId;
    if (img == null || frame == null || id == null) return null;
    final version = _nextVersion(id);
    if (_isSet) return _buildSet(id, version);
    final side = _sideNow;
    final name = cleanText(_name.text, 24);
    final dash = _dash, lock = _lock;

    Future<({Uint8List bytes, String side})> buildAt(
      double scale,
      double shade,
    ) async {
      final rendered = await renderCrop(
        img,
        frame.rect,
        size: kPanel * scale,
        scrim: const Color(0xFF000000),
        scrimAlpha: shade,
      );
      final packSide = _sideChosen ? side : sideFor(rendered.rgba);
      final Uint8List bytes;
      if (_for == MakeFor.photoFirst) {
        bytes = await photoFirstPackBytes(
          id: id,
          version: version,
          name: name,
          side: packSide,
          png: rendered.png,
          dash: dash,
          lock: lock,
        );
      } else {
        bytes = ownPackBytes(
          id: id,
          version: version,
          name: name,
          side: packSide,
          png: rendered.png,
          dash: dash,
          lock: lock,
        );
      }
      return (bytes: bytes, side: packSide);
    }

    for (final scale in const [1.0, 0.8, 0.64, 0.5]) {
      final built = await buildAt(scale, _shade);
      final bytes = built.bytes;
      if (bytes.length > PackCore.maxBytes) continue;
      final checked = await checkPackBytes(bytes);
      if (checked.refusals.isNotEmpty && _autoShade && _shade < 0.8) {
        var lower = _shade;
        var upper = 0.8;
        var chosen = await buildAt(scale, upper);
        var chosenBytes = chosen.bytes;
        if (chosenBytes.length <= PackCore.maxBytes) {
          var chosenCheck = await checkPackBytes(chosenBytes);
          if (chosenCheck.refusals.isEmpty) {
            for (var i = 0; i < 5; i++) {
              final middle = (lower + upper) / 2;
              final candidate = await buildAt(scale, middle);
              final candidateBytes = candidate.bytes;
              if (candidateBytes.length > PackCore.maxBytes) {
                lower = middle;
                continue;
              }
              final candidateCheck = await checkPackBytes(candidateBytes);
              if (candidateCheck.refusals.isEmpty) {
                upper = middle;
                chosenBytes = candidateBytes;
                chosen = candidate;
                chosenCheck = candidateCheck;
              } else {
                lower = middle;
              }
            }
            if (mounted) {
              setState(() {
                _shade = upper;
                if (!_sideChosen) _side = chosen.side;
              });
            }
            return (
              bytes: chosenBytes,
              id: id,
              version: version,
              refusal: chosenCheck.refusals.isEmpty
                  ? null
                  : plainRefusal(chosenCheck.refusals.first),
            );
          }
        }
      }
      if (mounted && !_sideChosen && _side != built.side) {
        setState(() => _side = built.side);
      }
      return (
        bytes: bytes,
        id: id,
        version: version,
        refusal: checked.refusals.isEmpty
            ? null
            : plainRefusal(checked.refusals.first),
      );
    }
    return (
      bytes: Uint8List(0),
      id: id,
      version: version,
      refusal:
          'The picture is too detailed to fit in a theme file. Try zooming in.',
    );
  }

  int _nextVersion(String id) => nextOwnPackVersion(
    ref.read(storeBookProvider).nextOwnVersion(id),
    previous: widget.editing?.version,
    onScooter: ref.read(connectionProvider).status?.accepts?.localPacks[id],
  );

  Future<({Uint8List bytes, String id, int version, String? refusal})?>
  _buildSet(String id, int version) async {
    final tuning = _tuning;
    if (tuning == null || tuning.photos.length != _photos.length) return null;
    final photos = [..._photos];
    final built = await buildPictureSet(
      id: id,
      version: version,
      name: cleanText(_name.text, 24),
      photos: [
        for (final p in photos)
          SetPhoto(p.image, p.frame.rect, shade: p.autoShade ? null : p.shade),
      ],
      names: [
        for (final (i, p) in photos.indexed)
          cleanText(p.name.text, kPictureNameMax).isEmpty
              ? 'Picture ${i + 1}'
              : cleanText(p.name.text, kPictureNameMax),
      ],
      tuning: tuning,
      lock: _lock,
    );
    if (mounted) {
      setState(() {
        for (final (i, p) in photos.indexed) {
          if (p.autoShade) p.shade = built.shades[i];
        }
      });
    }
    return (
      bytes: built.bytes ?? Uint8List(0),
      id: id,
      version: version,
      refusal: built.refusal,
    );
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      final built = await _buildPack();
      if (built == null || !mounted) return;
      if (built.refusal != null) return _say(built.refusal!);
      final file = PackFile(built.bytes, space: 'local', sourceName: 'Yours');
      final book = ref.read(storeBookProvider);
      await sendPacks(
        context,
        ref,
        [
          (
            file: file,
            id: built.id,
            version: built.version,
            name: cleanText(_name.text, 24),
          ),
        ],
        tryIt: file.sha,
        staged: () => book.recordOwnVersion(built.id, built.version),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectOrSend() async {
    var connection = ref.read(connectionProvider);
    // A scooter being connected or refreshed is waited for, never connected
    // to a second time.
    if (connection.busy && connection.host != null) {
      _say('Waiting for the scooter to answer…');
      for (var i = 0; i < 30 && connection.busy; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
        if (!mounted) return;
        connection = ref.read(connectionProvider);
      }
      if (connection.busy) {
        return _say('The scooter is still busy. Try again in a moment.');
      }
    }
    if (connection.connected && !connection.busy && connection.status != null) {
      final problem = sendBlocked(connection.connected, connection.status);
      if (problem != null) {
        _say(
          'Open scooter controls and finish setup before trying this theme.',
        );
        return;
      }
      return _send();
    }
    final connect = widget.onConnect;
    if (connect != null) return connect();
    return _send();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    try {
      final built = await _buildPack();
      if (built == null || !mounted) return;
      if (built.refusal != null) return _say(built.refusal!);
      if (await saveFileBytes('${built.id}.odtheme', built.bytes)) {
        await ref
            .read(storeBookProvider)
            .recordOwnVersion(built.id, built.version);
        _say(
          'Saved. Anyone with OpenDash Companion can open it and send it to their scooter.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final muted = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final connection = ref.watch(connectionProvider);
    final sendProblem = sendBlocked(connection.connected, connection.status);
    final readyToSend =
        connection.connected && !connection.busy && sendProblem == null;
    final needsControls =
        connection.connected &&
        sendProblem != null &&
        widget.onManageScooter != null;
    final img = _image, frame = _frame;
    final title = widget.editing == null
        ? 'Create a wallpaper theme'
        : 'Edit your theme';
    final titles = ['Photo & layout', 'Appearance', 'Try it'];
    final descriptions = [
      _isSet
          ? 'Choose your pictures and the dashboard layout they sit behind.'
          : 'Choose a photo and the dashboard layout it will sit behind.',
      'Choose where it appears, then check the day and night versions.',
      'Review the theme, then try it temporarily on the scooter.',
    ];
    final canContinue = switch (_step) {
      0 => img != null && frame != null,
      1 => _passes,
      _ => _passes && !_busy && !connection.busy,
    };
    final VoidCallback? primaryAction = switch (_step) {
      0 => canContinue ? () => setState(() => _step = 1) : null,
      1 => canContinue ? () => setState(() => _step = 2) : null,
      _ when !canContinue => null,
      _ when readyToSend => _send,
      _ when needsControls => widget.onManageScooter,
      _ when connection.connected && sendProblem != null => () => _say(
        'Open scooter controls and finish setup before trying this theme.',
      ),
      _ => _connectOrSend,
    };
    final primaryLabel = switch (_step) {
      0 => img == null ? 'Choose a photo first' : 'Continue',
      1 =>
        _passes
            ? 'Review theme'
            : _checking
            ? (_isSet ? 'Checking pictures…' : 'Checking photo…')
            : (_result?.refusals.isNotEmpty ?? false)
            ? 'Adjust photo to pass checks'
            : 'Name your theme',
      _ =>
        readyToSend
            ? 'Try on scooter'
            : needsControls
            ? 'Open scooter controls'
            : connection.connected
            ? 'Check scooter setup'
            : 'Connect & try theme',
    };

    Widget cropEditor({VoidCallback? onTap}) => _CropView(
      key: ValueKey('crop-$_sel'),
      onTap: onTap,
      image: img!,
      frame: frame!,
      regions: _for == MakeFor.photoFirst && _dash
          ? _photoFirstRegions
          : _dash
          ? BuiltInGrounds.regions(_theme)
          : PackCore.lockRegions,
      scrim: _ink,
      backgroundShade: _shade,
      scrims: _scrimsNow,
      scrimPrefix: _dash ? 'dash' : 'lock',
      photoFirst: _for == MakeFor.photoFirst && _dash,
      light: _sideNow == 'light' || (_sideNow == 'both' && _previewLight),
      onStart: () => _startZoom = frame.zoom,
      onUpdate: (scale, delta, width) {
        setState(
          () =>
              _frame = _frame!.zoomed(_startZoom * scale).dragged(delta, width),
        );
        _changed();
      },
    );

    Widget strip() => _PhotoStrip(
      photos: [for (final p in _photos) (image: p.image, crop: p.frame.rect, name: p.name.text)],
      selected: _sel,
      onSelect: _select,
      onAdd: _room > 0 && !_busy ? () => _more() : null,
    );

    Widget pictureTools() => Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 14, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('picture-name'),
              controller: _photo!.name,
              maxLength: kPictureNameMax,
              textCapitalization: TextCapitalization.words,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                labelText: 'Picture name',
                helperText: 'Shown under the picture when you pick it on the scooter.',
                helperMaxLines: 2,
                border: OutlineInputBorder(),
              ),
            ),
            Row(
              children: [
                IconButton(
                  key: const ValueKey('picture-left'),
                  tooltip: 'Move earlier',
                  onPressed: _sel > 0 ? () => _move(-1) : null,
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
                IconButton(
                  key: const ValueKey('picture-right'),
                  tooltip: 'Move later',
                  onPressed: _sel < _photos.length - 1 ? () => _move(1) : null,
                  icon: const Icon(Icons.arrow_forward_rounded),
                ),
                Expanded(
                  child: Text(
                    _sel == 0 ? 'Shown first' : 'Picture ${_sel + 1} of ${_photos.length}',
                    style: muted,
                  ),
                ),
                TextButton.icon(
                  key: const ValueKey('picture-remove'),
                  onPressed: _busy ? null : _remove,
                  icon: const Icon(Icons.delete_outline_rounded),
                  label: const Text('Remove'),
                ),
              ],
            ),
          ],
        ),
      ),
    );

    Widget stepHeader() => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'STEP ${_step + 1} OF 3',
          style: t.textTheme.labelMedium?.copyWith(
            color: cs.primary,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.2,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          titles[_step],
          style: t.textTheme.headlineSmall?.copyWith(
            fontWeight: FontWeight.w800,
            letterSpacing: -0.45,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          descriptions[_step],
          style: t.textTheme.bodyMedium?.copyWith(
            color: cs.onSurfaceVariant,
            height: 1.35,
          ),
        ),
        const SizedBox(height: 14),
        ClipRRect(
          borderRadius: BorderRadius.circular(99),
          child: LinearProgressIndicator(value: (_step + 1) / 3, minHeight: 4),
        ),
      ],
    );

    Widget photoStep() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (img == null || frame == null) ...[
          _PhotoEmptyState(
            onPick: () => _more(from: PictureFrom.gallery),
            onMore: () => _more(),
          ),
          const SizedBox(height: 12),
          const FindPictures(),
        ] else ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: cropEditor(),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Drag to move the crop. Pinch to zoom.',
                  style: muted,
                ),
              ),
              TextButton.icon(
                key: const ValueKey('change-photo'),
                onPressed: _pick,
                icon: const Icon(Icons.swap_horiz_rounded),
                label: Text(_isSet ? 'Replace' : 'Change photo'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          strip(),
          const SizedBox(height: 6),
          Text(
            _isSet
                ? 'Each picture gets its own colours and the least dimming it needs. On the scooter you pick one at a time.'
                : 'Add up to ${kSetMaxPictures - 1} more pictures to make a set: on the scooter you pick one at a time.',
            style: muted,
          ),
          if (_isSet) ...[
            const SizedBox(height: 10),
            pictureTools(),
          ],
          const SizedBox(height: 12),
          Text(
            'Dashboard layout',
            style: t.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          for (final option in MakeFor.values)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: _LayoutOptionCard(
                key: ValueKey('make-for-${option.name}'),
                layout: option,
                selected: _for == option,
                onTap: () {
                  setState(() {
                    _for = option;
                    _autoOptions = false;
                  });
                  _changed();
                },
              ),
            ),
          if (_room > 0) ...[
            const FindPictures(),
            const SizedBox(height: 8),
          ],
          Card(
            color: cs.secondaryContainer.withValues(alpha: 0.42),
            child: const Padding(
              padding: EdgeInsets.all(12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.verified_user_outlined),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'This creates a separate named theme. Classic and Apex remain untouched, and you can restore bundled Classic at any time.',
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ],
    );

    Widget appearanceStep() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (img != null && frame != null) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: cropEditor(),
          ),
          if (_isSet) ...[
            const SizedBox(height: 8),
            strip(),
          ],
          const SizedBox(height: 8),
          Text(
            'This is a crop and readability check, not a full dashboard preview. The live scooter screen is available during the temporary trial.',
            style: muted,
          ),
          const SizedBox(height: 18),
        ],
        _StudioSection(
          title: 'Show wallpaper on',
          subtitle: _isSet
              ? 'With several pictures, the lock screen shows the first one.'
              : 'Choose the dashboard, lock screen, or both.',
          child: SegmentedButton<MakeParts>(
            segments: [
              const ButtonSegment(value: MakeParts.dash, label: Text('Dashboard')),
              ButtonSegment(
                value: MakeParts.lock,
                label: const Text('Lock screen'),
                enabled: !_isSet,
              ),
              const ButtonSegment(value: MakeParts.both, label: Text('Both')),
            ],
            selected: {_parts},
            onSelectionChanged: (selection) {
              setState(() => _parts = selection.single);
              _changed();
            },
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: 'Appearance',
          subtitle:
              'One theme can switch between matching day and night palettes.',
          child: SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'dark', label: Text('Dark')),
              ButtonSegment(value: 'light', label: Text('Light')),
              ButtonSegment(value: 'both', label: Text('Both')),
            ],
            selected: {_sideNow},
            onSelectionChanged: (selection) {
              setState(() {
                _side = selection.single;
                _sideChosen = true;
                _previewLight = selection.single == 'light';
                _autoOptions = false;
              });
              _changed();
            },
          ),
        ),
        const SizedBox(height: 12),
        _StudioSection(
          title: _isSet
              ? 'Dimming for “${_photo?.name.text.trim() ?? ''}”'
              : 'Background dimming',
          subtitle: _autoShade
              ? 'Auto applies the least black overlay needed for readable dashboard content.'
              : 'Darken the photo until the dashboard checks pass.',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      _checking
                          ? (_isSet ? 'Checking the pictures…' : 'Checking the photo…')
                          : '${(_shade * 100).round()}% dark overlay',
                      style: t.textTheme.bodyMedium,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _autoShade
                        ? null
                        : () {
                            setState(() {
                              _autoShade = true;
                              _autoOptions = false;
                            });
                            _changed();
                          },
                    icon: const Icon(Icons.auto_awesome_rounded),
                    label: const Text('Auto'),
                  ),
                ],
              ),
              Slider(
                value: _shade.clamp(0.0, 0.8).toDouble(),
                min: 0,
                max: 0.8,
                divisions: 32,
                label: '${(_shade * 100).round()}%',
                onChanged: (value) {
                  setState(() {
                    _shade = value;
                    _autoShade = false;
                    _autoOptions = false;
                  });
                  _changed();
                },
              ),
            ],
          ),
        ),
        if (_sideNow == 'both') ...[
          const SizedBox(height: 8),
          SegmentedButton<bool>(
            key: const ValueKey('appearance-preview'),
            segments: const [
              ButtonSegment(value: false, label: Text('Preview dark')),
              ButtonSegment(value: true, label: Text('Preview light')),
            ],
            selected: {_previewLight},
            onSelectionChanged: (selection) =>
                setState(() => _previewLight = selection.single),
          ),
          const SizedBox(height: 8),
          Text(
            'Both palettes are checked before sending. Switch between them here to inspect the crop.',
            style: muted,
          ),
        ],
        const SizedBox(height: 14),
        TextField(
          key: const ValueKey('theme-name'),
          controller: _name,
          maxLength: 24,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Theme name',
            hintText: 'For example, Evening ride',
            border: OutlineInputBorder(),
            prefixIcon: Icon(Icons.drive_file_rename_outline_rounded),
          ),
        ),
        const SizedBox(height: 12),
        _Result(
          checking: _checking,
          result: _result,
          needsName: _packId == null,
          who: _failingName,
          pictures: _isSet ? _photos.length : 1,
        ),
        const SizedBox(height: 8),
        Text(
          'The chosen overlay is included in this theme. Readings can still get their own small frosted glass backing where needed.',
          style: muted,
        ),
      ],
    );

    Widget reviewStep() => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (img != null && frame != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: cropEditor(
              onTap: _isSet ? () => _select((_sel + 1) % _photos.length) : null,
            ),
          ),
        if (_isSet) ...[
          const SizedBox(height: 6),
          Text('Tap the preview to see the next picture.', style: muted),
          const SizedBox(height: 8),
          strip(),
        ],
        const SizedBox(height: 14),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _name.text.trim().isEmpty
                      ? 'Unnamed theme'
                      : _name.text.trim(),
                  style: t.textTheme.titleLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 10),
                if (_isSet)
                  _ReviewLine(
                    icon: Icons.collections_outlined,
                    label: '${_photos.length} pictures, each with its own colours: pick one on the scooter',
                  ),
                _ReviewLine(
                  icon: Icons.dashboard_customize_outlined,
                  label: _for == MakeFor.photoFirst
                      ? 'Photo First layout'
                      : 'Balanced layout',
                ),
                _ReviewLine(
                  icon: Icons.wallpaper_outlined,
                  label: switch (_parts) {
                    MakeParts.both when _isSet => 'Dashboard, and the first picture on the lock screen',
                    MakeParts.dash => 'Dashboard wallpaper',
                    MakeParts.lock => 'Lock screen wallpaper',
                    MakeParts.both => 'Dashboard and lock screen',
                  },
                ),
                _ReviewLine(
                  icon: Icons.contrast_rounded,
                  label: switch (_sideNow) {
                    'both' => 'Dark and light palettes',
                    'light' => 'Light palette',
                    _ => 'Dark palette',
                  },
                ),
              ],
            ),
          ),
        ),
        _Result(
          checking: _checking,
          result: _result,
          needsName: _packId == null,
          who: _failingName,
          pictures: _isSet ? _photos.length : 1,
        ),
        const SizedBox(height: 12),
        Card(
          color: cs.primaryContainer.withValues(alpha: 0.48),
          child: const Padding(
            padding: EdgeInsets.all(14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.timer_outlined),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Trying a theme starts a 30-second scooter trial. Open the live scooter screen to inspect it; tap Keep on the scooter to save it, or let it revert automatically.',
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          key: const ValueKey('save-own'),
          onPressed: _passes && !_busy ? _save : null,
          icon: const Icon(Icons.save_alt_rounded),
          label: const Text('Save theme file instead'),
        ),
        Text(
          'Saving creates an .odtheme file and does not change the scooter.',
          style: muted,
        ),
      ],
    );

    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: ListView(
        key: ValueKey('theme-studio-step-$_step'),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 24),
        children: [
          stepHeader(),
          const SizedBox(height: 20),
          if (_step == 0)
            photoStep()
          else if (_step == 1)
            appearanceStep()
          else
            reviewStep(),
          if (_pickError case final e?) ...[
            const SizedBox(height: 12),
            Text(e, style: t.textTheme.bodyMedium?.copyWith(color: cs.error)),
          ],
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Container(
          decoration: BoxDecoration(
            color: cs.surface,
            border: Border(
              top: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.55)),
            ),
          ),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Row(
            children: [
              if (_step > 0) ...[
                TextButton.icon(
                  onPressed: _busy ? null : () => setState(() => _step--),
                  icon: const Icon(Icons.arrow_back_rounded),
                  label: const Text('Back'),
                ),
                const SizedBox(width: 8),
              ],
              Expanded(
                child: FilledButton.icon(
                  key: const ValueKey('send-own'),
                  onPressed: primaryAction,
                  icon: _busy
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _step < 2
                              ? Icons.arrow_forward_rounded
                              : readyToSend
                              ? Icons.play_arrow_rounded
                              : needsControls
                              ? Icons.settings_remote_rounded
                              : Icons.cable_rounded,
                        ),
                  label: Text(primaryLabel),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PhotoEmptyState extends StatelessWidget {
  const _PhotoEmptyState({required this.onPick, required this.onMore});
  final VoidCallback onPick, onMore;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 30, 22, 24),
        child: Column(
          children: [
            Container(
              width: 76,
              height: 76,
              decoration: BoxDecoration(
                color: cs.primaryContainer,
                borderRadius: BorderRadius.circular(24),
              ),
              child: Icon(
                Icons.wallpaper_rounded,
                size: 38,
                color: cs.onPrimaryContainer,
              ),
            ),
            const SizedBox(height: 18),
            Text(
              'Start with photos you love',
              textAlign: TextAlign.center,
              style: t.textTheme.titleLarge?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'OpenDash keeps your photo visible across the dashboard. Readings use subtle frosted glass only where the photo needs contrast. With several, you pick one at a time on the scooter.',
              textAlign: TextAlign.center,
              style: t.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              key: const ValueKey('pick-picture'),
              onPressed: onPick,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Choose photos'),
            ),
            const SizedBox(height: 4),
            TextButton.icon(
              key: const ValueKey('more-ways'),
              onPressed: onMore,
              icon: const Icon(Icons.add_link_rounded),
              label: const Text('From a zip, a folder or a link'),
            ),
            const SizedBox(height: 8),
            Text(
              'Up to $kSetMaxPictures · JPEG, PNG or WebP · up to 30 MB each',
              style: t.textTheme.labelMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _LayoutOptionCard extends StatelessWidget {
  const _LayoutOptionCard({
    super.key,
    required this.layout,
    required this.selected,
    required this.onTap,
  });
  final MakeFor layout;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final photoFirst = layout == MakeFor.photoFirst;
    return Card(
      clipBehavior: Clip.antiAlias,
      color: selected ? cs.secondaryContainer.withValues(alpha: 0.55) : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: [
              Icon(
                photoFirst ? Icons.crop_free_rounded : Icons.speed_rounded,
                size: 28,
                color: selected ? cs.primary : cs.onSurfaceVariant,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      photoFirst ? 'Photo First' : 'Balanced',
                      style: t.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      photoFirst
                          ? 'Compact readings leave more of the image clear.'
                          : 'Familiar speed and mode placement, with your photo behind them.',
                      style: t.textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                color: selected ? cs.primary : cs.outline,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The photos of a theme in a row, the one shown framed, and a tile to add more.
class _PhotoStrip extends StatelessWidget {
  const _PhotoStrip({
    required this.photos,
    required this.selected,
    required this.onSelect,
    required this.onAdd,
  });
  final List<({ui.Image image, Rect crop, String name})> photos;
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    const w = 96.0;
    final label = t.textTheme.labelMedium!;
    final labelHeight = MediaQuery.textScalerOf(context).scale(label.fontSize!) * (label.height ?? 1.4);
    return SizedBox(
      height: w / CropFrame.aspect + 3 + labelHeight + 6,
      child: ListView(
        key: const ValueKey('photo-strip'),
        scrollDirection: Axis.horizontal,
        children: [
          for (final (i, p) in photos.indexed)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Semantics(
                button: true,
                selected: i == selected,
                label: p.name.isEmpty ? 'Picture ${i + 1}' : p.name,
                child: InkWell(
                  key: ValueKey('photo-$i'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => onSelect(i),
                  child: SizedBox(
                    width: w,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          height: w / CropFrame.aspect,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: i == selected ? cs.primary : cs.outlineVariant,
                              width: i == selected ? 3 : 1,
                            ),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: CustomPaint(painter: _CropPainter(p.image, p.crop)),
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          p.name.isEmpty ? 'Picture ${i + 1}' : p.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: t.textTheme.labelMedium?.copyWith(
                            fontWeight: i == selected ? FontWeight.w800 : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          if (onAdd != null)
            SizedBox(
              width: w,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: w / CropFrame.aspect,
                    child: OutlinedButton(
                      key: const ValueKey('photo-add'),
                      onPressed: onAdd,
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.zero,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                      ),
                      child: const Icon(Icons.add_photo_alternate_outlined),
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text('Add', textAlign: TextAlign.center, style: t.textTheme.labelMedium),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _StudioSection extends StatelessWidget {
  const _StudioSection({
    required this.title,
    required this.subtitle,
    required this.child,
  });
  final String title, subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: t.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 3),
            Text(
              subtitle,
              style: t.textTheme.bodySmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

class _ReviewLine extends StatelessWidget {
  const _ReviewLine({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(
      children: [
        Icon(icon, size: 18),
        const SizedBox(width: 9),
        Expanded(child: Text(label)),
      ],
    ),
  );
}

class _Result extends StatelessWidget {
  const _Result({
    required this.checking,
    required this.result,
    required this.needsName,
    this.who,
    this.pictures = 1,
  });
  final bool checking, needsName;

  /// The picture of a set the refusal is about.
  final String? who;
  final int pictures;
  final GroundChecked? result;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final r = result;
    final (IconData icon, Color color, String text) = switch ((checking, r)) {
      (true, _) || (_, null) => (
        Icons.hourglass_top_rounded,
        cs.onSurfaceVariant,
        'Checking…',
      ),
      (_, final r?) when r.refusals.isNotEmpty => (
        Icons.error_outline_rounded,
        cs.error,
        who == null
            ? plainRefusal(r.refusals.first)
            : '“$who”: ${plainRefusal(r.refusals.first)}',
      ),
      (_, final r?) when needsName => (
        Icons.edit_outlined,
        cs.onSurfaceVariant,
        _readable(r),
      ),
      (_, final r?) => (
        Icons.check_circle_outline_rounded,
        cs.primary,
        _readable(r),
      ),
    };
    return Card(
      key: const ValueKey('own-result'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                needsName && !checking && (r?.refusals.isEmpty ?? false)
                    ? '${_readable(r!)} Give it a name to send it.'
                    : text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _readable(GroundChecked r) {
    if (pictures > 1) {
      return 'Dashboard readings pass the contrast checks on all $pictures pictures.';
    }
    final most = r.scrims.values.fold(0.0, math.max);
    return most == 0
        ? 'Dashboard readings pass the contrast checks.'
        : 'Dashboard readings pass with frosted glass where needed.';
  }
}

/// Photo First's readings as the preview shows them: each rect is the
/// plate the scooter fits around the preview's sample reading, less the 8
/// the preview's glass grows by (the scooter fits each plate to the text
/// it backs, never to the room the template gives it). Keyed as the
/// template's elements, for the strength the check found.
const _photoFirstRegions = <CoreRegion>[
  CoreRegion('elements[0].child[0]', Rect.fromLTWH(140, 240, 116, 36), 'text'),
  CoreRegion('elements[1]', Rect.fromLTWH(140, 300, 168, 140), 'text'),
  CoreRegion('elements[2]', Rect.fromLTWH(140, 466, 170, 32), 'text'),
  CoreRegion('elements[4]', Rect.fromLTWH(140, 522, 184, 40), 'text'),
  CoreRegion('elements[5].figure[0]', Rect.fromLTWH(140, 585, 173, 32), 'text'),
  CoreRegion('host.trunkKey', PackCore.trunkKeyRect, 'text'),
];

Rect _scaledRect(Rect rect, double scale) => Rect.fromLTWH(
  rect.left * scale,
  rect.top * scale,
  rect.width * scale,
  rect.height * scale,
);

/// The crop as the dashboard will show it, with the places it draws on top.
class _CropView extends StatelessWidget {
  const _CropView({
    super.key,
    this.onTap,
    required this.image,
    required this.frame,
    required this.regions,
    required this.scrim,
    required this.backgroundShade,
    required this.scrims,
    required this.scrimPrefix,
    required this.photoFirst,
    required this.light,
    required this.onStart,
    required this.onUpdate,
  });
  final ui.Image image;
  final CropFrame frame;
  final List<CoreRegion> regions;
  final Color scrim;
  final double backgroundShade;
  final Map<String, double> scrims;
  final String scrimPrefix;
  final bool photoFirst, light;
  final VoidCallback onStart;
  final VoidCallback? onTap;
  final void Function(double scale, Offset delta, double width) onUpdate;

  @override
  Widget build(BuildContext context) => AspectRatio(
    aspectRatio: CropFrame.aspect,
    child: LayoutBuilder(
      builder: (context, box) => GestureDetector(
        key: const ValueKey('crop'),
        onTap: onTap,
        onScaleStart: (_) => onStart(),
        onScaleUpdate: (d) =>
            onUpdate(d.scale, d.focalPointDelta, box.maxWidth),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(painter: _CropPainter(image, frame.rect)),
              if (backgroundShade > 0)
                ColoredBox(
                  color: const Color(0xFF000000)
                      .withValues(alpha: backgroundShade),
                ),
              for (final region in regions)
                if ((scrims['$scrimPrefix.${region.id}'] ?? 0) > 0)
                  _CropGlass(
                    region: region,
                    strength: scrims['$scrimPrefix.${region.id}']!,
                    tint: scrim,
                    designScale: box.maxWidth / kPanel.width,
                  ),
              CustomPaint(
                painter: _CropDashboardPainter(regions, photoFirst, light),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.crop);
  final ui.Image image;
  final Rect crop;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawImageRect(
      image,
      crop,
      all,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image || old.crop != crop;
}

class _CropGlass extends StatelessWidget {
  const _CropGlass({
    required this.region,
    required this.strength,
    required this.tint,
    required this.designScale,
  });
  final CoreRegion region;
  final double strength, designScale;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    final rect = _scaledRect(region.rect, designScale).inflate(8 * designScale);
    final opacity = wallpaperGlassOpacity(strength);
    return Positioned.fromRect(
      rect: rect,
      child: IgnorePointer(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16 * designScale),
          child: BackdropFilter(
            filter: ui.ImageFilter.blur(
              sigmaX: 12 * designScale,
              sigmaY: 12 * designScale,
              tileMode: ui.TileMode.clamp,
            ),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: tint.withValues(alpha: opacity),
                border: Border.all(
                  color: tint.withValues(alpha: opacity * 0.4),
                ),
              ),
              child: const SizedBox.expand(),
            ),
          ),
        ),
      ),
    );
  }
}

class _CropDashboardPainter extends CustomPainter {
  const _CropDashboardPainter(this.regions, this.photoFirst, this.light);
  final List<CoreRegion> regions;
  final bool photoFirst, light;

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / kPanel.width;
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0xB3FFFFFF);
    final shadow = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = const Color(0x66000000);
    for (final r in regions) {
      final rect = Rect.fromLTWH(
        r.rect.left * k,
        r.rect.top * k,
        r.rect.width * k,
        r.rect.height * k,
      );
      if (!photoFirst) {
        canvas.drawRect(rect, shadow);
        canvas.drawRect(rect, line);
      }
    }
    if (photoFirst) _drawPhotoFirst(canvas, k, light);
  }

  /// The samples where `assets/theme-templates/photo-first.json` puts
  /// each reading, at its sizes: a unit after its figure, on its baseline.
  void _drawPhotoFirst(Canvas canvas, double scale, bool light) {
    final colors = ownPalette(light ? 'light' : 'dark').colors;
    final fg = colors.bone, muted = colors.ash;
    _spans(canvas, const Rect.fromLTWH(144, 216, 240, 80), scale, [
      ('NORMAL', 26, colors.normal),
    ]);
    _spans(canvas, const Rect.fromLTWH(144, 296, 560, 132), scale, [
      ('48', 132, fg),
    ]);
    _spans(canvas, const Rect.fromLTWH(144, 463, 420, 30), scale, [
      ('KM/H', 22, muted),
      ('   8.5', 28, fg),
      (' kW', 20, muted),
    ]);
    _spans(canvas, const Rect.fromLTWH(144, 522, 448, 36), scale, [
      ('82', 36, fg),
      ('%', 22, muted),
      ('   82', 36, fg),
      (' KM', 22, muted),
    ]);
    _spans(canvas, const Rect.fromLTWH(144, 567, 400, 64), scale, [
      ('12.4', 28, fg),
      (' KM  TRIP', 20, muted),
    ]);
    _spans(canvas, PackCore.trunkKeyRect, scale, [('TRUNK', 20, fg)]);
  }

  void _spans(
    Canvas canvas,
    Rect designRect,
    double scale,
    List<(String, double, Color)> parts,
  ) {
    final rect = _scaledRect(designRect, scale);
    final painter = TextPainter(
      text: TextSpan(
        children: [
          for (final (text, size, color) in parts)
            TextSpan(
              text: text,
              style: TextStyle(
                fontFamily: 'Chakra Petch',
                fontSize: size * scale,
                fontWeight: FontWeight.w600,
                height: 1,
                color: color,
              ),
            ),
        ],
      ),
      textDirection: TextDirection.ltr,
      textAlign: TextAlign.left,
      maxLines: 1,
    )..layout(maxWidth: rect.width);
    painter.paint(
      canvas,
      Offset(rect.left, rect.top + (rect.height - painter.height) / 2),
    );
    painter.dispose();
  }

  @override
  bool shouldRepaint(_CropDashboardPainter old) =>
      old.regions != regions ||
      old.photoFirst != photoFirst ||
      old.light != light;
}
