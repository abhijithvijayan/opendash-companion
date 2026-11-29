import 'dart:io';

final _mac = RegExp(r'\b[0-9A-Fa-f]{2}(?:[:-][0-9A-Fa-f]{2}){5}\b');
final _ipv4 = RegExp(r'\b\d{1,3}(?:\.\d{1,3}){3}\b');
final _ipv6 = RegExp(r'[0-9A-Fa-f]{0,4}(?::[0-9A-Fa-f]{0,4}){2,7}(?:%\w+)?');

/// Text from Android or the adb layer, with every network address taken out:
/// an exception names the phone's own address as readily as the scooter's.
/// A short IPv6 (`fe80::1`) counts; a time (`12:30:45`) does not.
String maskAddresses(String text) => text
    .replaceAll(_mac, '<mac>')
    .replaceAll(_ipv4, '<address>')
    .replaceAllMapped(_ipv6, (m) {
      final s = m[0]!;
      return s.contains('::') || ':'.allMatches(s).length >= 3 ? '<address>' : s;
    });

/// This app's own record of what it did: connections, every step of every
/// operation, and what went wrong. It stays on the phone; the rider shares it
/// with a bug report if they choose. Capped, so it never grows without bound.
/// No line keeps a network address or a MAC ([maskAddresses]), whoever wrote it.
class AppLog {
  AppLog(this.file, {this.maxBytes = 256 * 1024, DateTime Function()? now}) : _now = now ?? DateTime.now;

  final File file;
  final int maxBytes;
  final DateTime Function() _now;

  void add(String line) {
    try {
      file.parent.createSync(recursive: true);
      file.writeAsStringSync('${_now().toUtc().toIso8601String()} ${maskAddresses(line)}\n', mode: FileMode.append, flush: true);
      if (file.lengthSync() > maxBytes) _trim();
    } on FileSystemException {
      // A log that can't be written must never break what it records.
    }
  }

  /// Keeps the newest half, starting on a whole line.
  void _trim() {
    final text = file.readAsStringSync();
    var cut = text.length - maxBytes ~/ 2;
    final nl = text.indexOf('\n', cut);
    cut = nl < 0 ? cut : nl + 1;
    file.writeAsStringSync(text.substring(cut), flush: true);
  }

  String read() {
    try {
      return file.existsSync() ? file.readAsStringSync() : '';
    } on FileSystemException {
      return '';
    }
  }
}
