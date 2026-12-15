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

/// What the usage server stores, and so all that is forwarded from what
/// OpenDash published: anything else in its answer stays on the scooter.
const usagePayloadKeys = [
  'v',
  'app',
  'build',
  'gen',
  'model',
  'moveos',
  'stock',
  'android',
  'theme',
  'screen',
  'density',
  'density_default',
  'maker',
  'device',
  'board',
  'soc',
  'abi',
  'ram_gb',
  'fw',
  'patch',
  'emmc_chip',
  'emmc_year',
  'emmc_life',
  'emmc_eol',
  // Whether OpenDash's protections hold (OpenDash 0.6.0-beta.27 on): one
  // word each, the same on every scooter in the same state. A companion
  // older than this drops them; the scooter's own weekly pings carry them.
  'fw_block',
  'cell_fw',
  // Which update source last reached OpenDash (0.6.0-beta.29 on): a short
  // label (gh, mirror1.., ip1.., cat, none), never an address. Forwarded as
  // OpenDash published it.
  'upd_src',
];

/// The inner `ping` of a first report for [week], from OpenDash's [payload].
/// OpenDash's code for its week goes along only when [codeWeek], the week
/// it says the code is for, is [week]: it lets a later update that week
/// correct this row instead of counting the scooter twice.
String usagePing(Map<String, Object?> payload, String week, {String? codeWeek}) => jsonEncode({
  for (final k in usagePayloadKeys)
    if (payload.containsKey(k)) k: payload[k],
  if (codeWeek == week && payload['wcode'] is String) 'wcode': payload['wcode'],
  'week': week,
  'new': true,
});

/// The leading zero bits the usage server asks of a report's proof.
const kUsageProofBits = 22;

Future<int> usageProofAsync(String ping, {int bits = kUsageProofBits}) =>
    Isolate.run(() => usageProof(ping, bits: bits));

int usageProof(String ping, {int bits = kUsageProofBits}) {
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
