import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opendash_companion/usage/companion_usage.dart';

void main() {
  test('week numbering matches OpenDash at year boundaries', () {
    expect(usageIsoWeek(DateTime.utc(2027, 1, 1)), '2026-W53');
    expect(usageIsoWeek(DateTime.utc(2024, 12, 30)), '2025-W01');
  });

  test('proof request verifies against the worker proof rule', () {
    const ping = '{"v":2,"week":"2026-W48"}';
    final request =
        jsonDecode(usagePingRequest(ping, bits: 8)) as Map<String, Object?>;
    final n = request['n'] as int;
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
    expect(request['ping'], ping);
    expect(zeros, greaterThanOrEqualTo(8));
  });

  test('2xx and duplicate-proof responses count as accepted', () {
    expect(acceptedUsageStatus(204), isTrue);
    expect(acceptedUsageStatus(409), isTrue);
    expect(acceptedUsageStatus(503), isFalse);
  });
}
