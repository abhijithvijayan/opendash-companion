import 'package:opendash_companion/scooter/diagnostics.dart';

/// The diagnostics service over in-memory files: runs the few commands
/// OpenDash's block uses, as root, split at spaces.
class FakeDiagnostics implements DiagnosticsShell {
  FakeDiagnostics({Map<String, String>? files, Set<String>? locked, this.unavailable, this.failOn})
      : files = files ?? {},
        locked = locked ?? {};

  final Map<String, String> files;
  final Set<String> locked;
  final String? unavailable;
  final bool Function(String cmd)? failOn;
  final List<String> log = [];
  bool closed = false;

  static const _writes = {'chattr', 'mv', 'rm', 'cp', 'touch', 'mkdir', 'sh', 'chmod'};
  List<String> get writes => [for (final c in log) if (_writes.contains(c.replaceFirst('toybox ', '').split(' ').first)) c];

  @override
  Future<DiagReply> run(String command) async {
    if (unavailable != null) throw DiagnosticsUnavailable(unavailable!);
    log.add(command);
    if (failOn?.call(command) ?? false) return (ok: false, message: 'refused');
    final a = command.replaceFirst('toybox ', '').split(' ');
    const no = (ok: false, message: '');
    switch (a.first) {
      case 'cat':
        final f = files[a[1]];
        return f == null ? no : (ok: true, message: f);
      case 'ls':
        return files.containsKey(a[1]) ? (ok: true, message: a[1]) : no;
      case 'lsattr':
        if (!files.containsKey(a[1])) return no;
        return (ok: true, message: '${locked.contains(a[1]) ? '----i---------e-----' : '--------------e-----'} ${a[1]}');
      case 'chattr':
        if (!files.containsKey(a[2])) return no;
        a[1] == '+i' ? locked.add(a[2]) : locked.remove(a[2]);
        return (ok: true, message: '');
      case 'mv':
        final f = files[a[1]];
        if (f == null || locked.contains(a[2]) || locked.contains(a[1])) return no;
        files[a[2]] = f;
        files.remove(a[1]);
        return (ok: true, message: '');
      case 'rm':
        if (!files.containsKey(a[1]) || locked.contains(a[1])) return no;
        files.remove(a[1]);
        return (ok: true, message: '');
    }
    return no;
  }

  @override
  Future<void> close() async => closed = true;
}
