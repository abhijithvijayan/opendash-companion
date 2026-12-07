import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:nsd/nsd.dart' as nsd;

import '../adb/adb_api.g.dart';
import '../flows.dart';
import '../state/prefs.dart';
import 'background.dart';
import 'release.dart';
import 'verify.dart';

/// What OpenDash browses for (its `LanUpdate.kt`), byte for byte.
const kLanServiceType = '_opendash-update._tcp';
const kLanServiceName = 'OpenDash update';
const kLanReleasePath = '/v1/opendash-release.json';
const kLanApkPath = '/v1/opendash.apk';

/// OpenDash reads at most this much of the release file.
const kLanReleaseMax = 4096;

/// The inbox's release file for [r], its notes shortened until the whole
/// fits in [kLanReleaseMax] bytes.
List<int> lanReleaseJson(Release r) {
  final full = inboxReleaseJson(r, manual: false);
  var notes = r.notes;
  while (true) {
    final bytes = utf8.encode(jsonEncode({...full, 'notes': notes}));
    if (bytes.length <= kLanReleaseMax || notes.isEmpty) return bytes;
    notes = notes.substring(0, notes.length * 3 ~/ 4);
  }
}

/// The TXT record: the format's version, and the build, checksum and size
/// of the one APK held. Nothing else about the phone or the rider.
Map<String, Uint8List> lanTxt(Release r, int size) => {
      'v': utf8.encode('1'),
      'build': utf8.encode('${r.build}'),
      'sha': utf8.encode(r.sha256.toLowerCase()),
      'size': utf8.encode('$size'),
    };

/// Serves [apk] and its release file [releaseJson] on an ephemeral port, at
/// [kLanApkPath] and [kLanReleasePath] only; anything else is a 404.
Future<HttpServer> serveUpdate(File apk, List<int> releaseJson, {InternetAddress? address}) async {
  final server = await HttpServer.bind(address ?? InternetAddress.anyIPv6, 0);
  server.listen((req) async {
    final res = req.response;
    try {
      final get = req.method == 'GET';
      if (get && req.uri.path == kLanReleasePath) {
        res.headers.contentType = ContentType.json;
        res.contentLength = releaseJson.length;
        res.add(releaseJson);
      } else if (get && req.uri.path == kLanApkPath) {
        res.headers.contentType = ContentType('application', 'vnd.android.package-archive');
        res.contentLength = await apk.length();
        await res.addStream(apk.openRead());
      } else {
        res.statusCode = HttpStatus.notFound;
      }
    } catch (_) {
      // A scooter that went away mid-transfer.
    } finally {
      await res.close().catchError((_) {});
    }
  });
  return server;
}

/// The held build offered on the local network: the server and its NSD
/// registration, until [stop].
class LanOffer {
  LanOffer._(this._server, this._registration);
  final HttpServer _server;
  final nsd.Registration _registration;

  /// Null when it could not be started (no network, NSD refused).
  static Future<LanOffer?> start(HeldBuild held) async {
    HttpServer? server;
    try {
      server = await serveUpdate(held.apk, lanReleaseJson(held.release));
      final reg = await nsd.register(nsd.Service(
        name: kLanServiceName,
        type: kLanServiceType,
        port: server.port,
        txt: lanTxt(held.release, await held.apk.length()),
      ));
      return LanOffer._(server, reg);
    } catch (_) {
      await server?.close(force: true);
      return null;
    }
  }

  Future<void> stop() async {
    try {
      await nsd.unregister(_registration);
    } catch (_) {}
    await _server.close(force: true);
  }
}

/// While the app's screen is up: the held build offered when on Wi-Fi (a
/// home network or the scooter's hotspot), and not once the app is left.
class ForegroundOffer {
  ForegroundOffer({required this.network, this.start = LanOffer.start});
  final Future<NetworkState> Function() network;
  final Future<LanOffer?> Function(HeldBuild) start;
  LanOffer? _offer;
  int _turn = 0;

  Future<void> resume(Prefs prefs) async {
    final turn = ++_turn;
    if (_offer != null) return;
    try {
      final held = heldBuild(prefs);
      if (held == null || !(await network()).wifi) return;
      if (await sha256OfFile(held.apk.path) != held.release.sha256.toLowerCase()) return;
      final offer = await start(held);
      // Left again while it was starting.
      if (turn != _turn) return await offer?.stop();
      _offer = offer;
    } catch (_) {}
  }

  Future<void> pause() async {
    _turn++;
    final offer = _offer;
    _offer = null;
    await offer?.stop();
  }
}
