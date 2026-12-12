import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../scooter/operations.dart';
import '../scooter/parse.dart' show RestartCheck;
import '../state/providers.dart';

/// Never faster: every capture costs the head unit a full-screen encode.
const kPreviewEvery = Duration(seconds: 5);

/// The scooter's screen as a PNG, through the shell's output: nothing is
/// written on the head unit (its eMMC wears with every write). Null when
/// the answer is not a PNG.
Future<Uint8List?> captureScooterScreen(Adb adb) async {
  final reply = await adb
      .shell('screencap -p | base64')
      .timeout(const Duration(seconds: 15));
  if (reply.exitCode != 0) return null;
  try {
    final bytes = base64.decode(reply.output.replaceAll(RegExp(r'\s'), ''));
    return pngAspectRatio(bytes) == null ? null : bytes;
  } on FormatException {
    return null;
  }
}

double? pngAspectRatio(Uint8List bytes) {
  const magic = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];
  if (bytes.length < 24) return null;
  for (var i = 0; i < magic.length; i++) {
    if (bytes[i] != magic[i]) return null;
  }
  final header = ByteData.sublistView(bytes, 16, 24);
  final width = header.getUint32(0, Endian.big);
  final height = header.getUint32(4, Endian.big);
  if (width == 0 || height == 0) return null;
  return width / height;
}

/// What the preview may do, by what OpenDash says of the scooter.
enum PreviewMode {
  /// Parked, by the scooter's own data: refreshed every [kPreviewEvery].
  live,

  /// OpenDash can't tell: one picture at a time, when the rider asks.
  onDemand,

  /// Moving, or not parked: nothing is captured.
  refused,
}

PreviewMode previewMode(RestartCheck c) => c.cleared
    ? PreviewMode.live
    : c.blocked
    ? PreviewMode.refused
    : PreviewMode.onDemand;

/// A read-only capture of the scooter's actual screen, only while it is
/// parked. It cannot preview an unsent theme.
class ScooterPreviewScreen extends ConsumerStatefulWidget {
  const ScooterPreviewScreen({super.key, this.check});

  /// Asks OpenDash whether the scooter is parked; [askRestartCheck] when null.
  final Future<RestartCheck> Function(Adb adb)? check;

  @override
  ConsumerState<ScooterPreviewScreen> createState() =>
      _ScooterPreviewScreenState();
}

class _ScooterPreviewScreenState extends ConsumerState<ScooterPreviewScreen>
    with WidgetsBindingObserver {
  Timer? _timer;
  Uint8List? _frame;
  DateTime? _capturedAt;
  double? _aspectRatio;
  String? _error;
  bool _capturing = false;
  bool _inBackground = false;
  PreviewMode? _mode;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_capture(asked: false));
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state != AppLifecycleState.resumed;
    if (_inBackground) {
      _timer?.cancel();
      _timer = null;
    } else {
      _schedule();
    }
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!mounted || _inBackground || _mode != PreviewMode.live) return;
    _timer = Timer(kPreviewEvery, () => _capture(asked: false));
  }

  String? _blockedNow() {
    final connection = ref.read(connectionProvider);
    if (!connection.connected) {
      return 'Reconnect to the scooter to see its screen.';
    }
    if (connection.busy || (ref.read(operationProvider)?.running ?? false)) {
      return 'Waiting for the scooter to finish what it is doing.';
    }
    return null;
  }

  Future<void> _capture({bool asked = true}) async {
    if (_capturing || !mounted || _inBackground) return;
    final blocked = _blockedNow();
    if (blocked != null) {
      setState(() => _error = blocked);
      _schedule();
      return;
    }
    setState(() => _capturing = true);
    final adb = ref.read(adbProvider);
    try {
      final check = await (widget.check ?? askRestartCheck)(adb);
      if (!mounted) return;
      _mode = previewMode(check);
      if (_mode == PreviewMode.refused) {
        setState(() {
          _frame = null;
          _error =
              'OpenDash says the scooter is moving, locked or charging. Its screen is shown only while it is parked, unlocked and unplugged.';
        });
        return;
      }
      if (_mode == PreviewMode.onDemand && !asked) return;
      final bytes = await captureScooterScreen(adb);
      if (!mounted) return;
      if (bytes == null) throw const FormatException('not a PNG');
      setState(() {
        _frame = bytes;
        _aspectRatio = pngAspectRatio(bytes);
        _capturedAt = DateTime.now();
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Could not capture the scooter screen. Check the connection and try again.',
        );
      }
    } finally {
      if (mounted) {
        setState(() => _capturing = false);
        _schedule();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(connectionProvider);
    ref.watch(operationProvider.select((o) => o?.running ?? false));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canCapture = _blockedNow() == null && !_capturing;
    final about = switch (_mode) {
      PreviewMode.live =>
        'The scooter is parked: this refreshes every ${kPreviewEvery.inSeconds} seconds while this page is open.',
      PreviewMode.onDemand =>
        "OpenDash can't tell whether the scooter is parked, so this shows one picture at a time. Capture only while it is parked.",
      PreviewMode.refused =>
        'Nothing is captured while the scooter is not parked.',
      null => 'Checking the scooter is parked…',
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('Scooter screen'),
        actions: [
          IconButton(
            key: const ValueKey('preview-capture'),
            tooltip: 'Capture now',
            onPressed: canCapture ? _capture : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            about,
            key: const ValueKey('preview-mode'),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: AspectRatio(
              aspectRatio: _aspectRatio ?? 5 / 3,
              child: _frame == null
                  ? Center(
                      child: _capturing
                          ? const CircularProgressIndicator()
                          : const Icon(
                              Icons.electric_scooter_rounded,
                              size: 48,
                            ),
                    )
                  : Image.memory(
                      _frame!,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.low,
                      gaplessPlayback: true,
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 48),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          if (_capturedAt case final capturedAt?)
            Text(
              'Captured ${_time(capturedAt)}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          if (_mode == PreviewMode.onDemand) ...[
            const SizedBox(height: 12),
            FilledButton.icon(
              key: const ValueKey('preview-capture-button'),
              onPressed: canCapture ? _capture : null,
              icon: const Icon(Icons.photo_camera_outlined),
              label: const Text('Capture'),
            ),
          ],
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Card(
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  error,
                  key: const ValueKey('preview-error'),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _time(DateTime time) {
    final local = time.toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(local.hour)}:${two(local.minute)}:${two(local.second)}';
  }
}
