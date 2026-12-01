import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/usage/companion_usage.dart';

void main() {
  test('week numbering matches OpenDash at year boundaries', () {
    expect(usageIsoWeek(DateTime.utc(2027, 1, 1)), '2026-W53');
    expect(usageIsoWeek(DateTime.utc(2024, 12, 30)), '2025-W01');
  });

  test('proof verifies against the worker proof rule', () {
    const ping = '{"v":2,"week":"2026-W48"}';
    final n = usageProof(ping, bits: 8);
    final digest = sha256.convert(utf8.encode('$ping:$n')).bytes;
    var zeros = 0;
    for (final byte in digest) {
      if (byte == 0) {
        zeros += 8;
      } else {
        zeros += 8 - byte.bitLength;
        break;
      }
    }
    expect(zeros, greaterThanOrEqualTo(8));
  });

  test('the head unit\'s eMMC fields go with the rest', () {
    final ping = jsonDecode(usagePing({'v': 2, 'emmc_chip': 'GX6BAB', 'emmc_year': '2023', 'emmc_life': '11', 'emmc_eol': '1'}, '2026-W49')) as Map;
    expect([ping['emmc_chip'], ping['emmc_year'], ping['emmc_life'], ping['emmc_eol']], ['GX6BAB', '2023', '11', '1']);
  });

  test('only what the server stores is forwarded', () {
    final ping = jsonDecode(
      usagePing({
        'v': 2,
        'app': '0.3.10',
        'stock': '4.6.14',
        'fw': 'x',
        'theme': 'apex',
        'vin': 'SECRET',
        'week': '1999-W01',
        'new': false,
      }, '2026-W48'),
    );
    expect(ping, {
      'v': 2,
      'app': '0.3.10',
      'stock': '4.6.14',
      'fw': 'x',
      'theme': 'apex',
      'week': '2026-W48',
      'new': true,
    });
  });

  test('2xx and duplicate-proof responses count as accepted', () {
    expect(acceptedUsageStatus(204), isTrue);
    expect(acceptedUsageStatus(409), isTrue);
    expect(acceptedUsageStatus(503), isFalse);
  });
}
