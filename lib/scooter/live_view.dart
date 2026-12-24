import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../adb/adb.dart';
import '../adb/live_api.g.dart';

/// Genymobile's scrcpy-server (Apache-2.0), unchanged, from
/// https://github.com/Genymobile/scrcpy/releases/tag/v5.2: the release's
/// SHA256SUMS.txt names this digest. The server refuses any other client
/// version, and its wire format changes between versions (ScrcpyVideo.kt
/// follows this one).
const kScrcpyVersion = '5.2';
const kScrcpyAsset = 'assets/scrcpy/scrcpy-server-v5.2';
const kScrcpySha256 = '24c077cb675b72adfa759e9d46a561585201a999fba172e196de85c71aae7e56';

/// The one file the live view writes on the head unit. The server unlinks
/// it as soon as it has started (cleanup=true); [kLiveCleanup] removes it
/// again in case it never did.
const kLiveJar = '/data/local/tmp/opendash-live.jar';
const kLiveCleanup = 'pkill -f com.genymobile.scrcpy; rm -f $kLiveJar';

/// View only, small and slow enough for a scooter's hotspot: no control
/// socket, no audio, and nothing about the head unit's power or screen
/// timeout is touched. Frame headers on, so each packet's flags are read
/// rather than guessed from the H.264 bytes.
String liveServerCommand(String scid) => [
  'CLASSPATH=$kLiveJar',
  'app_process / com.genymobile.scrcpy.Server $kScrcpyVersion',
  'scid=$scid',
  'log_level=warn',
  'tunnel_forward=true',
  'video=true',
  'audio=false',
  'control=false',
  'cleanup=true',
  'power_on=false',
  'video_codec=h264',
  'max_size=854',
  'video_bit_rate=2000000',
  'max_fps=30',
  'send_device_meta=false',
  'send_dummy_byte=true',
  'send_stream_meta=true',
  'send_frame_meta=true',
].join(' ');

String liveSocketName(String scid) => 'scrcpy_$scid';

/// What the preview should do with the live view now.
enum LiveStep { start, stop, keep }

/// Live only while the rider wants it, OpenDash says the scooter is parked
/// ([parked]: the preview's live mode), the connection is free and the app
/// is in front.
LiveStep liveStep({
  required bool wanted,
  required bool parked,
  required bool blocked,
  required bool inBackground,
  required bool running,
}) {
  final allowed = wanted && parked && !blocked && !inBackground;
  if (allowed && !running) return LiveStep.start;
  if (!allowed && running) return LiveStep.stop;
  return LiveStep.keep;
}

class LiveFrame {
  const LiveFrame(this.textureId, this.width, this.height);
  final int textureId;
  final int width;
  final int height;
}

/// [code]: asset, push, not_connected, no_server, codec, decoder, timeout or ended.
class LiveFailure implements Exception {
  const LiveFailure(this.code, [this.detail]);
  final String code;
  final String? detail;
  @override
  String toString() => detail == null ? code : '$code ($detail)';
}

/// The decoder on the phone: Kotlin reads the stream and fills a texture.
abstract class LiveVideo {
  Future<LiveFrame> start(String serverCommand, String socketName);
  Future<void> stop();
  set onResized(void Function(int width, int height)? f);
  set onEnded(void Function(String reason)? f);
}

class PigeonLiveVideo implements LiveVideo, LiveEvents {
  PigeonLiveVideo({LiveHostApi? api}) : _api = api ?? LiveHostApi() {
    LiveEvents.setUp(this);
  }

  final LiveHostApi _api;
  void Function(int width, int height)? _onResized;
  void Function(String reason)? _onEnded;

  @override
  set onResized(void Function(int width, int height)? f) => _onResized = f;
  @override
  set onEnded(void Function(String reason)? f) => _onEnded = f;

  @override
  Future<LiveFrame> start(String serverCommand, String socketName) async {
    try {
      final s = await _api.start(serverCommand, socketName);
      return LiveFrame(s.textureId, s.width, s.height);
    } on PlatformException catch (e) {
      throw LiveFailure(e.code, [e.message, e.details].whereType<String>().join(': '));
    }
  }

  @override
  Future<void> stop() => _api.stop();

  @override
  void resized(int width, int height) => _onResized?.call(width, height);

  @override
  void ended(String reason) => _onEnded?.call(reason);
}

final liveVideoProvider = Provider<LiveVideo>((ref) => PigeonLiveVideo());

/// One live view's life on the head unit: push the server, start it, and on
/// any end kill it and remove its file. Starts and stops run one at a time.
/// Logs outcomes only.
class LiveView {
  LiveView({
    required this.adb,
    required this.video,
    required this.log,
    Future<ByteData> Function()? loadServer,
    Random? random,
  }) : _loadServer = loadServer ?? (() => rootBundle.load(kScrcpyAsset)),
       _random = random ?? Random.secure();

  final Adb adb;
  final LiveVideo video;
  final void Function(String line) log;
  final Future<ByteData> Function() _loadServer;
  final Random _random;
  Future<void> _queue = Future.value();
  bool _running = false;

  Future<T> _serial<T>(Future<T> Function() f) {
    final r = _queue.then((_) => f());
    _queue = r.then((_) {}, onError: (_) {});
    return r;
  }

  Future<LiveFrame> start() => _serial(_start);

  Future<void> stop(String why) => _serial(() async {
    if (!_running) return;
    _running = false;
    try {
      await video.stop();
    } catch (_) {}
    await _cleanup();
    log('live view: stopped ($why)');
  });

  /// The stream ended by itself: the server is gone or the decoder failed.
  Future<void> ended(String reason) => _serial(() async {
    if (!_running) return;
    _running = false;
    await _cleanup();
    log('live view: ended ($reason)');
  });

  Future<LiveFrame> _start() async {
    final ByteData data;
    try {
      data = await _loadServer();
    } catch (_) {
      log('live view: failed (asset)');
      throw const LiveFailure('asset');
    }
    final bytes = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
    if (sha256.convert(bytes).toString() != kScrcpySha256) {
      log('live view: failed (asset digest)');
      throw const LiveFailure('asset');
    }
    // A server left from a run the app never finished would hold the
    // encoder; this phone's own only.
    await _cleanup();
    final dir = Directory.systemTemp.createTempSync('live');
    try {
      final local = File('${dir.path}/scrcpy-server.jar')..writeAsBytesSync(bytes, flush: true);
      await adb.push(local.path, kLiveJar);
    } catch (e) {
      await _cleanup();
      log('live view: failed (push)');
      throw LiveFailure('push', e is AdbFailure ? e.cause : null);
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // The phone's temp directory is cleared by Android in time.
      }
    }
    final scid = _random.nextInt(0x7fffffff).toRadixString(16).padLeft(8, '0');
    _running = true;
    try {
      final frame = await video.start(liveServerCommand(scid), liveSocketName(scid));
      log('live view: started ${frame.width}x${frame.height}');
      return frame;
    } catch (e) {
      _running = false;
      final failure = e is LiveFailure ? e : LiveFailure('ended', e.runtimeType.toString());
      try {
        await video.stop();
      } catch (_) {}
      await _cleanup();
      log('live view: failed $failure');
      throw failure;
    }
  }

  Future<void> _cleanup() async {
    try {
      await adb.shell(kLiveCleanup).timeout(const Duration(seconds: 10));
    } catch (_) {
      // The connection is gone; the server dies with its socket, and the
      // next start removes the file.
    }
  }
}
