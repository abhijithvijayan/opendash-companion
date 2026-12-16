import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'link_config.dart';

/// Outcome of asking the control plane for connection config.
sealed class LinkFetch {
  const LinkFetch();
}

class LinkFetchOk extends LinkFetch {
  const LinkFetchOk(this.config);
  final LinkConfig config;
}

/// The control plane refused us (bad/rotated-out key). Not retriable by backoff
/// alone; the app needs a build with a current key.
class LinkFetchDenied extends LinkFetch {
  const LinkFetchDenied();
}

/// Network error, server error, or an unreadable body. Retriable with backoff.
class LinkFetchUnavailable extends LinkFetch {
  const LinkFetchUnavailable(this.detail);
  final String detail;
}

/// The exact byte string the control plane signs; must match the Worker.
String linkCanonical(String deviceId, String nonce, int ts) => 'v1\n$deviceId\n$nonce\n$ts';

/// HMAC-SHA256 as lowercase hex — matches the Worker's `hmacHex`.
String linkMac(String key, String message) =>
    Hmac(sha256, utf8.encode(key)).convert(utf8.encode(message)).toString();

Map<String, Object?> buildLinkRequest(String deviceId, String key, {String? nonce, int? ts}) {
  final n = nonce ?? _randomNonce();
  final t = ts ?? DateTime.now().millisecondsSinceEpoch;
  return {
    'v': 1,
    'deviceId': deviceId,
    'nonce': n,
    'ts': t,
    'mac': linkMac(key, linkCanonical(deviceId, n, t)),
  };
}

/// Ask the control plane for connection config. Never throws: a network failure
/// becomes [LinkFetchUnavailable] so the caller's backoff is the only retry path.
Future<LinkFetch> fetchLinkConfig({
  required http.Client client,
  required Uri base,
  required String deviceId,
  required String key,
}) async {
  try {
    final res = await client.post(
      base.resolve('/v1/session'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(buildLinkRequest(deviceId, key)),
    );
    if (res.statusCode == 401) return const LinkFetchDenied();
    if (res.statusCode != 200) return LinkFetchUnavailable('http ${res.statusCode}');
    final cfg = LinkConfig.parse(res.body);
    if (cfg == null) return const LinkFetchUnavailable('unreadable config');
    return LinkFetchOk(cfg);
  } catch (e) {
    return LinkFetchUnavailable('$e');
  }
}

String _randomNonce() {
  final r = Random.secure();
  return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
}
