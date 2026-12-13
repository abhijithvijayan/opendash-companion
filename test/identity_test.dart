import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/discovery/identity.dart';

void main() {
  group('macFromLinkLocal', () {
    test('extracts the EUI-64 MAC, flipping the U/L bit and stripping scope', () {
      expect(macFromLinkLocal('fe80::b6ed:d5ff:fe25:2a61%wlan0'), 'b4:ed:d5:25:2a:61');
    });

    test('is case-insensitive and returns a lowercased MAC', () {
      expect(macFromLinkLocal('FE80::B6ED:D5FF:FE25:2A61'), 'b4:ed:d5:25:2a:61');
    });

    test('returns null for a non-EUI-64 (privacy) link-local IID', () {
      expect(macFromLinkLocal('fe80::1122:3344:5566:7788'), isNull);
    });

    test('returns null for a global IPv6 and for IPv4', () {
      expect(macFromLinkLocal('2401:4900::1'), isNull);
      expect(macFromLinkLocal('172.20.10.5'), isNull);
    });
  });

  group('parseMac', () {
    test('takes colons, dashes or none, any case', () {
      expect(parseMac('B4:ED:D5:25:2A:61'), 'b4:ed:d5:25:2a:61');
      expect(parseMac(' b4-ed-d5-25-2a-61 '), 'b4:ed:d5:25:2a:61');
      expect(parseMac('b4edd5252a61'), 'b4:ed:d5:25:2a:61');
    });

    test('is null for addresses and for half-separated text', () {
      expect(parseMac('192.168.1.42'), isNull);
      expect(parseMac('fe80::b6ed:d5ff:fe25:2a61'), isNull);
      expect(parseMac('b4:edd5:25:2a:61'), isNull);
      expect(parseMac('b4:ed:d5:25:2a'), isNull);
    });
  });

  group('linkLocalFromMac', () {
    test('is the EUI-64 link-local, the inverse of macFromLinkLocal', () {
      expect(linkLocalFromMac('b4:ed:d5:25:2a:61'), 'fe80::b6ed:d5ff:fe25:2a61');
      for (final mac in ['00:00:00:00:00:01', '02:1a:00:ff:0e:00', 'b4:ed:d5:25:2a:61']) {
        expect(macFromLinkLocal(linkLocalFromMac(mac)), mac);
      }
    });
  });
}
