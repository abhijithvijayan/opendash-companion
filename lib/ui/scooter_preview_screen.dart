import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../scooter/live_view.dart';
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
/// parked: a still every few seconds, or, when the rider turns Live on, a
/// moving picture through scrcpy ([LiveView]). It cannot preview an unsent
/// theme.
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

  /// The rider turned Live on; it runs only while [liveStep] allows.
  bool _liveWanted = false;
  bool _hidden = false;
  bool _liveStarting = false;
  LiveFrame? _live;
  String? _liveError;
  LiveView? _liveView;

  bool get _liveRunning => _liveStarting || _live != null;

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
    final lv = _liveView;
    if (lv != null) {
      lv.video.onEnded = null;
      lv.video.onResized = null;
      unawaited(lv.stop('closed'));
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state != AppLifecycleState.resumed;
    // A shade or a dialog over the app (inactive) keeps the live view; it
    // stops once the app is out of sight.
    _hidden = switch (state) {
      AppLifecycleState.hidden || AppLifecycleState.paused || AppLifecycleState.detached => true,
      _ => false,
    };
    if (_hidden) _applyLive('background');
    if (_inBackground) {
      _timer?.cancel();
      _timer = null;
    } else if (_liveWanted && !_liveRunning) {
      unawaited(_capture(asked: false));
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
      _applyLive('connection busy');
      _schedule();
      return;
    }
    setState(() => _capturing = true);
    final adb = ref.read(adbProvider);
    try {
      final check = await (widget.check ?? askRestartCheck)(adb);
      if (!mounted) return;
      _mode = previewMode(check);
      if (_mode != PreviewMode.live) _liveWanted = false;
      _applyLive('not parked');
      if (_live != null || _liveStarting) return;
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

  LiveView _liveViewNow() => _liveView ??= LiveView(
    adb: ref.read(adbProvider),
    video: ref.read(liveVideoProvider)
      ..onResized = _onLiveResized
      ..onEnded = _onLiveEnded,
    log: ref.read(appLogProvider).add,
  );

  void _setLive(bool on) {
    setState(() {
      _liveWanted = on;
      _liveError = null;
    });
    _applyLive('turned off');
  }

  /// Starts or stops the live view as [liveStep] says; [why] is logged
  /// when it stops.
  void _applyLive(String why) {
    final step = liveStep(
      wanted: _liveWanted,
      parked: _mode == PreviewMode.live,
      blocked: _blockedNow() != null,
      inBackground: _hidden,
      running: _liveRunning,
    );
    switch (step) {
      case LiveStep.start:
        unawaited(_startLive());
      case LiveStep.stop:
        if (mounted) {
          setState(() {
            _live = null;
            _liveStarting = false;
          });
        }
        unawaited(_liveViewNow().stop(why));
      case LiveStep.keep:
        break;
    }
  }

  Future<void> _startLive() async {
    setState(() {
      _liveStarting = true;
      _liveError = null;
    });
    final lv = _liveViewNow();
    try {
      final frame = await lv.start();
      if (!mounted) return;
      if (!_liveStarting) {
        // Stopped while it started: the stop queued behind the start ends it.
        return;
      }
      setState(() {
        _liveStarting = false;
        _live = frame;
      });
    } on LiveFailure catch (e) {
      if (!mounted || !_liveStarting) return;
      setState(() {
        _liveStarting = false;
        _liveWanted = false;
        _liveError = _liveFailureText(e);
      });
      _schedule();
    }
  }

  void _onLiveResized(int width, int height) {
    final live = _live;
    if (!mounted || live == null) return;
    setState(() => _live = LiveFrame(live.textureId, width, height));
  }

  void _onLiveEnded(String reason) {
    unawaited(_liveViewNow().ended(reason));
    if (!mounted) return;
    setState(() {
      _live = null;
      _liveStarting = false;
      _liveWanted = false;
      _liveError = 'Live view stopped. Turn it on again to retry; the still picture carries on.';
    });
    _schedule();
  }

  static String _liveFailureText(LiveFailure e) => switch (e.code) {
    'codec' || 'decoder' =>
      "Live view isn't available: the scooter or this phone can't handle its video. The still picture carries on.",
    'push' || 'not_connected' =>
      'Live view could not start: check the connection and try again.',
    _ =>
      "Live view could not start. The still picture carries on.",
  };

  @override
  Widget build(BuildContext context) {
    ref.watch(connectionProvider);
    ref.watch(operationProvider.select((o) => o?.running ?? false));
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canCapture = _blockedNow() == null && !_capturing;
    final canLive = _mode == PreviewMode.live && _blockedNow() == null;
    final live = _live;
    final about = switch (_mode) {
      PreviewMode.live when live != null =>
        'The scooter is parked: this is its screen as it changes, while this page is open.',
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
          const SizedBox(height: 4),
          SwitchListTile(
            key: const ValueKey('preview-live'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Live'),
            subtitle: Text(
              canLive || _liveWanted
                  ? 'A moving picture while the scooter stays parked. Uses more of the Wi-Fi and the head unit.'
                  : 'Only while OpenDash says the scooter is parked.',
            ),
            value: _liveWanted,
            onChanged: canLive || _liveWanted ? _setLive : null,
          ),
          const SizedBox(height: 4),
          Card(
            clipBehavior: Clip.antiAlias,
            child: live != null
                ? AspectRatio(
                    key: const ValueKey('preview-live-video'),
                    aspectRatio: live.width / live.height,
                    child: Texture(textureId: live.textureId),
                  )
                : AspectRatio(
                    aspectRatio: _aspectRatio ?? 5 / 3,
                    child: _liveStarting
                        ? const Center(child: CircularProgressIndicator())
                        : _frame == null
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
          if (live == null)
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
          if (_liveError case final error?) ...[
            const SizedBox(height: 12),
            Text(
              error,
              key: const ValueKey('preview-live-error'),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colors.onSurfaceVariant,
              ),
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
