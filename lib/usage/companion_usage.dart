import 'dart:convert';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// The usage worker accepts ISO weeks and requires a 22-bit SHA-256 proof.
String usageIsoWeek(DateTime date) {
  final day = DateTime.utc(date.year, date.month, date.day);
  final thursday = day.add(Duration(days: DateTime.thursday - day.weekday));
  final week = thursday.difference(DateTime.utc(thursday.year)).inDays ~/ 7 + 1;
  return '${thursday.year}-W${week.toString().padLeft(2, '0')}';
}

/// Creates the exact outer request accepted by `server/usage`.
String usagePingRequest(String ping, {int bits = 22}) =>
    jsonEncode({'ping': ping, 'n': usageProof(ping, bits: bits)});

Future<int> usageProofAsync(String ping, {int bits = 22}) =>
    Isolate.run(() => usageProof(ping, bits: bits));

int usageProof(String ping, {int bits = 22}) {
  final random = Random.secure();
  var n = (random.nextInt(1 << 32) << 8) | random.nextInt(1 << 8);
  while (true) {
    final digest = sha256.convert(utf8.encode('$ping:$n')).bytes;
    var zeroBits = 0;
    for (final byte in digest) {
      if (byte == 0) {
        zeroBits += 8;
      } else {
        zeroBits += 8 - byte.bitLength;
        break;
      }
    }
    if (zeroBits >= bits) return n;
    n++;
  }
}

bool acceptedUsageStatus(int status) =>
    (status >= 200 && status < 300) || status == 409;
