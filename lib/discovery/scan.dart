import 'dart:async';
import 'dart:io';

import '../scooter/ids.dart';
import 'device.dart';
import 'identity.dart';

class FoundHost {
  const FoundHost(this.host, {required this.diagnostics});
  final String host;

  /// The stock diagnostics port answered too: this is an Ola head unit.
  final bool diagnostics;
}

/// Bridges a fallback-sweep hit into the common [DiscoveredDevice] shape, so it
/// can be grouped with mDNS results. A link-local host carries its EUI-64 MAC.
///
/// Known limitation (degraded path): when mDNS is wholly unavailable AND a
/// provisioned MFG scooter is found only by this sweep, its IPv4 hit (no MAC)
/// and its `fe80::` hit (MAC from EUI-64) share no signal, so they stay two
/// rows — the pre-mDNS behaviour. Pairing them without mDNS would need the
/// scooter's own `ip -o addr` over adb (spec fallback, not built).
DiscoveredDevice deviceFromHost(FoundHost h) => DiscoveredDevice(
      addresses: [Addr(h.host)],
      diagnostics: h.diagnostics,
      mac: macFromLinkLocal(h.host),
    );

/// Every other host of each address's /24. The `.1` of each subnet comes first:
/// on the scooter's own hotspot it is the scooter.
List<String> subnetHosts(List<({String address, String iface})> ipv4) {
  final own = {for (final a in ipv4) a.address};
  final first = <String>[];
  final rest = <String>[];
  final seen = <String>{};
  for (final a in ipv4) {
    final parts = a.address.split('.');
    if (parts.length != 4 || parts[0] == '127' || (parts[0] == '169' && parts[1] == '254')) continue;
    final prefix = parts.take(3).join('.');
    if (!seen.add(prefix)) continue;
    for (var i = 1; i <= 254; i++) {
      final h = '$prefix.$i';
      if (own.contains(h)) continue;
      (i == 1 ? first : rest).add(h);
    }
  }
  return [...first, ...rest];
}

List<String> parsePing6Neighbours(String out, String iface, {Set<String> own = const {}}) {
  final found = <String>[];
  for (final m in RegExp(r'bytes from ([0-9a-fA-F:]+)(?:%[\w.]+)?:').allMatches(out)) {
    final addr = m.group(1)!.toLowerCase();
    if (own.contains(addr)) continue;
    final scoped = '$addr%$iface';
    if (!found.contains(scoped)) found.add(scoped);
  }
  return found;
}

Future<bool> _open(String host, int port, Duration timeout) async {
  try {
    final s = await Socket.connect(host, port, timeout: timeout);
    s.destroy();
    return true;
  } catch (_) {
    return false;
  }
}

Future<List<String>> _ipv6Neighbours(List<NetworkInterface> ifaces) async {
  final out = <String>[];
  for (final i in ifaces) {
    final own = {
      for (final a in i.addresses)
        if (a.type == InternetAddressType.IPv6) a.address.split('%').first.toLowerCase(),
    };
    if (own.isEmpty) continue;
    try {
      final r = await Process.run('ping6', ['-c', '2', '-w', '3', 'ff02::1%${i.name}']).timeout(const Duration(seconds: 5));
      out.addAll(parsePing6Neighbours('${r.stdout}', i.name, own: own));
    } catch (_) {}
  }
  return out;
}

/// The scoped link-local host of the scooter with [mac], found by trying its
/// EUI-64 address on each of the phone's networks; null when none answers
/// on adb. A link-local address means nothing without the network it is on,
/// and which one is the hotspot differs by phone (`ap0`, `swlan0`, `wlan1`…).
Future<String?> findByMac(String mac, {Duration timeout = const Duration(seconds: 3)}) async {
  final ifaces = (await NetworkInterface.list(includeLinkLocal: true, type: InternetAddressType.IPv6))
      .where((i) => i.name != 'lo' && !i.name.startsWith('rmnet') && !i.name.startsWith('dummy'))
      .toList();
  return firstAnswering(scopedCandidates(mac, [for (final i in ifaces) i.name]), (h) => _open(h, kAdbPort, timeout));
}

