import 'dart:convert';

/// Connection config the control plane hands back for OpenDash's over-the-air
/// update link. [params] are opaque here and pass straight through to OpenDash.
class LinkConfig {
  const LinkConfig({
    required this.rotationId,
    required this.ttlSec,
    required this.transport,
    required this.endpoints,
    this.params = const {},
  });

  final String rotationId;
  final int ttlSec;
  final String transport;
  final List<String> endpoints;
  final Map<String, Object?> params;

  /// False is the kill switch: config fetched, but no endpoints to use.
  bool get usable => endpoints.isNotEmpty;

  Map<String, Object?> toJson() => {
    'v': 1,
    'rotationId': rotationId,
    'ttlSec': ttlSec,
    'transport': transport,
    'endpoints': endpoints,
    'params': params,
  };

  static LinkConfig? parse(String raw) {
    try {
      return fromJson(jsonDecode(raw));
    } on FormatException {
      return null;
    }
  }

  static LinkConfig? fromJson(Object? v) {
    if (v is! Map) return null;
    final rotationId = v['rotationId'];
    final ttlSec = v['ttlSec'];
    final transport = v['transport'];
    final endpoints = v['endpoints'];
    if (rotationId is! String) return null;
    if (ttlSec is! int || ttlSec <= 0) return null;
    if (transport is! String || transport.isEmpty) return null;
    if (endpoints is! List || endpoints.any((e) => e is! String)) return null;
    final params = v['params'];
    return LinkConfig(
      rotationId: rotationId,
      ttlSec: ttlSec,
      transport: transport,
      endpoints: [for (final e in endpoints) e as String],
      params: params is Map ? params.cast<String, Object?>() : const {},
    );
  }
}
