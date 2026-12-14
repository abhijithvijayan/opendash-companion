import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../scooter/memory.dart';
import '../state/providers.dart';
import 'widgets.dart';

const kMemoryPollEvery = Duration(seconds: 30);

/// The card's title, or null for no card: nothing shows while memory is fine.
String? lowMemoryTitle(ScooterMemory? m) {
  if (m == null || !m.low) return null;
  final top = m.top;
  return top == null
      ? 'Scooter memory is low · ${formatMb(m.info.availableMb)} free'
      : 'Scooter memory is low · ${top.label} is using ${formatKb(top.kb)}';
}

/// One quiet card while the scooter is low on memory, with the app using
/// most to close. Read at most every [kMemoryPollEvery], only while [active]
/// (connected, nothing running), this screen on top and the app in front.
class LowMemoryCard extends ConsumerStatefulWidget {
  const LowMemoryCard({super.key, required this.active, this.every = kMemoryPollEvery});
  final bool active;
  final Duration every;

  @override
  ConsumerState<LowMemoryCard> createState() => _LowMemoryCardState();
}

class _LowMemoryCardState extends ConsumerState<LowMemoryCard> with WidgetsBindingObserver {
  ScooterMemory? _memory;
  Timer? _timer;
  bool _reading = false;
  bool _closing = false;
  bool _inBackground = false;

  /// The level last logged, so a poll that finds the same logs nothing.
  String? _logged;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => _read());
  }

  @override
  void didUpdateWidget(LowMemoryCard old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      _read();
    } else if (!widget.active && old.active) {
      _timer?.cancel();
      _timer = null;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state != AppLifecycleState.resumed;
    if (_inBackground) {
      _timer?.cancel();
      _timer = null;
    } else {
      _read();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  void _schedule() {
    _timer?.cancel();
    _timer = null;
    if (!mounted || _inBackground || !widget.active) return;
    _timer = Timer(widget.every, _read);
  }

  Future<void> _read() async {
    if (!mounted || _reading || _inBackground || !widget.active) return;
    // Under another screen (an install's progress) nothing is read.
    if (!(ModalRoute.of(context)?.isCurrent ?? true)) return _schedule();
    _reading = true;
    ScooterMemory? m;
    try {
      m = await readScooterMemory(ref.read(adbProvider));
    } catch (_) {
      m = null;
    }
    _reading = false;
    if (!mounted) return;
    final level = m == null ? 'unread' : m.info.critical ? 'critical' : m.low ? 'low' : 'fine';
    if (level != _logged) {
      _logged = level;
      ref.read(appLogProvider).add(m == null ? 'memory: not read' : describeMemory(m));
    }
    setState(() => _memory = m);
    _schedule();
  }

  Future<void> _close(MemoryHog hog) async {
    setState(() => _closing = true);
    final outcome = await closeApp(ref.read(adbProvider), hog.package);
    if (!mounted) return;
    ref.read(appLogProvider).add('memory: close the top app ${outcome.name}');
    setState(() => _closing = false);
    _logged = null;
    await _read();
  }

  @override
  Widget build(BuildContext context) {
    final m = _memory;
    final title = lowMemoryTitle(m);
    if (!widget.active || m == null || title == null) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final top = m.top;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Notice(
        key: const ValueKey('low-memory'),
        icon: Icons.memory_rounded,
        color: m.info.critical ? cs.error : cs.tertiary,
        title: title,
        actions: [
          if (top != null)
            FilledButton(
              key: const ValueKey('low-memory-close'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 40)),
              onPressed: _closing ? null : () => _close(top),
              child: Text('Close ${top.label}'),
            ),
        ],
      ),
    );
  }
}
