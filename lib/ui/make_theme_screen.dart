import 'dart:async';
import 'dart:isolate';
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
import 'pick.dart';
import 'theme_send.dart';

enum MakeFor { classic, apex, pack }

enum MakeParts { dash, lock, both }

const kPickedPictureMax = 30 * 1024 * 1024;

/// Live checks measure the crop at a quarter of the panel each way.
const _liveSize = Size(320, 192);

/// The rider's own picture, cropped to the dashboard's shape: under Classic
/// or Apex, or as a theme of their own on Classic's layout. Checked here as
/// OpenDash will check it, before anything is sent.
class MakeThemeScreen extends ConsumerStatefulWidget {
  const MakeThemeScreen({super.key, this.initial, this.editing, this.onConnect, this.onManageScooter});

  /// A picture to start from, in place of picking one.
  final Uint8List? initial;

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

class _MakeThemeScreenState extends ConsumerState<MakeThemeScreen> {
  ui.Image? _image;
  CropFrame? _frame;
  double _startZoom = 1;
  MakeFor _for = MakeFor.classic;
  MakeParts _parts = MakeParts.dash;
  String? _side;
  bool _sideChosen = false;
  double _extra = 0;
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
      _for = MakeFor.pack;
      _parts = pack.lock == null ? MakeParts.dash : pack.backgrounds.isEmpty ? MakeParts.lock : MakeParts.both;
      _side = pack.appearance;
      _sideChosen = true;
      _name.text = pack.name;
      _load(pack.assets['picture']!.data, preserveSide: true);
    } else if (widget.initial case final b?) {
      _load(b);
    }
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _image?.dispose();
    _name.dispose();
    super.dispose();
  }

  bool get _dash => _parts != MakeParts.lock;
  bool get _lock => _parts != MakeParts.dash;
  String get _theme => _for == MakeFor.apex ? 'apex' : 'classic';
  String get _sideNow => _side ?? 'dark';

  /// The ink a scrim is drawn in, for the preview.
  Color get _ink => _for == MakeFor.pack
      ? ownPalette(_sideNow == 'light' ? 'light' : 'dark').colors.ink
      : BuiltInGrounds.palettes(_theme, _sideNow == 'both' ? 'dark' : _sideNow).first.colors.ink;

  Future<void> _pick() async {
    final picked = await pickFileBytes(type: FileType.image, max: kPickedPictureMax);
    if (picked == null || !mounted) return;
    if (picked.error case final error?) {
      setState(() => _pickError = error);
      return;
    }
    if (picked.tooBig || picked.bytes == null) {
      setState(() => _pickError = 'That picture is over 30 MB. Pick a smaller one.');
      return;
    }
    await _load(picked.bytes!, preserveSide: widget.editing != null);
  }

  Future<void> _load(Uint8List bytes, {bool preserveSide = false}) async {
    final img = await decodePicture(bytes);
    if (!mounted) return img?.dispose();
    if (img == null) {
      setState(() => _pickError = 'That file could not be read as a JPEG, PNG or WebP picture of at most 8192 pixels a side.');
      return;
    }
    _image?.dispose();
    setState(() {
      _pickError = null;
      _image = img;
      _frame = CropFrame(Size(img.width.toDouble(), img.height.toDouble()));
      if (!preserveSide) {
        _sideChosen = false;
        _side = null;
      }
      _result = null;
    });
    _changed();
  }

  void _changed() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 250), _check);
    setState(() => _checking = true);
  }

  Future<void> _check() async {
    final img = _image, frame = _frame;
    if (img == null || frame == null) return;
    final gen = ++_generation;
    final pack = _for == MakeFor.pack;
    final plain = await renderCrop(img, frame.rect, size: _liveSize);
    if (!_sideChosen) _side = sideFor(plain.rgba);
    if (pack && _side == 'both') _side = sideFor(plain.rgba);
    final side = _sideNow, theme = _theme, dash = _dash, lock = _lock, extra = _extra;
    final picture = extra > 0
        ? (await renderCrop(img, frame.rect, size: _liveSize, scrim: const Color(0xFF000000), scrimAlpha: extra)).rgba
        : plain.rgba;
    final result = await _liveCheck(pack: pack, theme: theme, side: side, picture: picture, dash: dash, lock: lock, extra: 0);
    if (!mounted || gen != _generation) return;
    setState(() {
      _result = result;
      _checking = false;
    });
  }

  String? get _packId => widget.editing?.id ?? packIdFrom(_name.text);

  bool get _passes => !_checking && _result != null && _result!.refusals.isEmpty && (_for != MakeFor.pack || _packId != null);

  /// The pack, drawn as large as fits in a pack, and its own check.
  Future<({Uint8List bytes, String id, int version, String? refusal})?> _buildPack() async {
    final img = _image, frame = _frame, id = _packId;
    if (img == null || frame == null || id == null) return null;
    final nextVersion = ref.read(storeBookProvider).nextOwnVersion(id);
    final version = nextOwnPackVersion(nextVersion, previous: widget.editing?.version);
    final side = _sideNow;
    for (final scale in const [1.0, 0.8, 0.64, 0.5]) {
      final r = await renderCrop(img, frame.rect, size: kPanel * scale, scrim: const Color(0xFF000000), scrimAlpha: _extra);
      final bytes = ownPackBytes(id: id, version: version, name: cleanText(_name.text, 24), side: side, png: r.png, dash: _dash, lock: _lock);
      if (bytes.length > PackCore.maxBytes) continue;
      final checked = await checkPackBytes(bytes);
      return (bytes: bytes, id: id, version: version, refusal: checked.refusals.isEmpty ? null : plainRefusal(checked.refusals.first));
    }
    return (bytes: Uint8List(0), id: id, version: version, refusal: 'The picture is too detailed to fit in a theme file. Try zooming in.');
  }

  Future<void> _send() async {
    setState(() => _busy = true);
    try {
      if (_for == MakeFor.pack) {
        final built = await _buildPack();
        if (built == null || !mounted) return;
        if (built.refusal != null) return _say(built.refusal!);
        final file = PackFile(built.bytes, space: 'local', sourceName: 'Yours');
        final book = ref.read(storeBookProvider);
        await sendPacks(context, ref, [(file: file, id: built.id, version: built.version, name: cleanText(_name.text, 24))],
            tryIt: file.sha, afterwards: () => book.recordOwnVersion(built.id, built.version));
      } else {
        final r = await renderCrop(_image!, _frame!.rect, scrim: const Color(0xFF000000), scrimAlpha: _extra);
        if (!mounted) return;
        await sendOwnPicture(context, ref,
            theme: _theme, dash: _dash ? r.png : null, lock: _lock ? r.png : null, extra: 0, side: _sideNow);
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _connectOrSend() async {
    final connection = ref.read(connectionProvider);
    if (connection.connected && !connection.busy && connection.status != null) return _send();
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
        await ref.read(storeBookProvider).recordOwnVersion(built.id, built.version);
        _say('Saved. Anyone with OpenDash Companion can open it and send it to their scooter.');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String text) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final muted = t.textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant);
    final connection = ref.watch(connectionProvider);
    final sendProblem = sendBlocked(connection.connected, connection.status);
    final readyToSend = connection.connected && !connection.busy && sendProblem == null;
    final needsControls = connection.connected && sendProblem != null && widget.onManageScooter != null;
    final img = _image, frame = _frame;
    return Scaffold(
      appBar: AppBar(title: Text(widget.editing == null ? 'Make your own' : 'Edit your theme')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Align(
          alignment: Alignment.centerLeft,
          child: Chip(label: const Text('EARLY ACCESS')),
        ),
        const SizedBox(height: 4),
        if (img == null || frame == null) ...[
          Text('Put a picture of your own on the dashboard. It is cropped to the screen\'s shape. OpenDash shades the areas behind readings as needed and switches to the theme background while moving.',
              style: t.textTheme.bodyMedium),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('pick-picture'),
            onPressed: _pick,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Pick a picture'),
          ),
        ] else ...[
          _CropView(
            image: img,
            frame: frame,
            regions: _dash ? BuiltInGrounds.regions(_theme) : PackCore.lockRegions,
            scrim: _ink,
            scrimAlpha: _extra,
            scrims: _checking ? const {} : (_result?.scrims ?? const {}),
            scrimPrefix: _dash ? 'dash' : 'lock',
            onStart: () => _startZoom = frame.zoom,
            onUpdate: (scale, delta, width) {
              setState(() => _frame = _frame!.zoomed(_startZoom * scale).dragged(delta, width));
              _changed();
            },
          ),
          const SizedBox(height: 6),
          Row(children: [
            Expanded(child: Text('Drag to move, pinch to zoom. The boxes are where the dashboard draws.', style: muted)),
            TextButton(onPressed: _pick, child: const Text('Change')),
          ]),
          const SizedBox(height: 12),
          Text('Use it for', style: t.textTheme.titleSmall),
          const SizedBox(height: 6),
          if (widget.editing == null) ...[
            SegmentedButton<MakeFor>(
              segments: const [
                ButtonSegment(value: MakeFor.classic, label: Text('Classic')),
                ButtonSegment(value: MakeFor.apex, label: Text('Apex')),
                ButtonSegment(value: MakeFor.pack, label: Text('My own theme')),
              ],
              selected: {_for},
              onSelectionChanged: (s) {
                setState(() {
                  _for = s.single;
                  if (_for == MakeFor.pack && _side == 'both') _sideChosen = false;
                });
                _changed();
              },
            ),
            const SizedBox(height: 4),
            Text(
              switch (_for) {
                MakeFor.classic => 'Your picture under the Classic theme. Its own colours stay.',
                MakeFor.apex => 'Your picture under the Apex theme. Its own colours stay.',
                MakeFor.pack => "A theme of your own: Classic's layout and colours over your picture. You can save it and pass it on.",
              },
              style: muted,
            ),
          ] else ...[
            Text('Editing ${widget.editing!.name}', style: t.textTheme.titleSmall),
            const SizedBox(height: 4),
            Text("This keeps your theme's Classic layout, palette and picture placement.", style: muted),
          ],
          const SizedBox(height: 12),
          Text('Show it on', style: t.textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<MakeParts>(
            segments: const [
              ButtonSegment(value: MakeParts.dash, label: Text('Dashboard')),
              ButtonSegment(value: MakeParts.lock, label: Text('Lock screen')),
              ButtonSegment(value: MakeParts.both, label: Text('Both')),
            ],
            selected: {_parts},
            onSelectionChanged: (s) {
              setState(() => _parts = s.single);
              _changed();
            },
          ),
          const SizedBox(height: 12),
          Text('With the dashboard', style: t.textTheme.titleSmall),
          const SizedBox(height: 6),
          SegmentedButton<String>(
            segments: [
              const ButtonSegment(value: 'dark', label: Text('Dark')),
              const ButtonSegment(value: 'light', label: Text('Light')),
              if (_for != MakeFor.pack) const ButtonSegment(value: 'both', label: Text('Both')),
            ],
            selected: {_sideNow},
            onSelectionChanged: (s) {
              setState(() {
                _side = s.single;
                _sideChosen = true;
              });
              _changed();
            },
          ),
          const SizedBox(height: 4),
          Text(
            _sideNow == 'both'
                ? 'Shown by day and by night: it has to read under both.'
                : 'Shown only while the dashboard is ${_sideNow == 'light' ? 'light' : 'dark'}.${_sideChosen ? '' : ' Picked from how light the picture is.'}',
            style: muted,
          ),
          const SizedBox(height: 12),
          Text('Extra dim: ${(_extra * 100).round()} %', style: t.textTheme.titleSmall),
          Slider(
            key: const ValueKey('extra-shade'),
            value: _extra,
            max: 0.4,
            divisions: 8,
            label: '${(_extra * 100).round()} %',
            onChanged: (v) {
              setState(() => _extra = v);
              _changed();
            },
          ),
          Text(
            'This darkens the whole wallpaper. OpenDash still shades each reading area as needed.',
            style: muted,
          ),
          if (!readyToSend) ...[
            const SizedBox(height: 8),
            Text(
              connection.connected
                  ? 'Your picture is ready. OpenDash needs setup before it can be sent.'
                  : 'Your picture is ready here. Connect to the scooter when you want to send it; this edit will stay open.',
              style: muted,
            ),
          ],
          if (_for == MakeFor.pack) ...[
            const SizedBox(height: 16),
            TextField(
              key: const ValueKey('theme-name'),
              controller: _name,
              maxLength: 24,
              decoration: const InputDecoration(labelText: 'Name of your theme', border: OutlineInputBorder()),
            ),
          ],
          const SizedBox(height: 12),
          _Result(checking: _checking, result: _result, needsName: _for == MakeFor.pack && _packId == null),
          const SizedBox(height: 16),
          FilledButton.icon(
            key: const ValueKey('send-own'),
            onPressed: _passes && !_busy && !connection.busy
                ? readyToSend
                    ? _send
                    : needsControls
                        ? widget.onManageScooter
                        : _connectOrSend
                : null,
            icon: _busy
                ? const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2))
                : Icon(readyToSend
                    ? Icons.send_rounded
                    : needsControls
                        ? Icons.settings_remote_rounded
                        : Icons.cable_rounded),
            label: Text(readyToSend
                ? 'Send to the scooter'
                : needsControls
                    ? 'Open scooter controls'
                    : connection.connected
                        ? 'Check scooter setup'
                        : 'Connect to the scooter'),
          ),
          if (_for == MakeFor.pack) ...[
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('save-own'),
              onPressed: _passes && !_busy ? _save : null,
              icon: const Icon(Icons.save_alt_rounded),
              label: const Text('Save the theme file'),
            ),
          ],
          const SizedBox(height: 8),
          Text('The scooter checks it again itself before using it.', style: muted),
        ],
        if (_pickError case final e?) ...[
          const SizedBox(height: 12),
          Text(e, style: t.textTheme.bodyMedium?.copyWith(color: cs.error)),
        ],
      ]),
    );
  }
}

