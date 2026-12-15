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

  test('OpenDash\'s protections go with the rest', () {
    final ping = jsonDecode(usagePing({'v': 2, 'fw_block': 'locked', 'cell_fw': 'on'}, '2026-W51')) as Map;
    expect([ping['fw_block'], ping['cell_fw']], ['locked', 'on']);
  });

  test('OpenDash\'s update-source label is forwarded as published', () {
    final ping = jsonDecode(usagePing({'v': 2, 'upd_src': 'ip1'}, '2026-W51')) as Map;
    expect(ping['upd_src'], 'ip1');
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

  test('OpenDash\'s week code goes along only for the week it was made for', () {
    const payload = {'v': 2, 'app': '0.6.0', 'stock': '5.0.2', 'wcode': '0123456789abcdef0123456789abcdef'};
    final same = jsonDecode(usagePing(payload, '2026-W49', codeWeek: '2026-W49')) as Map;
    expect(same['wcode'], '0123456789abcdef0123456789abcdef');
    expect(same['new'], true);
    final other = jsonDecode(usagePing(payload, '2026-W50', codeWeek: '2026-W49')) as Map;
    expect(other.containsKey('wcode'), isFalse);
    final none = jsonDecode(usagePing(payload, '2026-W49')) as Map;
    expect(none.containsKey('wcode'), isFalse);
  });

  test('2xx and duplicate-proof responses count as accepted', () {
    expect(acceptedUsageStatus(204), isTrue);
    expect(acceptedUsageStatus(409), isTrue);
    expect(acceptedUsageStatus(503), isFalse);
  });
}
