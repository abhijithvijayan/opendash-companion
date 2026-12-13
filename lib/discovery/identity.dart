import 'dart:io';

/// The NIC MAC embedded in an EUI-64 IPv6 link-local address (`fe80::…`), as
/// lowercase `aa:bb:cc:dd:ee:ff`, or null when [addr] is not an EUI-64
/// link-local — a global address, IPv4, or a privacy/randomized IID.
///
/// EUI-64 forms the interface id by inserting `ff:fe` in the middle of the
/// 48-bit MAC and flipping the universal/local bit; this reverses that, with
/// no I/O. Any `%iface` scope is stripped first.
String? macFromLinkLocal(String addr) {
  final a = InternetAddress.tryParse(addr.split('%').first);
  if (a == null || a.type != InternetAddressType.IPv6) return null;
  final b = a.rawAddress; // 16 bytes
  if (b[0] != 0xfe || b[1] != 0x80) return null; // fe80::/ link-local
  if (b[11] != 0xff || b[12] != 0xfe) return null; // EUI-64 marker
  final mac = [b[8] ^ 0x02, b[9], b[10], b[13], b[14], b[15]];
  return mac.map((x) => x.toRadixString(16).padLeft(2, '0')).join(':');
}

/// [raw] as a lowercase `aa:bb:cc:dd:ee:ff` when it is a MAC address
/// (colons, dashes or none), else null. A phone's hotspot lists the devices
/// on it by name and MAC, often with no IP address.
String? parseMac(String raw) {
  final t = raw.trim().toLowerCase();
  final m = RegExp(r'^([0-9a-f]{2})[:-]?([0-9a-f]{2})[:-]?([0-9a-f]{2})[:-]?([0-9a-f]{2})[:-]?([0-9a-f]{2})[:-]?([0-9a-f]{2})$')
      .firstMatch(t);
  if (m == null) return null;
  final sep = RegExp(r'[:-]').allMatches(t).length;
  if (sep != 0 && sep != 5) return null;
  return [for (var i = 1; i <= 6; i++) m.group(i)!].join(':');
}

/// The EUI-64 link-local address a device with [mac] takes, unscoped: the
/// inverse of [macFromLinkLocal]. A head unit with no IPv6 privacy
/// addresses answers on it.
String linkLocalFromMac(String mac) {
  final b = [for (final p in mac.split(':')) int.parse(p, radix: 16)];
  String pair(int hi, int lo) => ((hi << 8) | lo).toRadixString(16);
  return 'fe80::${pair(b[0] ^ 0x02, b[1])}:${pair(b[2], 0xff)}:${pair(0xfe, b[3])}:${pair(b[4], b[5])}';
}