class _Result extends StatelessWidget {
  const _Result({required this.checking, required this.result, required this.needsName});
  final bool checking, needsName;
  final GroundChecked? result;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context);
    final cs = t.colorScheme;
    final r = result;
    final (IconData icon, Color color, String text) = switch ((checking, r)) {
      (true, _) || (_, null) => (Icons.hourglass_top_rounded, cs.onSurfaceVariant, 'Checking…'),
      (_, final r?) when r.refusals.isNotEmpty => (Icons.error_outline_rounded, cs.error, plainRefusal(r.refusals.first)),
      (_, final r?) when needsName => (Icons.edit_outlined, cs.onSurfaceVariant, _readable(r)),
      (_, final r?) => (Icons.check_circle_outline_rounded, cs.primary, _readable(r)),
    };
    return Card(
      key: const ValueKey('own-result'),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color),
          const SizedBox(width: 10),
          Expanded(child: Text(needsName && !checking && (r?.refusals.isEmpty ?? false) ? '${_readable(r!)} Give it a name to send it.' : text)),
        ]),
      ),
    );
  }

  static String _readable(GroundChecked r) {
    final most = r.scrims.values.fold(0.0, math.max);
    return most == 0
        ? 'Readings are protected. The dashboard returns to its theme background while moving.'
        : 'Readings are protected. OpenDash shades up to ${(most * 100).round()} % behind them; the dashboard returns to its theme background while moving.';
  }
}

