import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../adb/adb.dart';
import '../state/providers.dart';

const _refreshEvery = Duration(seconds: 2);

/// A read-only, periodically refreshed capture of the scooter's actual HMI.
/// This shows the screen that is currently running; it cannot preview an
/// unsent theme.
class ScooterPreviewScreen extends ConsumerStatefulWidget {
  const ScooterPreviewScreen({super.key});

  @override
  ConsumerState<ScooterPreviewScreen> createState() =>
      _ScooterPreviewScreenState();
}

class _ScooterPreviewScreenState extends ConsumerState<ScooterPreviewScreen> {
  Timer? _timer;
  Uint8List? _frame;
  DateTime? _capturedAt;
  double? _aspectRatio;
  String? _error;
  bool _capturing = false;
  bool _paused = false;

  late final String _remotePath =
      '/data/local/tmp/opendash-preview-${_randomToken()}.png';

  @override
  void initState() {
    super.initState();
    _start(afterFirstFrame: true);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _start({bool afterFirstFrame = false}) {
    _stopTimer();
    if (afterFirstFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncPolling(captureImmediately: true);
      });
    } else {
      _syncPolling(captureImmediately: true);
    }
  }

  void _resume() {
    setState(() => _paused = false);
    _start();
  }

  void _pause() {
    _paused = true;
    _stopTimer();
    setState(() {});
  }

  void _stopTimer() {
    _timer?.cancel();
    _timer = null;
  }

  void _syncPolling({bool captureImmediately = false}) {
    if (!mounted || _paused) return;
    final connection = ref.read(connectionProvider);
    final operationRunning = ref.read(operationProvider)?.running ?? false;
    if (!connection.connected) {
      _stopTimer();
      _showError('Reconnect to the scooter to capture its screen.');
      return;
    }
    if (connection.busy || operationRunning) {
      _stopTimer();
      _showError('Waiting for scooter activity to finish.');
      return;
    }
    if (_timer == null) {
      _timer = Timer.periodic(_refreshEvery, (_) => _capture());
      if (captureImmediately && !_capturing) unawaited(_capture());
    }
  }

  void _showError(String message) {
    if (_error == message) return;
    _error = message;
    if (mounted) setState(() {});
  }

  Future<void> _capture({bool manual = false}) async {
    if (_capturing || (!manual && _paused) || !mounted) return;
    final connection = ref.read(connectionProvider);
    if (!connection.connected) {
      _showError('Reconnect to the scooter to capture its screen.');
      _syncPolling();
      return;
    }
    if (connection.busy || (ref.read(operationProvider)?.running ?? false)) {
      _showError('Waiting for scooter activity to finish.');
      _syncPolling();
      return;
    }

    _capturing = true;
    setState(() {});
    final adb = ref.read(adbProvider);
    Directory? work;
    try {
      work = await Directory.systemTemp.createTemp('opendash-preview-');
      final localFile = File('${work.path}/screen.png');
      final reply = await adb.shell('screencap -p $_remotePath');
      if (reply.exitCode != 0) {
        throw const FormatException('screencap failed');
      }
      if (!mounted) return;
      await adb.pull(_remotePath, localFile.path);
      final bytes = await localFile.readAsBytes();
      final aspectRatio = _pngAspectRatio(bytes);
      if (aspectRatio == null) throw const FormatException('invalid PNG');
      if (!mounted) return;
      setState(() {
        _frame = bytes;
        _aspectRatio = aspectRatio;
        _capturedAt = DateTime.now();
        _error = null;
      });
    } catch (_) {
      if (mounted) {
        setState(() {
          _error = 'Could not capture the scooter screen. Check the connection and retry.';
        });
      }
    } finally {
      await _removeRemoteFile(adb: adb);
      if (work != null) {
        try {
          await work.delete(recursive: true);
        } catch (_) {
          // The temporary directory is isolated to this capture.
        }
      }
      _capturing = false;
      if (mounted) setState(() {});
    }
  }

  Future<void> _removeRemoteFile({required Adb adb}) async {
    try {
      await adb.shell('rm -f $_remotePath').timeout(const Duration(seconds: 3));
    } catch (_) {
      // Cleanup is best effort if the connection dropped.
    }
  }

  @override
  Widget build(BuildContext context) {
    final connection = ref.watch(connectionProvider);
    final operationRunning = ref.watch(
      operationProvider.select((operation) => operation?.running ?? false),
    );
    ref.listen(connectionProvider, (_, _) => _syncPolling());
    ref.listen(
      operationProvider.select((operation) => operation?.running ?? false),
      (_, _) => _syncPolling(),
    );
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final canCapture =
        connection.connected && !connection.busy && !operationRunning;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Live scooter screen'),
        actions: [
          IconButton(
            tooltip: 'Capture now',
            onPressed: canCapture && !_capturing
                ? () => _capture(manual: true)
                : null,
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: _paused ? 'Resume updates' : 'Pause updates',
            onPressed: _paused ? _resume : _pause,
            icon: Icon(
              _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            'Read-only view of the display currently running on your scooter. It refreshes about every two seconds.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 12),
          Card(
            clipBehavior: Clip.antiAlias,
            child: AspectRatio(
              aspectRatio: _aspectRatio ?? 16 / 9,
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
                      errorBuilder: (_, _, _) => const Center(
                        child: Icon(Icons.broken_image_outlined, size: 48),
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 8),
          if (_capturedAt case final capturedAt?)
            Text(
              'Last captured ${_time(capturedAt)}${_paused ? ' · paused' : ''}',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colors.onSurfaceVariant,
              ),
            ),
          if (_error case final error?) ...[
            const SizedBox(height: 12),
            Card(
              color: colors.errorContainer,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  error,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: colors.onErrorContainer,
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 12),
          Text(
            'This shows the scooter’s current screen, including the actual dashboard during a theme trial. Before sending, the theme editor checks the picture crop, reading areas, and contrast.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: colors.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  static double? _pngAspectRatio(Uint8List bytes) {
    if (bytes.length < 24 ||
        bytes[0] != 0x89 ||
        bytes[1] != 0x50 ||
        bytes[2] != 0x4e ||
        bytes[3] != 0x47 ||
        bytes[4] != 0x0d ||
        bytes[5] != 0x0a ||
        bytes[6] != 0x1a ||
        bytes[7] != 0x0a) {
      return null;
    }
    final header = ByteData.sublistView(bytes, 16, 24);
    final width = header.getUint32(0, Endian.big);
    final height = header.getUint32(4, Endian.big);
    if (width == 0 || height == 0) return null;
    return width / height;
  }

  static String _randomToken() => List.generate(
    4,
    (_) => Random.secure().nextInt(1 << 32).toRadixString(16).padLeft(8, '0'),
  ).join();

  static String _time(DateTime time) {
    final local = time.toLocal();
    final hour = local.hour.toString().padLeft(2, '0');
    final minute = local.minute.toString().padLeft(2, '0');
    final second = local.second.toString().padLeft(2, '0');
    return '$hour:$minute:$second';
  }
}