/// [mac]'s link-local address scoped to each of [ifaces].
List<String> scopedCandidates(String mac, List<String> ifaces) {
  final addr = linkLocalFromMac(mac);
  return [for (final i in ifaces) '$addr%$i'];
}

/// The first of [hosts] for which [open] says yes, all tried at once.
Future<String?> firstAnswering(List<String> hosts, Future<bool> Function(String host) open) async {
  if (hosts.isEmpty) return null;
  final done = Completer<String?>();
  var left = hosts.length;
  for (final h in hosts) {
    open(h).then((ok) {
      if (ok && !done.isCompleted) done.complete(h);
      if (--left == 0 && !done.isCompleted) done.complete(null);
    });
  }
  return done.future;
}

/// What one [scan] did, for the app's log: no addresses, only counts.
class ScanReport {
  ScanReport({required this.interfaces, required this.hosts, required this.found, required this.passes, required this.elapsed});
  final List<String> interfaces;
  final int hosts;
  final int found;
  final int passes;
  final Duration elapsed;

  @override
  String toString() =>
      'sweep: ${interfaces.isEmpty ? 'no networks' : interfaces.join(', ')}; $hosts hosts, $found with adb, '
      '$passes ${passes == 1 ? 'pass' : 'passes'}, ${(elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s';
}

/// [first] goes ahead of the sweep, waited on longer: the addresses a
/// scooter was last reached at, which a busy hotspot can be slow to answer.
List<String> withFirst(List<String> first, List<String> queue) {
  final lead = {for (final h in first) if (h.isNotEmpty) h};
  return [...lead, ...queue.where((h) => !lead.contains(h))];
}

/// Hosts with adb (5555) open on the phone's networks: Wi-Fi, its own
/// hotspot, and IPv6 link-local neighbours. [first] (the recent scooters'
/// addresses) is probed first and with [firstTimeout]. A sweep that finds
/// nothing goes round once more, slower: a head unit waking its Wi-Fi, or
/// a link dropping probes sent all at once, misses the first.
Stream<FoundHost> scan({
  Duration probeTimeout = const Duration(milliseconds: 1200),
  Duration firstTimeout = const Duration(seconds: 3),
  int concurrency = 48,
  List<String> first = const [],
  void Function(ScanReport report)? onReport,
}) {
  var stopped = false;
  final out = StreamController<FoundHost>(onCancel: () => stopped = true);
  () async {
    final clock = Stopwatch()..start();
    final ifaces = (await NetworkInterface.list(includeLinkLocal: true, type: InternetAddressType.any))
        .where((i) => i.name != 'lo' && !i.name.startsWith('rmnet') && !i.name.startsWith('dummy'))
        .toList();
    final v4 = [
      for (final i in ifaces)
        for (final a in i.addresses)
          if (a.type == InternetAddressType.IPv4) (address: a.address, iface: i.name),
    ];
    final lead = {for (final h in first) if (h.isNotEmpty) h};
    final queue = withFirst(lead.toList(), [...subnetHosts(v4), ...await _ipv6Neighbours(ifaces)]);
    final hits = <String>{};

    Future<void> sweep(Duration timeout, int workers) async {
      var next = 0;
      Future<void> worker() async {
        while (next < queue.length && !stopped) {
          final host = queue[next++];
          if (hits.contains(host)) continue;
          if (await _open(host, kAdbPort, lead.contains(host) ? firstTimeout : timeout)) {
            final diag = await _open(host, kDiagnosticsPort, timeout);
            if (!stopped && hits.add(host)) out.add(FoundHost(host, diagnostics: diag));
          }
        }
      }

      await Future.wait([for (var i = 0; i < workers; i++) worker()]);
    }

    var passes = 1;
    await sweep(probeTimeout, concurrency);
    if (hits.isEmpty && !stopped && queue.isNotEmpty) {
      passes = 2;
      await sweep(probeTimeout * 2, (concurrency / 2).ceil());
    }
    if (!stopped) {
      onReport?.call(ScanReport(
        interfaces: [for (final i in ifaces) if (i.addresses.isNotEmpty) i.name],
        hosts: queue.length,
        found: hits.length,
        passes: passes,
        elapsed: clock.elapsed,
      ));
    }
    await out.close();
  }();
  return out.stream;
}