/// The crop as the dashboard will show it, with the places it draws on top.
class _CropView extends StatelessWidget {
  const _CropView({
    required this.image,
    required this.frame,
    required this.regions,
    required this.scrim,
    required this.scrimAlpha,
    required this.scrims,
    required this.scrimPrefix,
    required this.onStart,
    required this.onUpdate,
  });
  final ui.Image image;
  final CropFrame frame;
  final List<CoreRegion> regions;
  final Color scrim;
  final double scrimAlpha;
  final Map<String, double> scrims;
  final String scrimPrefix;
  final VoidCallback onStart;
  final void Function(double scale, Offset delta, double width) onUpdate;

  @override
  Widget build(BuildContext context) => AspectRatio(
        aspectRatio: CropFrame.aspect,
        child: LayoutBuilder(
          builder: (context, box) => GestureDetector(
            key: const ValueKey('crop'),
            onScaleStart: (_) => onStart(),
            onScaleUpdate: (d) => onUpdate(d.scale, d.focalPointDelta, box.maxWidth),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: CustomPaint(
                size: Size.infinite,
                painter: _CropPainter(image, frame.rect, regions, scrim, scrimAlpha, scrims, scrimPrefix),
              ),
            ),
          ),
        ),
      );
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.crop, this.regions, this.scrim, this.scrimAlpha, this.scrims, this.scrimPrefix);
  final ui.Image image;
  final Rect crop;
  final List<CoreRegion> regions;
  final Color scrim;
  final double scrimAlpha;
  final Map<String, double> scrims;
  final String scrimPrefix;

  @override
  void paint(Canvas canvas, Size size) {
    final all = Offset.zero & size;
    canvas.drawImageRect(image, crop, all, Paint()..filterQuality = FilterQuality.medium);
    if (scrimAlpha > 0) {
      canvas.drawRect(all, Paint()..color = const Color(0xFF000000).withValues(alpha: scrimAlpha));
    }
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
      final rect = Rect.fromLTWH(r.rect.left * k, r.rect.top * k, r.rect.width * k, r.rect.height * k);
      final alpha = scrims['$scrimPrefix.${r.id}'] ?? 0;
      if (alpha > 0) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.inflate(8 * k), Radius.circular(16 * k)),
          Paint()..color = scrim.withValues(alpha: alpha.clamp(0.0, 1.0)),
        );
      }
      canvas.drawRect(rect, shadow);
      canvas.drawRect(rect, line);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image ||
      old.crop != crop ||
      old.regions != regions ||
      old.scrim != scrim ||
      old.scrimAlpha != scrimAlpha ||
      old.scrims != scrims ||
      old.scrimPrefix != scrimPrefix;
}

/// Off the UI thread. A pack has its one palette and its shade drawn in.
Future<GroundChecked> _liveCheck(
        {required bool pack, required String theme, required String side, required PackPicture picture, required bool dash, required bool lock, required double extra}) =>
    Isolate.run(() => pack
        ? checkOwnPicture('classic', side, picture, dash: dash, lock: lock, palettes: [ownPalette(side)])
        : checkOwnPicture(theme, side, picture, dash: dash, lock: lock, extra: extra));
